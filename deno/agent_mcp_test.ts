// cd deno && deno test agent_mcp_test.ts
import { assert, assertEquals } from "jsr:@std/assert@1.0.13";
import {
  agentApiHandler,
  type AgentKey,
  type AgentStore,
  ApiError,
  type AuditEntry,
  reqDate,
  sha256Hex,
  type StoredResponse,
} from "./agent_api.ts";
import { argString, mcpHandler, type McpTool, onlyArgs, stableStringify } from "./agent_mcp.ts";

const RAW = "cod_testkey";
const READ_RAW = "cod_readkey";
const USER = "6f1c1e2a-0000-4000-8000-000000000001";

async function setup(opts: { now?: () => number } = {}) {
  const keys = new Map<string, AgentKey>([
    [await sha256Hex(RAW), { id: "k1", user_id: USER, scopes: ["read", "write"], revoked_at: null }],
    [await sha256Hex(READ_RAW), { id: "k2", user_id: USER, scopes: ["read"], revoked_at: null }],
  ]);
  const audits: AuditEntry[] = [];
  const idem = new Map<string, StoredResponse>();
  const store: AgentStore = {
    findKey: (h) => Promise.resolve(keys.get(h) ?? null),
    touchKey: () => Promise.resolve(),
    audit: (e) => (audits.push(e), Promise.resolve()),
    getIdempotent: (k, i) => Promise.resolve(idem.get(`${k}/${i}`) ?? null),
    putIdempotent: (k, i, r) => (idem.set(`${k}/${i}`, r), Promise.resolve()),
    userToken: () => Promise.resolve("user-token"),
  };
  const days = new Map<string, Record<string, unknown>>();
  let writes = 0;
  const api = agentApiHandler({
    basePath: "/agent-api",
    store,
    routes: [
      {
        method: "GET",
        pattern: "/v1/days/:date",
        scope: "read",
        handler: ({ params }) => {
          const d = days.get(params.date);
          if (!d) return Promise.reject(new ApiError(404, "not_found", `no record on ${params.date}`));
          return Promise.resolve({ body: d, targetId: params.date });
        },
      },
      {
        method: "POST",
        pattern: "/v1/days",
        scope: "write",
        handler: ({ body }) => {
          writes++;
          days.set(body.date_at as string, body);
          return Promise.resolve({ body: { ...body, writes }, targetId: body.date_at as string });
        },
      },
    ],
  });
  const tools: McpTool[] = [
    {
      name: "get_day",
      description: "Get one day.",
      inputSchema: { type: "object", properties: { date: { type: "string" } }, required: ["date"] },
      scope: "read",
      toRequest: (a) => {
        onlyArgs(a, ["date"]);
        return { method: "GET", path: `/v1/days/${encodeURIComponent(reqDate(a.date, "date"))}` };
      },
    },
    {
      name: "record_day",
      description: "Record a day.",
      inputSchema: { type: "object", properties: { date: { type: "string" }, color: { type: "integer" } } },
      scope: "write",
      idempotent: true,
      toRequest: (a) => ({ method: "POST", path: "/v1/days", body: { date_at: argString(a, "date", true), color: a.color } }),
    },
  ];
  const h = mcpHandler({
    tools,
    api,
    findKey: store.findKey,
    server: { name: "test", version: "1.0.0" },
    basePath: "/agent-api",
    now: opts.now,
  });
  return { h, keys, audits, days, writesCount: () => writes };
}

let nextId = 1;
const rpc = (method: string, params?: unknown, key: string | null = RAW, notify = false) =>
  new Request("https://x.supabase.co/functions/v1/agent-api/mcp", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Accept: "application/json, text/event-stream",
      ...(key === null ? {} : { Authorization: `Bearer ${key}` }),
    },
    body: JSON.stringify({ jsonrpc: "2.0", ...(notify ? {} : { id: nextId++ }), method, ...(params ? { params } : {}) }),
  });

// deno-lint-ignore no-explicit-any
const result = async (res: Response): Promise<any> => (await res.json()).result;

Deno.test("키가 없거나 틀리면 401 + WWW-Authenticate", async () => {
  const { h } = await setup();
  for (const key of [null, "nope"]) {
    const res = await h(rpc("initialize", {}, key));
    assertEquals(res.status, 401);
    assert(res.headers.get("WWW-Authenticate")?.startsWith("Bearer "));
  }
});

Deno.test("initialize는 요청한 버전이 지원되면 그 버전, 아니면 최신", async () => {
  const { h } = await setup();
  assertEquals((await result(await h(rpc("initialize", { protocolVersion: "2025-06-18" })))).protocolVersion, "2025-06-18");
  const r = await result(await h(rpc("initialize", { protocolVersion: "1999-01-01" })));
  assertEquals(r.protocolVersion, "2025-11-25");
  assertEquals(r.serverInfo.name, "test");
  assert(r.capabilities.tools);
});

Deno.test("알림은 202, GET은 405, 모르는 메서드는 -32601", async () => {
  const { h } = await setup();
  assertEquals((await h(rpc("notifications/initialized", undefined, RAW, true))).status, 202);
  const get = await h(new Request("https://x.supabase.co/functions/v1/agent-api/mcp", { headers: { Authorization: `Bearer ${RAW}` } }));
  assertEquals(get.status, 405);
  assertEquals((await (await h(rpc("resources/list"))).json()).error.code, -32601);
});

Deno.test("tools/list — 읽기 키에는 쓰기 도구가 없고, 주석이 붙는다", async () => {
  const { h } = await setup();
  const all = (await result(await h(rpc("tools/list")))).tools;
  assertEquals(all.map((t: { name: string }) => t.name), ["get_day", "record_day"]);
  assertEquals(all[0].annotations.readOnlyHint, true);
  assertEquals(all[1].annotations.readOnlyHint, false);
  assertEquals(all[1].annotations.idempotentHint, true);
  const read = (await result(await h(rpc("tools/list", undefined, READ_RAW)))).tools;
  assertEquals(read.map((t: { name: string }) => t.name), ["get_day"]);
});

Deno.test("tools/call — v1 결과를 text로, v1 오류·인자 오류는 isError로", async () => {
  const { h, audits } = await setup();
  const miss = await result(await h(rpc("tools/call", { name: "get_day", arguments: { date: "2026-12-01" } })));
  assertEquals(miss.isError, true);
  assertEquals(miss.content[0].text, "not_found: no record on 2026-12-01");
  const bad = await result(await h(rpc("tools/call", { name: "get_day", arguments: { date: "12/01" } })));
  assertEquals(bad.isError, true);
  assert(bad.content[0].text.startsWith("invalid_field"));
  const extra = await result(await h(rpc("tools/call", { name: "get_day", arguments: { date: "2026-12-01", x: 1 } })));
  assert(extra.content[0].text.startsWith("unknown_argument"));
  await h(rpc("tools/call", { name: "record_day", arguments: { date: "2026-12-01", color: 3 } }));
  const hit = await result(await h(rpc("tools/call", { name: "get_day", arguments: { date: "2026-12-01" } })));
  assertEquals(hit.isError, undefined);
  assertEquals(JSON.parse(hit.content[0].text).color, 3);
  // 감사 로그는 mcp:<도구>
  assertEquals(audits.map((a) => a.path), ["mcp:get_day", "mcp:record_day", "mcp:get_day"]);
  const unknown = await (await h(rpc("tools/call", { name: "nope" }))).json();
  assertEquals(unknown.error.code, -32602);
});

Deno.test("읽기 키로 쓰기 도구를 부르면 isError(읽기 전용)", async () => {
  const { h, writesCount } = await setup();
  const r = await result(await h(rpc("tools/call", { name: "record_day", arguments: { date: "2026-12-01", color: 1 } }, READ_RAW)));
  assertEquals(r.isError, true);
  assert(r.content[0].text.startsWith("insufficient_scope"));
  assertEquals(writesCount(), 0);
});

Deno.test("같은 쓰기 호출은 기간 안에 한 번만, 기간이 지나거나 인자가 다르면 다시 반영", async () => {
  let t = Date.parse("2026-12-12T00:00:00Z");
  const { h, writesCount } = await setup({ now: () => t });
  const call = (color: number) => h(rpc("tools/call", { name: "record_day", arguments: { color, date: "2026-12-01" } }));
  await call(3);
  await call(3);
  assertEquals(writesCount(), 1);
  await call(4);
  assertEquals(writesCount(), 2);
  t += 11 * 60_000;
  await call(3);
  assertEquals(writesCount(), 3);
});

Deno.test("MCP가 아닌 경로는 v1으로 그대로", async () => {
  const { h } = await setup();
  const res = await h(
    new Request("https://x.supabase.co/functions/v1/agent-api/v1/days/2026-12-01", { headers: { Authorization: `Bearer ${RAW}` } }),
  );
  assertEquals(res.status, 404);
});

Deno.test("stableStringify는 키 순서와 상관없다", () => {
  assertEquals(stableStringify({ b: 1, a: [1, { d: 2, c: 3 }] }), stableStringify({ a: [1, { c: 3, d: 2 }], b: 1 }));
  assertEquals(stableStringify({ a: 1, b: undefined }), stableStringify({ a: 1 }));
});

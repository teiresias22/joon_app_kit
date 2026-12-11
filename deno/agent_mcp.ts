// agent-api 위의 원격 MCP 서버(Streamable HTTP, 상태 없음) — 설계: "AI 커넥터 설계 — MCP + OAuth (v2)" MCP 서버 절.
// 정본 = joon_app_kit/deno/agent_mcp.ts. 앱 레포 사본은 tools/sync_deno.sh로 배포한다. 런타임 중립(Web API만).
//
// POST <basePath>/mcp 한 곳에서 JSON-RPC 한 건을 받아 JSON 한 건으로 답한다(SSE 없음, 세션 id 없음).
// 도구 호출은 v1 요청(Request)으로 바꿔 agentApiHandler에 넘긴다 — 키 확인·스코프·속도·멱등·감사는 v1 그대로.
// 그 밖의 경로는 v1 핸들러로 그대로 넘긴다.

import { type AgentStore, ApiError, type Scope, sha256Hex } from "./agent_api.ts";

export type McpRequest = {
  method: "GET" | "POST" | "PATCH" | "DELETE";
  /** basePath 뒤의 v1 경로. 경로 값은 encodeURIComponent로 넣는다. */
  path: string;
  query?: Record<string, string | undefined>;
  body?: Record<string, unknown>;
};

export type McpTool = {
  name: string;
  title?: string;
  /** AI가 읽는 설명(영어). 앱 내부 값(색 번호 등)의 뜻을 적는다. */
  description: string;
  inputSchema: Record<string, unknown>;
  scope: Scope;
  /** 지우거나 되돌릴 수 없는 쓰기(destructiveHint). */
  destructive?: boolean;
  /** 같은 인자로 여러 번 불러도 결과가 같다(idempotentHint). */
  idempotent?: boolean;
  /** 인자 → v1 요청. 인자가 틀리면 ApiError(400)를 던진다. */
  toRequest(args: Record<string, unknown>): McpRequest;
};

export type McpConfig = {
  tools: McpTool[];
  /** agentApiHandler — MCP 이외 경로와 도구 호출을 처리한다. */
  api: (req: Request) => Promise<Response>;
  findKey: AgentStore["findKey"];
  server: { name: string; version: string; title?: string };
  /** initialize 응답의 instructions — 이 서버를 언제·어떻게 쓰는지. */
  instructions?: string;
  /** agentApiHandler와 같은 값. Supabase는 "/agent-api". */
  basePath?: string;
  /** 2단계(OAuth): 401의 WWW-Authenticate에 넣을 보호 자원 메타데이터 주소. */
  resourceMetadataUrl?: string;
  /** 같은 쓰기 호출(같은 도구·인자)을 한 번만 반영하는 기간. 기본 10분. */
  idemWindowMs?: number;
  now?: () => number;
};

export const MCP_VERSIONS = ["2025-11-25", "2025-06-18", "2025-03-26"];

type Rpc = { jsonrpc?: string; id?: string | number | null; method?: string; params?: Record<string, unknown> };

const json = (body: unknown, status = 200, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json", ...headers } });

const rpcError = (id: Rpc["id"], code: number, message: string, status = 200) =>
  json({ jsonrpc: "2.0", id: id ?? null, error: { code, message } }, status);

const toolText = (text: string, isError = false) => ({ content: [{ type: "text", text }], ...(isError ? { isError } : {}) });

/** 키 순서와 상관없는 직렬화 — 같은 인자면 같은 멱등 키가 나오게. */
export function stableStringify(v: unknown): string {
  if (Array.isArray(v)) return `[${v.map(stableStringify).join(",")}]`;
  if (v && typeof v === "object") {
    const o = v as Record<string, unknown>;
    return `{${Object.keys(o).sort().filter((k) => o[k] !== undefined).map((k) => `${JSON.stringify(k)}:${stableStringify(o[k])}`).join(",")}}`;
  }
  return JSON.stringify(v ?? null);
}

export function mcpHandler(cfg: McpConfig): (req: Request) => Promise<Response> {
  const base = (cfg.basePath ?? "").replace(/\/$/, "");
  const window = cfg.idemWindowMs ?? 10 * 60_000;
  const now = cfg.now ?? Date.now;
  const byName = new Map(cfg.tools.map((t) => [t.name, t]));
  const challenge = cfg.resourceMetadataUrl
    ? `Bearer resource_metadata="${cfg.resourceMetadataUrl}"`
    : `Bearer realm="${cfg.server.name}"`;
  const unauthorized = (code: string) =>
    json({ error: code }, 401, { "WWW-Authenticate": `${challenge}, error="invalid_token"` });

  const describe = (t: McpTool) => ({
    name: t.name,
    ...(t.title ? { title: t.title } : {}),
    description: t.description,
    inputSchema: t.inputSchema,
    annotations: {
      ...(t.title ? { title: t.title } : {}),
      readOnlyHint: t.scope === "read",
      ...(t.scope === "write" ? { destructiveHint: !!t.destructive, idempotentHint: !!t.idempotent } : {}),
      openWorldHint: false,
    },
  });

  async function callTool(tool: McpTool, args: Record<string, unknown>, raw: string): Promise<unknown> {
    let r: McpRequest;
    try {
      r = tool.toRequest(args);
    } catch (e) {
      if (e instanceof ApiError) return toolText(`${e.code}: ${e.message}`, true);
      throw e;
    }
    const qs = new URLSearchParams();
    for (const [k, v] of Object.entries(r.query ?? {})) if (v !== undefined) qs.set(k, v);
    const headers: Record<string, string> = { Authorization: `Bearer ${raw}`, "X-Mcp-Tool": tool.name };
    if (r.method === "POST") {
      const bucket = Math.floor(now() / window);
      headers["Idempotency-Key"] = `mcp:${await sha256Hex(`${tool.name}|${stableStringify(args)}|${bucket}`)}`;
    }
    if (r.body) headers["Content-Type"] = "application/json";
    const res = await cfg.api(
      new Request(`http://internal${base}${r.path}${qs.size ? `?${qs}` : ""}`, {
        method: r.method,
        headers,
        body: r.body ? JSON.stringify(r.body) : undefined,
      }),
    );
    const text = await res.text();
    if (res.ok) return toolText(text || "{}");
    let body: { error?: string; message?: string } = {};
    try {
      body = JSON.parse(text);
    } catch { /* 본문 없음 */ }
    const code = body.error ?? `http_${res.status}`;
    const retry = res.headers.get("Retry-After");
    const msg = res.status === 429 && retry ? `try again in ${retry} s` : body.message ?? code;
    if (res.status >= 500) return toolText(`${code}: temporary server error, try again`, true);
    return toolText(`${code}: ${msg}`, true);
  }

  return async (req) => {
    const url = new URL(req.url);
    let path = url.pathname;
    const at = base ? path.indexOf(base) : -1;
    if (at >= 0) path = path.slice(at + base.length) || "/";
    if (path.replace(/\/$/, "") !== "/mcp") return cfg.api(req);
    if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405, { Allow: "POST" });

    // 키 — initialize부터 매번 확인한다(키 없이 연결되는 일이 없게)
    const raw = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "").trim();
    if (!raw) return unauthorized("missing_key");
    let scopes: string[];
    try {
      const key = await cfg.findKey(await sha256Hex(raw));
      if (!key || key.revoked_at) return unauthorized("invalid_key");
      scopes = key.scopes;
    } catch (e) {
      console.error("mcp findKey", e);
      return rpcError(null, -32603, "server error", 500);
    }

    let msg: Rpc;
    try {
      msg = JSON.parse(await req.text());
    } catch {
      return rpcError(null, -32700, "parse error", 400);
    }
    if (!msg || typeof msg !== "object" || Array.isArray(msg)) return rpcError(null, -32600, "one JSON-RPC message per request", 400);
    // 알림·응답(id 없음)은 받기만 한다
    if (msg.id === undefined || msg.id === null || typeof msg.method !== "string") return new Response(null, { status: 202 });
    const { id } = msg;
    const params = msg.params ?? {};
    const ok = (result: unknown) => json({ jsonrpc: "2.0", id, result });

    try {
      switch (msg.method) {
        case "initialize": {
          const asked = typeof params.protocolVersion === "string" ? params.protocolVersion : "";
          return ok({
            protocolVersion: MCP_VERSIONS.includes(asked) ? asked : MCP_VERSIONS[0],
            capabilities: { tools: { listChanged: false } },
            serverInfo: cfg.server,
            ...(cfg.instructions ? { instructions: cfg.instructions } : {}),
          });
        }
        case "ping":
          return ok({});
        case "tools/list":
          return ok({ tools: cfg.tools.filter((t) => scopes.includes(t.scope)).map(describe) });
        case "tools/call": {
          const tool = typeof params.name === "string" ? byName.get(params.name) : undefined;
          if (!tool) return rpcError(id, -32602, `unknown tool: ${String(params.name)}`);
          const args = params.arguments ?? {};
          if (typeof args !== "object" || Array.isArray(args)) return rpcError(id, -32602, "arguments must be an object");
          if (!scopes.includes(tool.scope)) {
            return ok(toolText("insufficient_scope: this connection is read-only; ask the user to allow writing in the app", true));
          }
          return ok(await callTool(tool, args as Record<string, unknown>, raw));
        }
        default:
          return rpcError(id, -32601, `method not found: ${msg.method}`);
      }
    } catch (e) {
      console.error("mcp", msg.method, e);
      return rpcError(id, -32603, "server error");
    }
  };
}

// ── 인자 도우미 — 틀리면 ApiError(400): 도구 결과 isError로 돌아가 AI가 고쳐 다시 부른다 ──

export function argString(args: Record<string, unknown>, k: string, required: true): string;
export function argString(args: Record<string, unknown>, k: string, required?: false): string | undefined;
export function argString(args: Record<string, unknown>, k: string, required = false): string | undefined {
  const v = args[k];
  if (v === undefined || v === null || v === "") {
    if (required) throw new ApiError(400, "invalid_argument", `${k} is required`);
    return undefined;
  }
  if (typeof v !== "string") throw new ApiError(400, "invalid_argument", `${k} must be a string`);
  return v;
}

/** 허용 목록에 없는 인자가 오면 400 — v1 onlyFields와 같은 이유. */
export function onlyArgs(args: Record<string, unknown>, allowed: readonly string[]): void {
  const extra = Object.keys(args).filter((k) => !allowed.includes(k));
  if (extra.length) throw new ApiError(400, "unknown_argument", `unknown argument(s): ${extra.join(", ")}`);
}

/** undefined 값을 뺀 본문(보내지 않은 칸은 v1이 건드리지 않는다). */
export function compact(o: Record<string, unknown>): Record<string, unknown> {
  return Object.fromEntries(Object.entries(o).filter(([, v]) => v !== undefined));
}

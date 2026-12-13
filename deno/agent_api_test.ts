// cd deno && deno test agent_api_test.ts
import { assert, assertEquals } from "jsr:@std/assert@1.0.13";
import {
  addDays,
  agentApiHandler,
  type AgentKey,
  type AgentStore,
  ApiError,
  type AuditEntry,
  daysBetween,
  isDate,
  midnightIn,
  RateLimiter,
  reqTz,
  sha256Hex,
  type StoredResponse,
  todayIn,
} from "./agent_api.ts";
import { customToken } from "./agent_api_firebase.ts";

const RAW = "cod_testkey";
const USER = "6f1c1e2a-0000-4000-8000-000000000001";

async function memoryStore(scopes = ["read", "write"], over: Partial<AgentStore> = {}) {
  const hash = await sha256Hex(RAW);
  const keys = new Map<string, AgentKey>([[hash, { id: "k1", user_id: USER, scopes, revoked_at: null }]]);
  const audits: AuditEntry[] = [];
  const idem = new Map<string, StoredResponse>();
  const store: AgentStore = {
    findKey: (h) => Promise.resolve(keys.get(h) ?? null),
    touchKey: () => Promise.resolve(),
    audit: (e) => (audits.push(e), Promise.resolve()),
    getIdempotent: (k, i) => Promise.resolve(idem.get(`${k}/${i}`) ?? null),
    putIdempotent: (k, i, r) => (idem.set(`${k}/${i}`, r), Promise.resolve()),
    userToken: () => Promise.resolve("user-token"),
    ...over,
  };
  return { store, audits, keys, hash };
}

let created = 0;
const routes = [
  {
    method: "GET" as const,
    pattern: "/v1/days/:date",
    scope: "read" as const,
    handler: (c: { params: Record<string, string>; token: string }) =>
      Promise.resolve(
        c.params.date === "2026-01-01"
          ? { body: { date: c.params.date, token: c.token }, targetId: c.params.date }
          : Promise.reject(new ApiError(404, "not_found")),
      ),
  },
  {
    method: "POST" as const,
    pattern: "/v1/days",
    scope: "write" as const,
    handler: (c: { body: Record<string, unknown> }) => Promise.resolve({ status: 201, body: { n: ++created, ...c.body } }),
  },
];

const req = (method: string, path: string, init: { key?: string | null; body?: unknown; idem?: string } = {}) =>
  new Request(`https://x.supabase.co/functions/v1/agent-api${path}`, {
    method,
    headers: {
      ...(init.key === null ? {} : { Authorization: `Bearer ${init.key ?? RAW}` }),
      ...(init.idem ? { "Idempotency-Key": init.idem } : {}),
    },
    body: init.body === undefined ? undefined : JSON.stringify(init.body),
  });

Deno.test("키 없음·틀린 키·해지된 키는 401", async () => {
  const { store, keys, hash } = await memoryStore();
  const h = agentApiHandler({ routes, store, basePath: "/agent-api" });
  assertEquals((await h(req("GET", "/v1/days/2026-01-01", { key: null }))).status, 401);
  assertEquals((await h(req("GET", "/v1/days/2026-01-01", { key: "nope" }))).status, 401);
  keys.get(hash)!.revoked_at = "2026-01-01T00:00:00Z";
  assertEquals((await h(req("GET", "/v1/days/2026-01-01"))).status, 401);
});

Deno.test("읽기 성공은 사용자 토큰을 핸들러에 넘기고 패턴·대상으로 감사한다", async () => {
  const { store, audits } = await memoryStore();
  const h = agentApiHandler({ routes, store, basePath: "/agent-api" });
  const res = await h(req("GET", "/v1/days/2026-01-01"));
  assertEquals(res.status, 200);
  assertEquals(await res.json(), { date: "2026-01-01", token: "user-token" });
  assertEquals(audits[0], {
    key_id: "k1",
    user_id: USER,
    method: "GET",
    path: "/v1/days/:date",
    status: 200,
    target_id: "2026-01-01",
  });
});

Deno.test("없는 경로 404, 다른 메서드 405, 핸들러 ApiError는 그 상태", async () => {
  const { store } = await memoryStore();
  const h = agentApiHandler({ routes, store, basePath: "/agent-api" });
  assertEquals((await h(req("GET", "/v1/nope"))).status, 404);
  assertEquals((await h(req("DELETE", "/v1/days"))).status, 405);
  const r = await h(req("GET", "/v1/days/2026-02-02"));
  assertEquals(r.status, 404);
  assertEquals((await r.json()).error, "not_found");
});

Deno.test("read 키로 쓰기는 403", async () => {
  const { store } = await memoryStore(["read"]);
  const h = agentApiHandler({ routes, store, basePath: "/agent-api" });
  assertEquals((await h(req("POST", "/v1/days", { body: {}, idem: "a" }))).status, 403);
});

Deno.test("POST는 Idempotency-Key가 필요하고 같은 키면 같은 응답을 다시 준다", async () => {
  const { store } = await memoryStore();
  const h = agentApiHandler({ routes, store, basePath: "/agent-api" });
  assertEquals((await h(req("POST", "/v1/days", { body: { a: 1 } }))).status, 400);
  const first = await (await h(req("POST", "/v1/days", { body: { a: 1 }, idem: "i1" }))).json();
  const againRes = await h(req("POST", "/v1/days", { body: { a: 1 }, idem: "i1" }));
  assertEquals(againRes.headers.get("Idempotent-Replay"), "true");
  assertEquals(await againRes.json(), first);
  const other = await (await h(req("POST", "/v1/days", { body: { a: 1 }, idem: "i2" }))).json();
  assertEquals(other.n, first.n + 1);
});

Deno.test("깨진 JSON·배열 본문은 400", async () => {
  const { store } = await memoryStore();
  const h = agentApiHandler({ routes, store, basePath: "/agent-api" });
  const bad = new Request("https://x/agent-api/v1/days", {
    method: "POST",
    headers: { Authorization: `Bearer ${RAW}`, "Idempotency-Key": "z" },
    body: "{",
  });
  assertEquals((await h(bad)).status, 400);
  assertEquals((await h(req("POST", "/v1/days", { body: [1], idem: "y" }))).status, 400);
});

Deno.test("토큰을 만들 수 없는 계정은 409", async () => {
  const { store } = await memoryStore(undefined, { userToken: () => Promise.resolve(null) });
  const h = agentApiHandler({ routes, store, basePath: "/agent-api" });
  assertEquals((await h(req("GET", "/v1/days/2026-01-01"))).status, 409);
});

Deno.test("속도 제한: 분당 상한을 넘으면 429와 Retry-After", async () => {
  const { store } = await memoryStore();
  let t = 1_000_000;
  const h = agentApiHandler({ routes, store, basePath: "/agent-api", limits: { perMinute: 2, writesPerMinute: 1 }, now: () => t });
  assertEquals((await h(req("GET", "/v1/days/2026-01-01"))).status, 200);
  assertEquals((await h(req("GET", "/v1/days/2026-01-01"))).status, 200);
  const r = await h(req("GET", "/v1/days/2026-01-01"));
  assertEquals(r.status, 429);
  assert(Number(r.headers.get("Retry-After")) >= 1);
  t += 61_000;
  assertEquals((await h(req("GET", "/v1/days/2026-01-01"))).status, 200);
});

Deno.test("RateLimiter: 쓰기 상한은 따로", () => {
  const l = new RateLimiter(10, 1);
  assertEquals(l.take("k", true, 0), 0);
  assert(l.take("k", true, 1) > 0);
  assertEquals(l.take("k", false, 2), 0);
});

Deno.test("날짜 도우미", () => {
  assert(isDate("2026-02-28"));
  assert(!isDate("2026-02-30"));
  assert(!isDate("2026-2-3"));
  assertEquals(addDays("2026-03-01", -1), "2026-02-28");
  assertEquals(daysBetween("2026-12-09", "2026-12-11"), 2);
  // 2026-12-10T16:00Z = 서울 12-11 01:00
  assertEquals(todayIn("Asia/Seoul", Date.parse("2026-12-10T16:00:00Z")), "2026-12-11");
  assertEquals(todayIn("America/Los_Angeles", Date.parse("2026-12-10T16:00:00Z")), "2026-12-10");
  assertEquals(midnightIn("2026-12-11", "Asia/Seoul"), "2026-12-10T15:00:00.000Z");
  assertEquals(midnightIn("2026-07-01", "America/New_York"), "2026-07-01T04:00:00.000Z");
  assertEquals(reqTz("Asia/Seoul"), "Asia/Seoul");
  let threw = false;
  try {
    reqTz("KST");
  } catch (e) {
    threw = e instanceof ApiError;
  }
  assert(threw);
});

Deno.test("Firebase custom token: RS256 서명이 공개키로 검증된다", async () => {
  const kp = await crypto.subtle.generateKey(
    { name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" },
    true,
    ["sign", "verify"],
  );
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", kp.privateKey));
  const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...der))}\n-----END PRIVATE KEY-----`;
  const tok = await customToken({ client_email: "sa@x.iam.gserviceaccount.com", private_key: pem }, "uid-1", 1_000_000);
  const [h, p, s] = tok.split(".");
  const dec = (x: string) => Uint8Array.from(atob(x.replace(/-/g, "+").replace(/_/g, "/") + "==".slice(0, (4 - (x.length % 4)) % 4)), (c) => c.charCodeAt(0));
  assert(await crypto.subtle.verify("RSASSA-PKCS1-v1_5", kp.publicKey, dec(s), new TextEncoder().encode(`${h}.${p}`)));
  const claims = JSON.parse(new TextDecoder().decode(dec(p)));
  assertEquals(claims.uid, "uid-1");
  assertEquals(claims.exp - claims.iat, 3600);
});

// ── 동시 멱등(Codex 리뷰 #1: 같은 키 동시 요청이 두 번 쓰였다) ─────────────────

const slowPost = (counter: { n: number }, ms = 20, fail = false) => [{
  method: "POST" as const,
  pattern: "/v1/days",
  scope: "write" as const,
  handler: async () => {
    const n = ++counter.n;
    await new Promise((r) => setTimeout(r, ms));
    if (fail) throw new ApiError(422, "nope");
    return { status: 201, body: { n } };
  },
}];

Deno.test("같은 멱등 키 동시 요청은 한 번만 실행하고 둘 다 같은 응답", async () => {
  const { store } = await memoryStore();
  const counter = { n: 0 };
  const h = agentApiHandler({ routes: slowPost(counter), store, basePath: "/agent-api" });
  const res = await Promise.all([1, 2, 3].map(() => h(req("POST", "/v1/days", { body: {}, idem: "same" }))));
  assertEquals(counter.n, 1);
  const bodies = await Promise.all(res.map((r) => r.json()));
  assertEquals(bodies, [{ n: 1 }, { n: 1 }, { n: 1 }]);
  assertEquals(res.filter((r) => r.headers.get("Idempotent-Replay") === "true").length, 2);
});

Deno.test("동시 요청 중 앞 요청이 실패하면 뒤 요청이 다시 실행한다", async () => {
  const { store } = await memoryStore();
  const counter = { n: 0 };
  const h = agentApiHandler({ routes: slowPost(counter, 5, true), store, basePath: "/agent-api" });
  const res = await Promise.all([1, 2].map(() => h(req("POST", "/v1/days", { body: {}, idem: "f" }))));
  assertEquals(res.map((r) => r.status), [422, 422]);
  assertEquals(counter.n, 2);
});

/** claimIdempotent가 있는 저장소 — 다른 인스턴스와 공유하는 DB처럼. */
function claimingStore(base: AgentStore) {
  const rows = new Map<string, StoredResponse | "pending">();
  const k = (a: string, b: string) => `${a}/${b}`;
  const s: AgentStore = {
    ...base,
    getIdempotent: (a, b) => {
      const v = rows.get(k(a, b));
      return Promise.resolve(v && v !== "pending" ? v : null);
    },
    putIdempotent: (a, b, r) => (rows.set(k(a, b), r), Promise.resolve()),
    claimIdempotent: (a, b) => {
      const v = rows.get(k(a, b));
      if (!v) return (rows.set(k(a, b), "pending"), Promise.resolve("claimed" as const));
      return Promise.resolve(v === "pending" ? "busy" as const : v);
    },
    releaseIdempotent: (a, b) => {
      if (rows.get(k(a, b)) === "pending") rows.delete(k(a, b));
      return Promise.resolve();
    },
  };
  return { store: s, rows };
}

Deno.test("다른 인스턴스가 실행 중이면 기다렸다 그 응답을 다시 주고, 끝나지 않으면 409", async () => {
  const { store: base } = await memoryStore();
  const { store, rows } = claimingStore(base);
  const counter = { n: 0 };
  const h = agentApiHandler({ routes: slowPost(counter), store, basePath: "/agent-api", idempotencyWait: { tries: 5, ms: 5 } });

  rows.set("k1/other", "pending"); // 다른 인스턴스가 잡았다
  setTimeout(() => rows.set("k1/other", { status: 201, body: { n: 99 } }), 12);
  const replay = await h(req("POST", "/v1/days", { body: {}, idem: "other" }));
  assertEquals(replay.status, 201);
  assertEquals(replay.headers.get("Idempotent-Replay"), "true");
  assertEquals(await replay.json(), { n: 99 });
  assertEquals(counter.n, 0);

  rows.set("k1/stuck", "pending");
  const busy = await h(req("POST", "/v1/days", { body: {}, idem: "stuck" }));
  assertEquals(busy.status, 409);
  assertEquals((await busy.json()).error, "idempotency_in_progress");
  assertEquals(busy.headers.get("Retry-After"), "1");
  assertEquals(counter.n, 0);
});

Deno.test("잡은 키는 성공하면 응답으로 바뀌고, 실패·잘못된 본문이면 풀린다", async () => {
  const { store: base } = await memoryStore();
  const { store, rows } = claimingStore(base);
  const counter = { n: 0 };
  const ok = agentApiHandler({ routes: slowPost(counter, 1), store, basePath: "/agent-api" });
  assertEquals((await ok(req("POST", "/v1/days", { body: {}, idem: "a" }))).status, 201);
  assertEquals(rows.get("k1/a"), { status: 201, body: { n: 1 } });

  const bad = agentApiHandler({ routes: slowPost(counter, 1, true), store, basePath: "/agent-api" });
  assertEquals((await bad(req("POST", "/v1/days", { body: {}, idem: "b" }))).status, 422);
  assertEquals(rows.has("k1/b"), false);
  assertEquals((await bad(req("POST", "/v1/days", { body: [1], idem: "c" }))).status, 400);
  assertEquals(rows.has("k1/c"), false);
});

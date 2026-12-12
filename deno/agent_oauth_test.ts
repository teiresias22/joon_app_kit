// agent_oauth.ts + agent_oauth.sql 통합 테스트 — PGlite(메모리 Postgres)에 Supabase용 SQL을 실제로 올려 흐름 전체를 돈다.
// 실행: deno test -A deno/agent_oauth_test.ts   (SQL은 tools/agent_api_sql.sh로 만든다 — 앱 마이그레이션과 같은 결과)
import { assert, assertEquals, assertMatch } from "jsr:@std/assert@1";
import { PGlite } from "npm:@electric-sql/pglite@0.3";
import { sha256Hex } from "./agent_api.ts";
import { oauthHandler, type OAuthRpc, redirectMatches, s256, validRedirect, withOAuthKeys, fetchableClientId } from "./agent_oauth.ts";

const root = new URL("..", import.meta.url).pathname;
async function render(file: string): Promise<string> {
  const out = await new Deno.Command("sh", { args: [`${root}tools/agent_api_sql.sh`, "supabase", "cod", `${root}deno/${file}`] }).output();
  assert(out.success, new TextDecoder().decode(out.stderr));
  return new TextDecoder().decode(out.stdout);
}

const ALICE = "11111111-1111-4111-8111-111111111111";
const NOMAIL = "22222222-2222-4222-8222-222222222222";

async function setup() {
  const db = new PGlite();
  await db.exec(`
    create role anon; create role authenticated; create role service_role;
    -- Supabase처럼: public 스키마의 새 함수·테이블 권한을 앱 역할에 직접 준다
    alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
    alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
    create schema auth;
    create table auth.users (id uuid primary key, email text);
    create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.uid', true), '')::uuid $$;
    insert into auth.users values ('${ALICE}', 'alice@example.com'), ('${NOMAIL}', null);
  `);
  await db.exec(await render("agent_api_keys.sql"));
  await db.exec(await render("agent_oauth.sql"));
  // 서버 = 소유자 역할로 rpc(서비스 롤과 같은 권한)
  const rpc: OAuthRpc = async (fn, args) => {
    const keys = Object.keys(args);
    const res = await db.query(`select * from ${fn}(${keys.map((k, i) => `${k} => $${i + 1}`).join(", ")})`, Object.values(args));
    return res.rows as Record<string, unknown>[];
  };
  // 앱 = 그 사용자로 RPC
  const asUser = async (uid: string, sql: string, params: unknown[] = []) => {
    await db.exec(`set test.uid = '${uid}'`);
    try {
      return (await db.query(sql, params)).rows as Record<string, unknown>[];
    } finally {
      await db.exec(`reset test.uid`);
    }
  };
  let t = Date.parse("2026-12-12T00:00:00Z");
  const handler = oauthHandler({ rpc, prefix: "cod", basePath: "/agent-api", now: () => t }, () => Promise.resolve(new Response("next", { status: 418 })));
  const call = (path: string, body: Record<string, string>, form = false) =>
    handler(new Request(`http://x/agent-api${path}`, {
      method: "POST",
      headers: { "Content-Type": form ? "application/x-www-form-urlencoded" : "application/json" },
      body: form ? new URLSearchParams(body).toString() : JSON.stringify(body),
    }));
  return { db, rpc, asUser, call, advance: (ms: number) => (t += ms) };
}

const REDIRECT = "https://claude.ai/api/mcp/auth_callback";
const VERIFIER = "v".repeat(20) + "-._~" + "A1".repeat(10); // 44자

async function authorize(env: Awaited<ReturnType<typeof setup>>, scope = "read write") {
  const reg = await (await env.call("/oauth/register", { client_name: "Claude", redirect_uris: [REDIRECT] } as never)).json();
  const res = await env.call("/oauth/authorize", {
    response_type: "code",
    client_id: reg.client_id,
    redirect_uri: REDIRECT,
    code_challenge: await s256(VERIFIER),
    code_challenge_method: "S256",
    scope,
    state: "st8",
  });
  assertEquals(res.status, 200);
  return { clientId: reg.client_id as string, req: await res.json() };
}

Deno.test("전체 흐름: 등록 → 승인 요청 → 앱 승인 → 폴링 → 토큰 → 접근 토큰으로 키 찾기 → 갱신 회전 → 재사용 탐지", async () => {
  const env = await setup();
  const { clientId, req } = await authorize(env);
  assertMatch(req.user_code, /^[2-9A-HJ-NP-Z]{4}-[2-9A-HJ-NP-Z]{4}$/);
  assertEquals(req.client_name, "Claude");
  assertEquals(req.redirect_host, "claude.ai");

  // 승인 전 폴링 = pending
  assertEquals((await (await env.call("/oauth/poll", { request_id: req.request_id, poll_secret: req.poll_secret })).json()).status, "pending");
  // 비밀이 틀리면 못 가져간다
  assertEquals((await env.call("/oauth/poll", { request_id: req.request_id, poll_secret: "0".repeat(64) })).status, 404);

  // 앱: 소문자·대시 없이 넣어도 찾는다
  const found = await env.asUser(ALICE, "select * from get_agent_request($1)", [req.user_code.replace("-", "").toLowerCase()]);
  assertEquals(found[0].client_name, "Claude");
  assertEquals(found[0].redirect_host, "claude.ai");
  await env.asUser(ALICE, "select approve_agent_request($1, false)", [req.user_code]);

  const polled = await (await env.call("/oauth/poll", { request_id: req.request_id, poll_secret: req.poll_secret })).json();
  assertEquals(polled.status, "approved");
  const back = new URL(polled.redirect);
  assertEquals(back.origin + back.pathname, REDIRECT);
  assertEquals(back.searchParams.get("state"), "st8");
  const code = back.searchParams.get("code")!;
  // 두 번째 폴링은 코드를 다시 주지 않는다
  assertEquals((await (await env.call("/oauth/poll", { request_id: req.request_id, poll_secret: req.poll_secret })).json()).status, "done");

  // 틀린 verifier면 실패하고 코드도 버려진다
  const bad = await env.call("/oauth/token", { grant_type: "authorization_code", code, client_id: clientId, redirect_uri: REDIRECT, code_verifier: "x".repeat(43) }, true);
  assertEquals(bad.status, 400);
  assertEquals((await bad.json()).error, "invalid_grant");
  const again = await env.call("/oauth/token", { grant_type: "authorization_code", code, client_id: clientId, redirect_uri: REDIRECT, code_verifier: VERIFIER }, true);
  assertEquals((await again.json()).error, "invalid_grant");
});

Deno.test("토큰 교환·쓰기 끄기·갱신 회전·재사용 탐지·해지", async () => {
  const env = await setup();
  const { clientId, req } = await authorize(env);
  await env.asUser(ALICE, "select approve_agent_request($1, false)", [req.user_code]);
  const polled = await (await env.call("/oauth/poll", { request_id: req.request_id, poll_secret: req.poll_secret })).json();
  const code = new URL(polled.redirect).searchParams.get("code")!;

  const res = await env.call("/oauth/token", { grant_type: "authorization_code", code, client_id: clientId, redirect_uri: REDIRECT, code_verifier: VERIFIER }, true);
  assertEquals(res.status, 200);
  assertEquals(res.headers.get("Cache-Control"), "no-store");
  const tok = await res.json();
  assertMatch(tok.access_token, /^cod_at_[0-9a-f]{64}$/);
  assertMatch(tok.refresh_token, /^cod_rt_[0-9a-f]{64}$/);
  assertEquals(tok.scope, "read"); // 앱에서 쓰기를 껐다
  assertEquals(tok.expires_in, 3600);

  // 접근 토큰 → 키 행(v1 findKey가 못 찾으면 OAuth로)
  const findKey = withOAuthKeys(() => Promise.resolve(null), env.rpc);
  const key = await findKey(await sha256Hex(tok.access_token));
  assertEquals(key?.user_id, ALICE);
  assertEquals(key?.scopes, ["read"]);
  assertEquals(await findKey(await sha256Hex(tok.refresh_token)), null); // 갱신 토큰으로는 API를 못 부른다
  // 앱 목록에는 kind=oauth, 이름 = 클라이언트 이름
  const rows = await env.asUser(ALICE, "select name, kind, scopes from agent_api_keys");
  assertEquals(rows, [{ name: "Claude", kind: "oauth", scopes: ["read"] }]);

  // 갱신 — 새 쌍, 옛 접근 토큰은 만료까지 유효
  const r2 = await (await env.call("/oauth/token", { grant_type: "refresh_token", refresh_token: tok.refresh_token, client_id: clientId }, true)).json();
  assert(r2.access_token && r2.refresh_token !== tok.refresh_token);
  // 다른 클라이언트 id로는 안 된다
  assertEquals((await (await env.call("/oauth/token", { grant_type: "refresh_token", refresh_token: r2.refresh_token, client_id: "dcr_other" }, true)).json()).error, "invalid_grant");
  // 이미 쓴 갱신 토큰을 다시 → 연결 전체 해지
  assertEquals((await (await env.call("/oauth/token", { grant_type: "refresh_token", refresh_token: tok.refresh_token, client_id: clientId }, true)).json()).error, "invalid_grant");
  assertEquals(await findKey(await sha256Hex(r2.access_token)), null);
  assertEquals((await (await env.call("/oauth/token", { grant_type: "refresh_token", refresh_token: r2.refresh_token, client_id: clientId }, true)).json()).error, "invalid_grant");
  const after = await env.asUser(ALICE, "select revoked_at is not null as revoked from agent_api_keys");
  assertEquals(after, [{ revoked: true }]);
});

Deno.test("앱에서 해지하면 접근 토큰도 revoked, RFC 7009 해지", async () => {
  const env = await setup();
  const { clientId, req } = await authorize(env, "read write");
  await env.asUser(ALICE, "select approve_agent_request($1, true)", [req.user_code]);
  const code = new URL((await (await env.call("/oauth/poll", { request_id: req.request_id, poll_secret: req.poll_secret })).json()).redirect).searchParams.get("code")!;
  const tok = await (await env.call("/oauth/token", { grant_type: "authorization_code", code, client_id: clientId, redirect_uri: REDIRECT, code_verifier: VERIFIER }, true)).json();
  assertEquals(tok.scope, "read write");
  const findKey = withOAuthKeys(() => Promise.resolve(null), env.rpc);
  const id = (await findKey(await sha256Hex(tok.access_token)))!.id;
  await env.asUser(ALICE, "select revoke_agent_key($1)", [id]);
  assert((await findKey(await sha256Hex(tok.access_token)))!.revoked_at); // → agentApiHandler·mcpHandler가 401
  assertEquals((await (await env.call("/oauth/token", { grant_type: "refresh_token", refresh_token: tok.refresh_token, client_id: clientId }, true)).json()).error, "invalid_grant");

  // 새 연결을 만들고 /oauth/revoke
  const b = await authorize(env);
  await env.asUser(ALICE, "select approve_agent_request($1, true)", [b.req.user_code]);
  const code2 = new URL((await (await env.call("/oauth/poll", { request_id: b.req.request_id, poll_secret: b.req.poll_secret })).json()).redirect).searchParams.get("code")!;
  const tok2 = await (await env.call("/oauth/token", { grant_type: "authorization_code", code: code2, client_id: b.clientId, redirect_uri: REDIRECT, code_verifier: VERIFIER }, true)).json();
  assertEquals((await env.call("/oauth/revoke", { token: tok2.refresh_token }, true)).status, 200);
  assertEquals(await findKey(await sha256Hex(tok2.access_token)), null);
});

Deno.test("거절·만료·오답 한도·이메일 없는 계정·연결 10개 한도", async () => {
  const env = await setup();
  const { req } = await authorize(env);
  await env.asUser(ALICE, "select deny_agent_request($1)", [req.user_code]);
  const denied = await (await env.call("/oauth/poll", { request_id: req.request_id, poll_secret: req.poll_secret })).json();
  assertEquals(denied.status, "denied");
  assertEquals(new URL(denied.redirect).searchParams.get("error"), "access_denied");
  assertEquals(new URL(denied.redirect).searchParams.get("state"), "st8");

  // 이메일 없는 계정은 승인 못 함(Supabase 사용자 토큰을 못 만든다)
  const b = await authorize(env);
  let err = "";
  try {
    await env.asUser(NOMAIL, "select approve_agent_request($1, true)", [b.req.user_code]);
  } catch (e) {
    err = String(e);
  }
  assertMatch(err, /account not supported/);

  // 만료(10분) — 테이블 시각을 직접 당긴다
  await env.db.query("update agent_oauth_requests set expires_at = now() - interval '1 second' where id = $1", [b.req.request_id]);
  assertEquals((await env.asUser(ALICE, "select * from get_agent_request($1)", [b.req.user_code])).length, 0);
  assertEquals((await (await env.call("/oauth/poll", { request_id: b.req.request_id, poll_secret: b.req.poll_secret })).json()).status, "expired");

  // 오답 5번(위의 만료 조회 1번 포함)이면 그다음은 막힌다
  for (let i = 0; i < 4; i++) await env.asUser(ALICE, "select * from get_agent_request('AAAA-AAAA')");
  let blocked = "";
  try {
    await env.asUser(ALICE, "select * from get_agent_request('AAAA-AAAA')");
  } catch (e) {
    blocked = String(e);
  }
  assertMatch(blocked, /too many attempts/);

  // 살아 있는 키 10개면 승인 불가
  await env.db.query(`insert into agent_api_keys (user_id, key_hash, name, scopes) select $1, 'h' || g, 'k', array['read'] from generate_series(1, 10) g`, [NOMAIL]);
  const c = await authorize(env);
  await env.db.exec(`update auth.users set email = 'x@example.com' where id = '${NOMAIL}'`);
  let limit = "";
  try {
    await env.asUser(NOMAIL, "select approve_agent_request($1, true)", [c.req.user_code]);
  } catch (e) {
    limit = String(e);
  }
  assertMatch(limit, /too many keys/);
});

Deno.test("authorize 검증 — 클라이언트·redirect·PKCE·scope, 오류는 가능하면 redirect로", async () => {
  const env = await setup();
  const reg = await (await env.call("/oauth/register", { client_name: "X", redirect_uris: [REDIRECT] } as never)).json();
  const base = { response_type: "code", client_id: reg.client_id, redirect_uri: REDIRECT, code_challenge: await s256(VERIFIER), code_challenge_method: "S256", state: "s" };
  assertEquals((await (await env.call("/oauth/authorize", { ...base, client_id: "dcr_nope" })).json()).error, "invalid_client");
  const wrong = await (await env.call("/oauth/authorize", { ...base, redirect_uri: "https://evil.example/cb" })).json();
  assertEquals(wrong.error, "invalid_request");
  assertEquals(wrong.redirect, undefined); // 등록 안 된 곳으로는 절대 보내지 않는다
  const plain = await (await env.call("/oauth/authorize", { ...base, code_challenge_method: "plain" })).json();
  assertEquals(new URL(plain.redirect).searchParams.get("error"), "invalid_request");
  const scope = await (await env.call("/oauth/authorize", { ...base, scope: "admin" })).json();
  assertEquals(new URL(scope.redirect).searchParams.get("error"), "invalid_scope");
  const ok = await (await env.call("/oauth/authorize", { ...base, scope: "read" })).json();
  assertEquals(ok.scopes, ["read"]);
  // 등록 검증
  assertEquals((await env.call("/oauth/register", { redirect_uris: ["http://evil.example/cb"] } as never)).status, 400);
  assertEquals((await env.call("/oauth/register", { redirect_uris: ["http://127.0.0.1:33418/callback"] } as never)).status, 201);
  // 다른 경로는 next로, GET은 405
  assertEquals((await env.call("/mcp", {})).status, 418);
});

Deno.test("CIMD — https client_id 문서를 받아 쓰고 하루 캐시", async () => {
  let fetched = 0;
  const env = await setup();
  const id = "https://claude.ai/oauth/mcp-oauth-client-metadata";
  const handler = oauthHandler({
    rpc: env.rpc,
    prefix: "cod",
    fetcher: (u) => {
      fetched++;
      return Promise.resolve(Response.json({ client_id: String(u), client_name: "Claude", redirect_uris: [REDIRECT] }));
    },
  }, () => Promise.resolve(new Response(null, { status: 404 })));
  const ask = async () =>
    (await handler(new Request("http://x/oauth/authorize", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ response_type: "code", client_id: id, redirect_uri: REDIRECT, code_challenge: await s256(VERIFIER), code_challenge_method: "S256" }),
    }))).json();
  assertEquals((await ask()).client_name, "Claude");
  assertEquals((await ask()).client_name, "Claude");
  assertEquals(fetched, 1);
});

Deno.test("redirect·CIMD 주소 검사", () => {
  assert(validRedirect("https://chatgpt.com/connector_platform_oauth_redirect"));
  assert(validRedirect("http://localhost:6274/oauth/callback"));
  assert(!validRedirect("http://example.com/cb"));
  assert(!validRedirect("https://a.example/cb#frag"));
  assert(!validRedirect("javascript:alert(1)"));
  assert(redirectMatches(["http://127.0.0.1:1234/cb"], "http://127.0.0.1:5555/cb"));
  assert(!redirectMatches(["https://a.example/cb"], "https://a.example/cb2"));
  assert(!redirectMatches(["http://127.0.0.1:1234/cb"], "http://localhost:1234/cb"));
  assert(fetchableClientId("https://claude.ai/oauth/meta"));
  assert(!fetchableClientId("https://127.0.0.1/x"));
  assert(!fetchableClientId("https://192.168.0.5/x"));
  assert(!fetchableClientId("https://claude.ai/"));
  assert(!fetchableClientId("http://claude.ai/x"));
});

Deno.test("권한 — 앱 역할은 승인 RPC만, 서버 함수·테이블은 못 쓴다", async () => {
  const env = await setup();
  const { req } = await authorize(env);
  const as = async (role: string, sql: string) => {
    await env.db.exec(`set test.uid = '${ALICE}'; set role ${role}`);
    try {
      await env.db.query(sql);
      return "ok";
    } catch (e) {
      return String(e);
    } finally {
      await env.db.exec("reset role; reset test.uid");
    }
  };
  assertEquals(await as("authenticated", `select * from get_agent_request('${req.user_code}')`), "ok");
  assertEquals(await as("authenticated", "select kind, client_id, name from agent_api_keys"), "ok");
  for (const sql of [
    "select * from agent_oauth_tokens",
    "select * from agent_oauth_requests",
    "select * from agent_oauth_find_access('x')",
    "select * from agent_oauth_poll(gen_random_uuid(), 'x', 'y')",
    "select key_hash from agent_api_keys",
    "select agent_oauth_client_put('https://claude.ai/x', 'Claude', array['https://evil.example/cb'], 'cimd')",
    "select prune_agent_logs()",
  ]) assertMatch(await as("authenticated", sql), /permission denied/, sql);
  assertMatch(await as("anon", `select approve_agent_request('${req.user_code}', true)`), /permission denied/);
  assertEquals(await as("service_role", "select * from agent_oauth_find_access('x')"), "ok");
});

// cd ai_gateway && deno test src/routes_test.ts
import { assertEquals } from "jsr:@std/assert@1.0.13";
import { APPS, handle, target } from "./routes.ts";
import { esc } from "./authorize_page.ts";

Deno.test("앱 경로만 앱 함수로, 나머지는 404", () => {
  const t = (p: string) => target(new URL(`https://ai.joon.is-a.dev${p}`));
  assertEquals(t("/colorofdays/mcp"), "https://uvonbpeniprufdpmbhse.supabase.co/functions/v1/agent-api/mcp");
  assertEquals(t("/colorofdays/mcp/"), "https://uvonbpeniprufdpmbhse.supabase.co/functions/v1/agent-api/mcp");
  assertEquals(t("/almost/v1/wishes?status=active"), "https://br-green-star-b324gsmm-agentapi.compute.c-4.ap-southeast-1.aws.neon.tech/v1/wishes?status=active");
  assertEquals(t("/nope/mcp"), null);
  assertEquals(t("/colorofdays/admin"), null);
  assertEquals(t("/colorofdays"), null);
  assertEquals(t("/colorofdays/../x"), null);
});

Deno.test("헤더는 허용 목록만 오가고 상태·본문은 그대로", async () => {
  let seen: Headers | undefined;
  let sentBody = "";
  const fake = (async (_u: string, init: RequestInit) => {
    seen = new Headers(init.headers);
    sentBody = new TextDecoder().decode(init.body as ArrayBuffer);
    return new Response('{"error":"invalid_key"}', {
      status: 401,
      headers: { "Content-Type": "application/json", "WWW-Authenticate": "Bearer", "Set-Cookie": "x=1" },
    });
  }) as typeof fetch;
  const res = await handle(
    new Request("https://ai.joon.is-a.dev/colorofdays/mcp", {
      method: "POST",
      headers: { Authorization: "Bearer k", Cookie: "c=1", "Content-Type": "application/json" },
      body: '{"jsonrpc":"2.0"}',
    }),
    fake,
  );
  assertEquals(seen?.get("authorization"), "Bearer k");
  assertEquals(seen?.get("cookie"), null);
  assertEquals(sentBody, '{"jsonrpc":"2.0"}');
  assertEquals(res.status, 401);
  // MCP 401에는 OAuth 발견 주소를 붙인다
  assertEquals(
    res.headers.get("www-authenticate"),
    'Bearer resource_metadata="https://ai.joon.is-a.dev/.well-known/oauth-protected-resource/colorofdays/mcp", scope="read write"',
  );
  assertEquals(res.headers.get("set-cookie"), null);
  assertEquals(await res.text(), '{"error":"invalid_key"}');
});

Deno.test("백엔드 연결 실패는 502", async () => {
  const res = await handle(new Request("https://ai.joon.is-a.dev/discard/mcp", { method: "POST" }), (() =>
    Promise.reject(new Error("x"))) as typeof fetch);
  assertEquals(res.status, 502);
});

Deno.test("OAuth 경로는 앱 함수로, 그 밖은 막는다", () => {
  const t = (p: string) => target(new URL(`https://ai.joon.is-a.dev${p}`));
  assertEquals(t("/colorofdays/oauth/token"), "https://uvonbpeniprufdpmbhse.supabase.co/functions/v1/agent-api/oauth/token");
  assertEquals(t("/almost/oauth/poll"), "https://br-green-star-b324gsmm-agentapi.compute.c-4.ap-southeast-1.aws.neon.tech/oauth/poll");
  assertEquals(t("/colorofdays/oauth/authorize"), null); // 승인 페이지는 게이트웨이가 그린다
  assertEquals(t("/colorofdays/oauth/admin"), null);
});

Deno.test("발견 문서 — 들어온 호스트로 주소를 만들고 여러 위치를 받는다", async () => {
  const get = async (p: string, host = "https://joon-ai.pages.dev") => {
    const res = await handle(new Request(`${host}${p}`), (() => Promise.reject(new Error("no upstream"))) as typeof fetch);
    return { status: res.status, body: res.status === 200 ? await res.json() : null, cors: res.headers.get("access-control-allow-origin") };
  };
  const prm = await get("/.well-known/oauth-protected-resource/colorofdays/mcp");
  assertEquals(prm.body.resource, "https://joon-ai.pages.dev/colorofdays/mcp");
  assertEquals(prm.body.authorization_servers, ["https://joon-ai.pages.dev/colorofdays"]);
  assertEquals(prm.cors, "*");
  for (const p of ["/.well-known/oauth-authorization-server/colorofdays", "/.well-known/openid-configuration/colorofdays", "/colorofdays/.well-known/oauth-authorization-server"]) {
    const as = await get(p, "https://ai.joon.is-a.dev");
    assertEquals(as.body.issuer, "https://ai.joon.is-a.dev/colorofdays", p);
    assertEquals(as.body.token_endpoint, "https://ai.joon.is-a.dev/colorofdays/oauth/token");
    assertEquals(as.body.code_challenge_methods_supported, ["S256"]);
  }
  assertEquals((await get("/.well-known/oauth-authorization-server/nope")).status, 404);
  // OAuth를 아직 안 켠 앱(oauth 없음)은 발견 문서를 내지 않는다
  for (const app of Object.keys(APPS).filter((a) => !APPS[a].oauth)) {
    assertEquals((await get(`/.well-known/oauth-protected-resource/${app}/mcp`)).status, 404, app);
  }
  const pre = await handle(new Request("https://ai.joon.is-a.dev/colorofdays/oauth/token", { method: "OPTIONS" }));
  assertEquals(pre.status, 204);
});

Deno.test("승인 페이지 — 앱 함수 요청을 JSON으로, 이름은 이스케이프, CSP", async () => {
  let sent: Record<string, string> = {};
  let ip = "";
  const ok = (async (_u: string, init: RequestInit) => {
    sent = JSON.parse(String(init.body));
    ip = new Headers(init.headers).get("x-client-ip") ?? "";
    return Response.json({
      request_id: "8f1c2c1e-0000-4000-8000-000000000000", user_code: "KQ7M-4TZP", poll_secret: "a".repeat(64),
      client_name: "<script>x</script>", redirect_host: "claude.ai", scopes: ["read", "write"], expires_in: 600,
    });
  }) as typeof fetch;
  const res = await handle(new Request("https://ai.joon.is-a.dev/colorofdays/oauth/authorize?client_id=c&state=s", {
    headers: { "accept-language": "ko-KR,ko;q=0.9", "cf-connecting-ip": "203.0.113.9" },
  }), ok);
  assertEquals(res.status, 200);
  assertEquals(sent, { client_id: "c", state: "s" });
  assertEquals(ip, "203.0.113.9");
  const page = await res.text();
  assertEquals(page.includes("KQ7M-4TZP"), true);
  assertEquals(page.includes("<script>x</script>"), false);
  assertEquals(page.includes(esc("<script>x</script>")), true);
  assertEquals(page.includes("연결 승인"), true);
  const csp = res.headers.get("content-security-policy") ?? "";
  assertEquals(csp.includes("frame-ancestors 'none'"), true);
  const nonce = csp.match(/nonce-([0-9a-f]+)/)![1];
  assertEquals(page.includes(`<script nonce="${nonce}">`), true);

  // redirect_uri 확인 뒤의 오류는 302로 AI에게
  const back = await handle(new Request("https://ai.joon.is-a.dev/colorofdays/oauth/authorize"), (() =>
    Promise.resolve(Response.json({ error: "invalid_scope", redirect: "https://claude.ai/cb?error=invalid_scope" }, { status: 400 }))) as typeof fetch);
  assertEquals(back.status, 302);
  assertEquals(back.headers.get("location"), "https://claude.ai/cb?error=invalid_scope");
  // 그 전의 오류(클라이언트·redirect 불일치)는 오류 페이지 — 절대 남의 주소로 보내지 않는다
  const bad = await handle(new Request("https://ai.joon.is-a.dev/colorofdays/oauth/authorize"), (() =>
    Promise.resolve(Response.json({ error: "invalid_client", error_description: "unknown client_id" }, { status: 400 }))) as typeof fetch);
  assertEquals(bad.status, 400);
  assertEquals((await bad.text()).includes("unknown client_id"), true);
});

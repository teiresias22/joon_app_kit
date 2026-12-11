// cd ai_gateway && deno test src/routes_test.ts
import { assertEquals } from "jsr:@std/assert@1.0.13";
import { handle, target } from "./routes.ts";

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
  assertEquals(res.headers.get("www-authenticate"), "Bearer");
  assertEquals(res.headers.get("set-cookie"), null);
  assertEquals(await res.text(), '{"error":"invalid_key"}');
});

Deno.test("백엔드 연결 실패는 502", async () => {
  const res = await handle(new Request("https://ai.joon.is-a.dev/discard/mcp", { method: "POST" }), (() =>
    Promise.reject(new Error("x"))) as typeof fetch);
  assertEquals(res.status, 502);
});

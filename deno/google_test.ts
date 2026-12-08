// cd deno && deno test
import { assertEquals, assertRejects } from "jsr:@std/assert@1.0.13";
import { exportPKCS8, generateKeyPair } from "npm:jose@5.9.6";
import { fcmSend, googleAccessToken, parseServiceAccount } from "./google.ts";

async function account(email = "e@x") {
  const { privateKey } = await generateKeyPair("RS256", { extractable: true });
  return {
    project_id: "p",
    client_email: email,
    private_key: await exportPKCS8(privateKey),
  };
}

function stubFetch(responses: Response[]) {
  const real = globalThis.fetch;
  const calls: { url: string; init?: RequestInit }[] = [];
  globalThis.fetch = ((url: string, init?: RequestInit) => {
    calls.push({ url, init });
    return Promise.resolve(responses.shift()!);
  }) as typeof fetch;
  return { calls, restore: () => (globalThis.fetch = real) };
}

Deno.test("서비스 계정 JSON: 필드가 다 있어야 읽는다", () => {
  assertEquals(parseServiceAccount(undefined), null);
  assertEquals(parseServiceAccount("{broken"), null);
  assertEquals(parseServiceAccount('{"client_email":"e"}'), null);
  assertEquals(
    parseServiceAccount(
      '{"client_email":"e","private_key":"k","project_id":"p"}',
    )?.project_id,
    "p",
  );
});

Deno.test("OAuth 토큰: 시간 제한 signal, 실패는 상태만 담은 오류", async () => {
  const sa = await account();
  const stub = stubFetch([new Response("secret-body", { status: 500 })]);
  try {
    await assertRejects(
      () => googleAccessToken(sa, 1, "scope-fail"),
      Error,
      "Google OAuth 500",
    );
    assertEquals(stub.calls[0].init?.signal instanceof AbortSignal, true);
  } finally {
    stub.restore();
  }
});

Deno.test("OAuth 토큰: 계정·scope마다 캐시한다", async () => {
  const a = await account("a@x"), b = await account("b@x");
  const ok = (t: string) =>
    new Response(JSON.stringify({ access_token: t, expires_in: 3600 }));
  const stub = stubFetch([ok("A"), ok("B")]);
  try {
    assertEquals(await googleAccessToken(a, 1000, "s"), "A");
    assertEquals(await googleAccessToken(a, 2000, "s"), "A");
    assertEquals(await googleAccessToken(b, 2000, "s"), "B");
    assertEquals(stub.calls.length, 2);
  } finally {
    stub.restore();
  }
});

Deno.test("FCM: message를 감싸 보내고, 만료 토큰은 invalid", async () => {
  const stub = stubFetch([
    new Response("{}", { status: 200 }),
    new Response('{"error":{"details":[{"errorCode":"UNREGISTERED"}]}}', {
      status: 404,
    }),
    new Response("quota", { status: 429 }),
  ]);
  try {
    const ok = await fcmSend("p", "bearer", {
      token: "t",
      notification: { title: "x" },
    });
    assertEquals(ok, { ok: true, invalid: false, status: 200 });
    assertEquals(
      stub.calls[0].url,
      "https://fcm.googleapis.com/v1/projects/p/messages:send",
    );
    assertEquals(
      JSON.parse(stub.calls[0].init!.body as string).message.token,
      "t",
    );
    assertEquals((await fcmSend("p", "b", {})).invalid, true);
    const err = await fcmSend("p", "b", {});
    assertEquals([err.ok, err.invalid, err.error], [false, false, "quota"]);
  } finally {
    stub.restore();
  }
});

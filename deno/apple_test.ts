// cd deno && deno test
import { assertEquals, assertRejects } from "jsr:@std/assert@1.0.13";
import {
  decodeProtectedHeader,
  exportPKCS8,
  generateKeyPair,
  jwtVerify,
  SignJWT,
} from "npm:jose@5.9.6";
import {
  appleClientSecret,
  type AppleConfig,
  AppleError,
  exchangeAuthorizationCode,
  revokeAuthorizationCode,
  revokeRefreshToken,
} from "./apple.ts";

async function testConfig() {
  const { privateKey, publicKey } = await generateKeyPair("ES256", {
    extractable: true,
  });
  const config: AppleConfig = {
    teamId: "TEAM123456",
    keyId: "KEY1234567",
    clientId: "com.joondev.munjanggyeot",
    privateKey: await exportPKCS8(privateKey),
  };
  return { config, publicKey };
}

Deno.test("client_secret은 팀·키·번들 ID로 서명한 5분짜리 ES256 JWT다", async () => {
  const { config, publicKey } = await testConfig();
  const secret = await appleClientSecret(config);
  const { payload } = await jwtVerify(secret, publicKey, {
    audience: "https://appleid.apple.com",
  });
  assertEquals(decodeProtectedHeader(secret), {
    alg: "ES256",
    kid: "KEY1234567",
  });
  assertEquals(payload.iss, "TEAM123456");
  assertEquals(payload.sub, "com.joondev.munjanggyeot");
  assertEquals(payload.exp! - payload.iat!, 300);
});

function recordingFetch(status: number, body: unknown) {
  const calls: { url: string; form: URLSearchParams }[] = [];
  const fetcher = (async (url: string, init: RequestInit) => {
    calls.push({ url, form: init.body as URLSearchParams });
    return new Response(JSON.stringify(body), { status });
  }) as unknown as typeof fetch;
  return { calls, fetcher };
}

Deno.test("authorization code를 refresh token과 Apple 사용자 ID로 바꾼다", async () => {
  const { config } = await testConfig();
  const { privateKey } = await generateKeyPair("ES256");
  const idToken = await new SignJWT({}).setProtectedHeader({ alg: "ES256" })
    .setSubject("001234.abcd").sign(privateKey);
  const { calls, fetcher } = recordingFetch(200, {
    refresh_token: "r-token",
    id_token: idToken,
  });

  const result = await exchangeAuthorizationCode(config, "auth-code", fetcher);

  assertEquals(result, { refreshToken: "r-token", appleUserId: "001234.abcd" });
  assertEquals(calls[0].url, "https://appleid.apple.com/auth/token");
  assertEquals(calls[0].form.get("grant_type"), "authorization_code");
  assertEquals(calls[0].form.get("code"), "auth-code");
  assertEquals(calls[0].form.get("client_id"), "com.joondev.munjanggyeot");
});

Deno.test("연결 해제는 refresh token을 revoke 엔드포인트로 보낸다", async () => {
  const { config } = await testConfig();
  const { calls, fetcher } = recordingFetch(200, {});
  await revokeRefreshToken(config, "r-token", fetcher);
  assertEquals(calls[0].url, "https://appleid.apple.com/auth/revoke");
  assertEquals(calls[0].form.get("token"), "r-token");
  assertEquals(calls[0].form.get("token_type_hint"), "refresh_token");
});

Deno.test("Apple 오류는 코드와 함께 AppleError로 알린다", async () => {
  const { config } = await testConfig();
  const { fetcher } = recordingFetch(400, { error: "invalid_grant" });
  const error = await assertRejects(
    () => exchangeAuthorizationCode(config, "expired", fetcher),
    AppleError,
  );
  assertEquals(error.code, "invalid_grant");
});

Deno.test("탈퇴: code를 교환한 refresh token을 그대로 revoke한다", async () => {
  const { config } = await testConfig();
  const { privateKey } = await generateKeyPair("ES256");
  const idToken = await new SignJWT({}).setProtectedHeader({ alg: "ES256" })
    .setSubject("s").sign(privateKey);
  const { calls, fetcher } = recordingFetch(200, {
    refresh_token: "r-token",
    id_token: idToken,
  });
  await revokeAuthorizationCode(config, "auth-code", fetcher);
  assertEquals(calls.map((c) => c.url), [
    "https://appleid.apple.com/auth/token",
    "https://appleid.apple.com/auth/revoke",
  ]);
  assertEquals(calls[1].form.get("token"), "r-token");
});

// cd deno && deno test
// 실제 WebAuthn 응답(ES256, attestation none)을 만드는 소프트웨어 인증기로 등록 → 복원 전 과정을 검증한다.
import { assert, assertEquals } from "jsr:@std/assert@1.0.13";
import { type CBORType, encodeCBOR } from "npm:@levischuck/tiny-cbor@0.2.13";
import {
  apkOrigin,
  base64url,
  checkChallenge,
  issueChallenge,
  restoreKeyHandler,
  type RestoreKeyConfig,
  type RestoreKeyStore,
  StoreError,
  type StoredKey,
} from "./restore_key.ts";

const SECRET = "test-secret";
const CERT = "F7:3B:29:3F:2F:44:96:4A:4A:79:E6:41:9C:6E:39:05:43:84:F4:EC:7A:23:5D:AF:34:52:80:F9:DD:98:00:38";
const config: RestoreKeyConfig = { rpId: "apps.example.dev", rpName: "Test", apkCertSha256: [CERT] };
const USER = "6f1c1e2a-0000-4000-8000-000000000001";
const enc = new TextEncoder();

function memoryStore(overrides: Partial<RestoreKeyStore> = {}) {
  const keys = new Map<string, StoredKey>();
  const store: RestoreKeyStore = {
    userFromJwt: (jwt) => Promise.resolve(jwt === "good-jwt" ? USER : null),
    insertKey: (row) => {
      keys.set(row.credential_id, { ...row, disabled_after: null });
      return Promise.resolve();
    },
    findKey: (id) => Promise.resolve(keys.get(id) ?? null),
    touchKey: (id, counter) => {
      keys.get(id)!.counter = counter;
      return Promise.resolve();
    },
    disableKey: (id, userId, after) => {
      const k = keys.get(id);
      if (k && k.user_id === userId) k.disabled_after = after.toISOString();
      return Promise.resolve();
    },
    sessionTokenHash: (userId) => Promise.resolve(`hash-for-${userId}`),
    ...overrides,
  };
  return { store, keys };
}

async function post(handler: (r: Request) => Promise<Response>, body: unknown, jwt?: string) {
  const res = await handler(
    new Request("http://local/restore-key", {
      method: "POST",
      headers: jwt ? { Authorization: `Bearer ${jwt}` } : {},
      body: JSON.stringify(body),
    }),
  );
  return { status: res.status, body: await res.json() };
}

// ---- 소프트웨어 인증기 (Play 서비스가 하는 일을 흉내) ----
const sha256 = async (b: BufferSource) => new Uint8Array(await crypto.subtle.digest("SHA-256", b));
const concat = (...parts: Uint8Array[]): Uint8Array<ArrayBuffer> => {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let o = 0;
  for (const p of parts) out.set(p, o), (o += p.length);
  return out;
};
const u32 = (n: number) => new Uint8Array([n >>> 24, (n >>> 16) & 255, (n >>> 8) & 255, n & 255]);

// WebCrypto ECDSA 서명(r||s) → DER (WebAuthn은 DER을 쓴다)
function derSignature(raw: Uint8Array): Uint8Array {
  const int = (b: Uint8Array) => {
    let i = 0;
    while (i < b.length - 1 && b[i] === 0) i++;
    b = b.slice(i);
    if (b[0] & 0x80) b = concat(new Uint8Array([0]), b);
    return concat(new Uint8Array([0x02, b.length]), b);
  };
  const seq = concat(int(raw.slice(0, 32)), int(raw.slice(32)));
  return concat(new Uint8Array([0x30, seq.length]), seq);
}

async function authenticator() {
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign"]);
  const jwk = await crypto.subtle.exportKey("jwk", pair.publicKey);
  const b64 = (s: string) => Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/") + "=".repeat((4 - s.length % 4) % 4)), (c) => c.charCodeAt(0));
  const credId = crypto.getRandomValues(new Uint8Array(16));
  const cose = encodeCBOR(new Map<number, CBORType>([[1, 2], [3, -7], [-1, 1], [-2, b64(jwk.x!)], [-3, b64(jwk.y!)]]));
  const origin = apkOrigin(CERT);
  const clientData = (type: string, challenge: string) =>
    enc.encode(JSON.stringify({ type, challenge, origin }));

  return {
    credId: base64url(credId),
    async register(options: { challenge: string; rp: { id: string }; user: { id: string } }) {
      const authData = concat(
        await sha256(enc.encode(options.rp.id)),
        new Uint8Array([0x41]), // UP + AT
        u32(0),
        new Uint8Array(16), // aaguid
        new Uint8Array([0, credId.length]),
        credId,
        new Uint8Array(cose),
      );
      const attestationObject = encodeCBOR(new Map<string, CBORType>([["fmt", "none"], ["attStmt", new Map<string, CBORType>()], ["authData", authData]]));
      return {
        id: base64url(credId),
        rawId: base64url(credId),
        type: "public-key",
        response: {
          clientDataJSON: base64url(clientData("webauthn.create", options.challenge)),
          attestationObject: base64url(new Uint8Array(attestationObject)),
        },
        clientExtensionResults: {},
      };
    },
    async assert(options: { challenge: string; rpId: string }, userHandle: string, counter = 0) {
      const cd = clientData("webauthn.get", options.challenge);
      const authData = concat(await sha256(enc.encode(options.rpId)), new Uint8Array([0x01]), u32(counter)); // UP만 (uv=false)
      const raw = new Uint8Array(
        await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, pair.privateKey, concat(authData, await sha256(cd))),
      );
      return {
        id: base64url(credId),
        rawId: base64url(credId),
        type: "public-key",
        response: {
          clientDataJSON: base64url(cd),
          authenticatorData: base64url(authData),
          signature: base64url(derSignature(raw)),
          userHandle,
        },
        clientExtensionResults: {},
      };
    },
  };
}

// ---- 테스트 ----

Deno.test("챌린지: 서명·용도·만료를 확인한다", async () => {
  const c = await issueChallenge(SECRET, "restore");
  assert(await checkChallenge(SECRET, "restore", c));
  assert(!(await checkChallenge(SECRET, "register", c)), "다른 용도");
  assert(!(await checkChallenge("other", "restore", c)), "다른 비밀값");
  assert(!(await checkChallenge(SECRET, "restore", c, Date.now() + 6 * 60_000)), "만료");
  const tampered = c.slice(0, 5) + (c[5] === "A" ? "B" : "A") + c.slice(6);
  assert(!(await checkChallenge(SECRET, "restore", tampered)), "변조");
  assert(!(await checkChallenge(SECRET, "restore", "!!!")), "깨진 값");
});

Deno.test("apkOrigin: SHA-256 지문을 Android origin으로", () => {
  assertEquals(apkOrigin(CERT), "android:apk-key-hash:9zspPy9ElkpKeeZBnG45BUOE9Ox6I12vNFKA-d2YADg");
});

Deno.test("등록 → 복원: 세션 토큰을 돌려주고 counter를 갱신한다", async () => {
  const { store, keys } = memoryStore();
  const handler = restoreKeyHandler(config, store, SECRET);
  const device = await authenticator();

  const reg = await post(handler, { action: "register-options" }, "good-jwt");
  assertEquals(reg.status, 200);
  assertEquals(reg.body.options.rp.id, config.rpId);
  const done = await post(handler, { action: "register", response: await device.register(reg.body.options) }, "good-jwt");
  assertEquals(done.status, 200, JSON.stringify(done.body));
  assertEquals(done.body.credentialId, device.credId);
  assertEquals(keys.get(device.credId)?.user_id, USER);

  const opt = await post(handler, { action: "restore-options" });
  assertEquals(opt.body.options.userVerification, "discouraged");
  const restored = await post(handler, {
    action: "restore",
    response: await device.assert(opt.body.options, reg.body.options.user.id, 1),
  });
  assertEquals(restored.status, 200, JSON.stringify(restored.body));
  assertEquals(restored.body.tokenHash, `hash-for-${USER}`);
  assertEquals(keys.get(device.credId)?.counter, 1);
});

Deno.test("복원: 다른 사용자 handle·다른 챌린지·꺼진 키는 거절", async () => {
  const { store, keys } = memoryStore();
  const handler = restoreKeyHandler(config, store, SECRET);
  const device = await authenticator();
  const reg = await post(handler, { action: "register-options" }, "good-jwt");
  await post(handler, { action: "register", response: await device.register(reg.body.options) }, "good-jwt");
  const opt = (await post(handler, { action: "restore-options" })).body.options;

  const wrongUser = await post(handler, { action: "restore", response: await device.assert(opt, base64url(enc.encode("someone-else"))) });
  assertEquals(wrongUser.status, 401);

  const forged = await post(handler, {
    action: "restore",
    response: await device.assert({ ...opt, challenge: base64url(new Uint8Array(41)) }, reg.body.options.user.id),
  });
  assertEquals(forged.status, 400);

  keys.get(device.credId)!.disabled_after = new Date(Date.now() - 1000).toISOString();
  const disabled = await post(handler, { action: "restore", response: await device.assert(opt, reg.body.options.user.id) });
  assertEquals(disabled.status, 404);
});

Deno.test("revoke: 유예 뒤 시각을 넣는다(옮긴 기기 복원용)", async () => {
  const { store, keys } = memoryStore();
  const handler = restoreKeyHandler(config, store, SECRET);
  const device = await authenticator();
  const reg = await post(handler, { action: "register-options" }, "good-jwt");
  await post(handler, { action: "register", response: await device.register(reg.body.options) }, "good-jwt");

  assertEquals((await post(handler, { action: "revoke", credentialId: device.credId })).status, 401);
  assertEquals((await post(handler, { action: "revoke", credentialId: device.credId }, "good-jwt")).status, 200);
  const after = Date.parse(keys.get(device.credId)!.disabled_after!);
  assert(after > Date.now() + 2 * 24 * 60 * 60_000, "3일 유예");

  // 유예 중에는 아직 복원된다
  const opt = (await post(handler, { action: "restore-options" })).body.options;
  const res = await post(handler, { action: "restore", response: await device.assert(opt, reg.body.options.user.id) });
  assertEquals(res.status, 200);
});

Deno.test("로그인 필요한 동작은 JWT 없으면 401, 저장소 오류는 500", async () => {
  const { store } = memoryStore({ findKey: () => Promise.reject(new StoreError("db down")) });
  const handler = restoreKeyHandler(config, store, SECRET);
  assertEquals((await post(handler, { action: "register-options" })).status, 401);
  assertEquals((await post(handler, { action: "register-options" }, "bad-jwt")).status, 401);
  assertEquals((await post(handler, { action: "nope" })).status, 400);
  assertEquals((await post(handler, { action: "restore", response: { id: "x" } })).status, 500);
});

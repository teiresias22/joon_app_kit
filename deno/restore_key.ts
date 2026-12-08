// Android 새 기기 제로탭 로그인 복원(Restore Credentials) 서버 — WebAuthn 등록·검증 후 Supabase 세션 발급.
// 정본 = joon_app_kit/deno/restore_key.ts. 앱 레포의 supabase/functions/_shared/restore_key.ts는 사본이다 — 정본을 고치고 tools/sync_deno.sh로 배포.
// 앱 쪽 = joon_app_kit/packages/joon_restore_credentials, 테이블 = joon_app_kit/deno/restore_keys.sql
// https://developer.android.com/identity/sign-in/restore-credentials-implementation
//
// 함수 하나(`restore-key`, verify_jwt=false)가 body.action으로 나눈다:
//   register-options / register / revoke  — 로그인 사용자(Authorization 헤더의 JWT를 직접 확인)
//   restore-options / restore             — 비로그인(새 기기는 아직 누구인지 모른다)
import {
  generateAuthenticationOptions,
  generateRegistrationOptions,
  verifyAuthenticationResponse,
  verifyRegistrationResponse,
} from "npm:@simplewebauthn/server@14.1.0";
import { createClient } from "npm:@supabase/supabase-js@2";

export type RestoreKeyConfig = {
  /** WebAuthn RP ID. 복원 키는 패키지·서명 인증서에 묶여 assetlinks가 필요 없다 — 아무 도메인이나 고정해 쓴다. */
  rpId: string;
  rpName: string;
  /** 앱 서명 인증서 SHA-256 지문(콜론 구분 hex) — Play 앱 서명 키·업로드 키·디버그 키. 응답의 origin을 이것으로 맞춘다. */
  apkCertSha256: string[];
  /** 로그아웃한 기기의 키를 끄기 전 유예 — 옮긴 직후 옛 기기에서 로그아웃해도 새 기기 복원이 되게(가이드 권장). */
  revokeGraceMs?: number;
};

export type StoredKey = {
  credential_id: string;
  user_id: string;
  public_key: string;
  counter: number;
  disabled_after: string | null;
};

/** DB·인증 접근. 테스트에서 바꿔 끼운다. */
export type RestoreKeyStore = {
  userFromJwt(jwt: string): Promise<string | null>;
  insertKey(row: Omit<StoredKey, "disabled_after">): Promise<void>;
  findKey(credentialId: string): Promise<StoredKey | null>;
  touchKey(credentialId: string, counter: number): Promise<void>;
  disableKey(credentialId: string, userId: string, after: Date): Promise<void>;
  /** 세션 발급용 1회 토큰(매직 링크 token_hash). 메일은 보내지 않는다. 이메일 없는 계정은 null. */
  sessionTokenHash(userId: string): Promise<string | null>;
};

/** DB·인증 서버 오류 — 클라이언트가 다음에 다시 시도한다(500). 검증 실패(400)와 구분. */
export class StoreError extends Error {}

const CHALLENGE_TTL_MS = 5 * 60_000;
const enc = new TextEncoder();

export function base64url(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function fromBase64url(text: string): Uint8Array<ArrayBuffer> {
  const b64 = text.replace(/-/g, "+").replace(/_/g, "/");
  return Uint8Array.from(atob(b64 + "=".repeat((4 - (b64.length % 4)) % 4)), (c) => c.charCodeAt(0));
}

/** "AA:BB:…" → "android:apk-key-hash:<base64url>" (Android 앱이 보내는 clientDataJSON.origin). */
export function apkOrigin(sha256: string): string {
  const hex = sha256.replace(/:/g, "");
  return `android:apk-key-hash:${base64url(Uint8Array.from(hex.match(/../g)!, (h) => parseInt(h, 16)))}`;
}

// 챌린지는 서버에 저장하지 않는다: 난수 16 + 만료(ms, 8) + 용도(1) + HMAC 앞 16바이트.
async function hmacKey(secret: string): Promise<CryptoKey> {
  return await crypto.subtle.importKey(
    "raw",
    enc.encode(`restore-key-challenge:${secret}`),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
}

type Purpose = "register" | "restore";
const PURPOSE: Record<Purpose, number> = { register: 1, restore: 2 };

export async function issueChallenge(secret: string, purpose: Purpose, now = Date.now()): Promise<string> {
  const body = new Uint8Array(25);
  crypto.getRandomValues(body.subarray(0, 16));
  new DataView(body.buffer).setBigUint64(16, BigInt(now + CHALLENGE_TTL_MS));
  body[24] = PURPOSE[purpose];
  const mac = new Uint8Array(await crypto.subtle.sign("HMAC", await hmacKey(secret), body)).subarray(0, 16);
  const out = new Uint8Array(41);
  out.set(body);
  out.set(mac, 25);
  return base64url(out);
}

export async function checkChallenge(
  secret: string,
  purpose: Purpose,
  challenge: string,
  now = Date.now(),
): Promise<boolean> {
  let bytes: Uint8Array<ArrayBuffer>;
  try {
    bytes = fromBase64url(challenge);
  } catch {
    return false;
  }
  if (bytes.length !== 41 || bytes[24] !== PURPOSE[purpose]) return false;
  const body = bytes.slice(0, 25);
  const mac = new Uint8Array(await crypto.subtle.sign("HMAC", await hmacKey(secret), body)).subarray(0, 16);
  let diff = 0;
  for (let i = 0; i < 16; i++) diff |= mac[i] ^ bytes[25 + i];
  if (diff !== 0) return false;
  return Number(new DataView(bytes.buffer, bytes.byteOffset).getBigUint64(16)) > now;
}

export function supabaseStore(url: string, serviceKey: string): RestoreKeyStore {
  const db = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  return {
    async userFromJwt(jwt) {
      const { data, error } = await db.auth.getUser(jwt);
      if (error && (error.status ?? 500) >= 500) throw new StoreError(`getUser: ${error.status}`);
      return data.user?.id ?? null;
    },
    async insertKey(row) {
      const { error } = await db.from("restore_keys").upsert(row);
      if (error) throw new StoreError(`restore_keys insert: ${error.code}`);
    },
    async findKey(credentialId) {
      const { data, error } = await db.from("restore_keys")
        .select("credential_id,user_id,public_key,counter,disabled_after")
        .eq("credential_id", credentialId).maybeSingle();
      if (error) throw new StoreError(`restore_keys select: ${error.code}`);
      return data;
    },
    async touchKey(credentialId, counter) {
      await db.from("restore_keys").update({ counter, last_used_at: new Date().toISOString() })
        .eq("credential_id", credentialId);
    },
    async disableKey(credentialId, userId, after) {
      await db.from("restore_keys").update({ disabled_after: after.toISOString() })
        .eq("credential_id", credentialId).eq("user_id", userId).is("disabled_after", null);
    },
    async sessionTokenHash(userId) {
      const { data: found, error: findError } = await db.auth.admin.getUserById(userId);
      if (findError) throw new StoreError(`getUserById: ${findError.status}`);
      const email = found.user?.email;
      if (!email) return null;
      const { data, error } = await db.auth.admin.generateLink({ type: "magiclink", email });
      if (error) throw new StoreError(`generateLink: ${error.status}`);
      return data.properties.hashed_token;
    },
  };
}

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

/** Deno.serve에 넘길 핸들러. secret = 챌린지 서명용(서비스 롤 키를 쓴다 — 바뀌면 5분짜리 챌린지만 무효). */
export function restoreKeyHandler(
  config: RestoreKeyConfig,
  store: RestoreKeyStore,
  secret: string,
): (req: Request) => Promise<Response> {
  const origins = config.apkCertSha256.map(apkOrigin);
  const grace = config.revokeGraceMs ?? 3 * 24 * 60 * 60_000;

  return async (req) => {
    if (req.method !== "POST") return json({ error: "method" }, 405);
    const body = await req.json().catch(() => null);
    const action = body?.action;

    const user = async () => {
      const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer /, "");
      return jwt ? await store.userFromJwt(jwt) : null;
    };

    try {
      switch (action) {
        case "register-options": {
          const userId = await user();
          if (!userId) return json({ error: "unauthorized" }, 401);
          const options = await generateRegistrationOptions({
            rpName: config.rpName,
            rpID: config.rpId,
            userID: enc.encode(userId),
            userName: userId, // 화면에 보이지 않는다(복원 키는 UI가 없다)
            // 문자열을 주면 UTF-8로 한 번 더 인코딩한다 — 바이트로 넘겨 options.challenge가 그대로 되게
            challenge: fromBase64url(await issueChallenge(secret, "register")),
            attestationType: "none",
            supportedAlgorithmIDs: [-7],
            authenticatorSelection: { residentKey: "required", userVerification: "required" },
          });
          return json({ options });
        }
        case "register": {
          const userId = await user();
          if (!userId) return json({ error: "unauthorized" }, 401);
          const result = await verifyRegistrationResponse({
            response: body.response,
            expectedChallenge: (c) => checkChallenge(secret, "register", c),
            expectedOrigin: origins,
            expectedRPID: config.rpId,
            // 복원 키는 생성 때도 화면 잠금 확인 없이 만들어질 수 있다
            requireUserVerification: false,
          });
          if (!result.verified) return json({ error: "not_verified" }, 400);
          const { credential } = result.registrationInfo;
          await store.insertKey({
            credential_id: credential.id,
            user_id: userId,
            public_key: base64url(credential.publicKey),
            counter: credential.counter,
          });
          return json({ credentialId: credential.id });
        }
        case "revoke": {
          const userId = await user();
          if (!userId) return json({ error: "unauthorized" }, 401);
          if (typeof body.credentialId !== "string") return json({ error: "bad_request" }, 400);
          await store.disableKey(body.credentialId, userId, new Date(Date.now() + grace));
          return json({ ok: true });
        }
        case "restore-options": {
          const options = await generateAuthenticationOptions({
            rpID: config.rpId,
            challenge: fromBase64url(await issueChallenge(secret, "restore")),
            allowCredentials: [],
            userVerification: "discouraged",
          });
          return json({ options });
        }
        case "restore": {
          const id = body?.response?.id;
          if (typeof id !== "string") return json({ error: "bad_request" }, 400);
          const key = await store.findKey(id);
          if (!key || (key.disabled_after && Date.parse(key.disabled_after) < Date.now())) {
            return json({ error: "unknown_key" }, 404);
          }
          const result = await verifyAuthenticationResponse({
            response: body.response,
            expectedChallenge: (c) => checkChallenge(secret, "restore", c),
            expectedOrigin: origins,
            expectedRPID: config.rpId,
            credential: { id: key.credential_id, publicKey: fromBase64url(key.public_key), counter: key.counter },
            // 복원은 화면 없이 조용히 돈다 — Android가 uv를 false로 보낸다
            requireUserVerification: false,
          });
          if (!result.verified) return json({ error: "not_verified" }, 401);
          // userHandle = 등록 때 user.id(사용자 UUID)
          const handle = body.response.response?.userHandle;
          if (handle && new TextDecoder().decode(fromBase64url(handle)) !== key.user_id) {
            return json({ error: "user_mismatch" }, 401);
          }
          await store.touchKey(key.credential_id, result.authenticationInfo.newCounter);
          const tokenHash = await store.sessionTokenHash(key.user_id);
          if (!tokenHash) return json({ error: "no_email" }, 409);
          return json({ tokenHash });
        }
        default:
          return json({ error: "unknown_action" }, 400);
      }
    } catch (e) {
      // 응답 원문·키는 남기지 않는다
      console.error("restore-key", action, e instanceof Error ? e.message : e);
      return e instanceof StoreError ? json({ error: "server" }, 500) : json({ error: "verification_failed" }, 400);
    }
  };
}

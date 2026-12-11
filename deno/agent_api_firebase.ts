// agent-api의 Firebase 사용자 토큰 — 서비스 계정으로 custom token을 서명하고 signInWithCustomToken으로 ID 토큰(1시간)을 받는다.
// Neon Data API는 그 ID 토큰을 JWKS로 검증하므로 RLS(auth.user_id())가 그대로 걸린다. 익명 계정도 된다.
// 정본 = joon_app_kit/deno/agent_api_firebase.ts. 런타임 중립(WebCrypto·fetch만) — Neon Function(Node)에 사본을 둔다.
// https://firebase.google.com/docs/auth/admin/create-custom-tokens#create_custom_tokens_using_a_third-party_jwt_library

export type FirebaseServiceAccount = { client_email: string; private_key: string };

const CUSTOM_TOKEN_AUD = "https://identitytoolkit.googleapis.com/google.identity.identitytoolkit.v1.IdentityToolkit";

const b64url = (bytes: Uint8Array) =>
  btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const b64urlJson = (v: unknown) => b64url(new TextEncoder().encode(JSON.stringify(v)));

async function importKey(pem: string): Promise<CryptoKey> {
  const body = pem.replace(/\\n/g, "\n").replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const der = Uint8Array.from(atob(body), (c) => c.charCodeAt(0));
  return crypto.subtle.importKey("pkcs8", der, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
}

/** custom token(서명된 JWT) — 1시간 안에 교환해야 한다. */
export async function customToken(sa: FirebaseServiceAccount, uid: string, nowMs = Date.now()): Promise<string> {
  const iat = Math.floor(nowMs / 1000);
  const head = b64urlJson({ alg: "RS256", typ: "JWT" });
  const claims = b64urlJson({ iss: sa.client_email, sub: sa.client_email, aud: CUSTOM_TOKEN_AUD, iat, exp: iat + 3600, uid });
  const input = `${head}.${claims}`;
  const sig = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", await importKey(sa.private_key), new TextEncoder().encode(input));
  return `${input}.${b64url(new Uint8Array(sig))}`;
}

type Cached = { token: string; expiresAt: number };

/**
 * uid의 Firebase ID 토큰. 만료 2분 전까지 인스턴스 메모리에 둔다.
 * 계정이 없거나 사용 중지면 null(409) — 그 밖의 실패는 상태 코드만 담아 던진다.
 */
export function firebaseTokenSource(sa: FirebaseServiceAccount, webApiKey: string, fetchImpl: typeof fetch = fetch) {
  const cache = new Map<string, Cached>();
  return async (uid: string): Promise<string | null> => {
    const hit = cache.get(uid);
    if (hit && hit.expiresAt - 120_000 > Date.now()) return hit.token;
    const res = await fetchImpl(
      `https://identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken?key=${encodeURIComponent(webApiKey)}`,
      {
        method: "POST",
        signal: AbortSignal.timeout(8000),
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ token: await customToken(sa, uid), returnSecureToken: true }),
      },
    );
    if (!res.ok) {
      const msg = await res.json().then((j) => String(j?.error?.message ?? ""), () => "");
      if (/USER_DISABLED|USER_NOT_FOUND/.test(msg)) return null;
      throw new Error(`signInWithCustomToken ${res.status}`);
    }
    const { idToken, expiresIn } = await res.json();
    cache.set(uid, { token: idToken, expiresAt: Date.now() + Number(expiresIn) * 1000 });
    return idToken;
  };
}

/** Neon Data API(PostgREST) 호출 — 사용자 ID 토큰으로. 28000(cold start 직후 uid NULL)은 한 번 다시 보낸다. */
export async function dataApi(
  baseUrl: string,
  token: string,
  method: string,
  path: string,
  body?: unknown,
  extraHeaders: Record<string, string> = {},
  fetchImpl: typeof fetch = fetch,
): Promise<{ status: number; data: unknown }> {
  for (let attempt = 0; ; attempt++) {
    const res = await fetchImpl(`${baseUrl}${path}`, {
      method,
      signal: AbortSignal.timeout(30_000),
      headers: {
        Authorization: `Bearer ${token}`,
        "Content-Type": "application/json",
        Accept: "application/json",
        ...extraHeaders,
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await res.text();
    const data = text ? JSON.parse(text) : null;
    if (attempt === 0 && !res.ok && (data as { code?: string } | null)?.code === "28000") {
      await new Promise((r) => setTimeout(r, 800));
      continue;
    }
    return { status: res.status, data };
  }
}

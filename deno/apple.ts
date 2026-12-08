// Sign in with Apple REST API (토큰 교환, 연결 해제).
// 정본 = joon_app_kit/deno/apple.ts. 앱 레포의 supabase/functions/_shared/apple.ts는 사본이다 — 정본을 고치고 tools/sync_deno.sh로 배포.
// https://developer.apple.com/documentation/sign_in_with_apple/revoke_tokens
import { importPKCS8, SignJWT } from "npm:jose@5.9.6";

export type AppleConfig = {
  teamId: string;
  keyId: string;
  /** 네이티브 로그인이라 번들 ID를 쓴다. */
  clientId: string;
  /** .p8 파일 내용 (PKCS#8 PEM). */
  privateKey: string;
};

export function appleConfigFromEnv(): AppleConfig {
  const read = (name: string) => {
    const value = Deno.env.get(name);
    if (!value) throw new Error(`${name} 비밀값이 없습니다`);
    return value;
  };
  return {
    teamId: read("APPLE_TEAM_ID"),
    keyId: read("APPLE_KEY_ID"),
    clientId: read("APPLE_CLIENT_ID"),
    // 대시보드에 한 줄로 붙여 넣으면 개행이 \n 문자열로 남는다
    privateKey: read("APPLE_PRIVATE_KEY").replace(/\\n/g, "\n"),
  };
}

/** Apple이 요구하는 client_secret (ES256 JWT, 최대 6개월). 요청마다 5분짜리로 새로 만든다. */
export async function appleClientSecret(
  config: AppleConfig,
  now = new Date(),
): Promise<string> {
  const key = await importPKCS8(config.privateKey, "ES256");
  const iat = Math.floor(now.getTime() / 1000);
  return await new SignJWT({})
    .setProtectedHeader({ alg: "ES256", kid: config.keyId })
    .setIssuer(config.teamId)
    .setSubject(config.clientId)
    .setAudience("https://appleid.apple.com")
    .setIssuedAt(iat)
    .setExpirationTime(iat + 300)
    .sign(key);
}

export class AppleError extends Error {
  constructor(readonly status: number, readonly code: string) {
    super(`Apple API ${status}: ${code}`);
  }
}

async function post(
  path: string,
  body: Record<string, string>,
  fetcher: typeof fetch,
): Promise<Response> {
  const response = await fetcher(`https://appleid.apple.com${path}`, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams(body),
  });
  if (!response.ok) {
    // 오류 본문에는 토큰이 없다 ({"error": "invalid_grant"} 형태).
    const error = await response.json().catch(() => ({}));
    throw new AppleError(response.status, error.error ?? "unknown");
  }
  return response;
}

/** authorization code → refresh token. id_token의 sub(Apple 사용자 ID)도 돌려준다. */
export async function exchangeAuthorizationCode(
  config: AppleConfig,
  code: string,
  fetcher: typeof fetch = fetch,
): Promise<{ refreshToken: string; appleUserId: string }> {
  const response = await post("/auth/token", {
    client_id: config.clientId,
    client_secret: await appleClientSecret(config),
    code,
    grant_type: "authorization_code",
  }, fetcher);
  const json = await response.json();
  if (!json.refresh_token || !json.id_token) {
    throw new AppleError(502, "missing_token");
  }
  // Apple에서 TLS로 직접 받은 토큰이라 서명 검증 없이 sub만 읽는다.
  const payload = JSON.parse(
    new TextDecoder().decode(
      Uint8Array.from(
        atob(json.id_token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/")),
        (c) => c.charCodeAt(0),
      ),
    ),
  );
  return { refreshToken: json.refresh_token, appleUserId: payload.sub };
}

/** 앱과 Apple ID의 연결을 끊는다. 이미 끊긴 토큰도 Apple은 200을 준다. */
export async function revokeRefreshToken(
  config: AppleConfig,
  refreshToken: string,
  fetcher: typeof fetch = fetch,
): Promise<void> {
  await post("/auth/revoke", {
    client_id: config.clientId,
    client_secret: await appleClientSecret(config),
    token: refreshToken,
    token_type_hint: "refresh_token",
  }, fetcher);
}

/**
 * 탈퇴용: 앱이 방금 받은 authorization code로 refresh token을 받아 바로 revoke한다(App Store 5.1.1(v)).
 * 실패는 AppleError로 던진다 — 탈퇴를 막을지는 부르는 쪽이 정한다.
 */
export async function revokeAuthorizationCode(
  config: AppleConfig,
  code: string,
  fetcher: typeof fetch = fetch,
): Promise<void> {
  const { refreshToken } = await exchangeAuthorizationCode(
    config,
    code,
    fetcher,
  );
  await revokeRefreshToken(config, refreshToken, fetcher);
}

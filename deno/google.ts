// Google 서비스 계정 OAuth 토큰 + FCM HTTP v1 발송.
// 정본 = joon_app_kit/deno/google.ts. 앱 레포의 supabase/functions/_shared/google.ts는 사본이다 — 정본을 고치고 tools/sync_deno.sh로 배포.
// https://firebase.google.com/docs/cloud-messaging/send-message
import { importPKCS8, SignJWT } from "npm:jose@5.9.6";

export type ServiceAccount = {
  project_id: string;
  client_email: string;
  private_key: string;
};

export const FCM_SCOPE = "https://www.googleapis.com/auth/firebase.messaging";

const cached = new Map<string, { token: string; expires: number }>();

/** 서비스 계정 JSON 문자열을 읽는다. 없거나 깨졌으면 null — 오류에 키를 싣지 않는다. */
export function parseServiceAccount(
  raw: string | undefined | null,
): ServiceAccount | null {
  if (!raw) return null;
  try {
    const sa = JSON.parse(raw);
    return sa?.client_email && sa?.private_key && sa?.project_id ? sa : null;
  } catch {
    return null;
  }
}

/**
 * 서비스 계정으로 OAuth 액세스 토큰을 받는다(1시간). 함수 인스턴스가 살아 있는 동안 계정·scope마다 재사용한다.
 * 실패는 상태 코드만 담은 오류로 던진다(응답 본문은 싣지 않는다).
 */
export async function googleAccessToken(
  account: ServiceAccount,
  now = Date.now(),
  scope = FCM_SCOPE,
): Promise<string> {
  const key = `${account.client_email} ${scope}`;
  const hit = cached.get(key);
  if (hit && hit.expires - 60_000 > now) return hit.token;
  const iat = Math.floor(now / 1000);
  const assertion = await new SignJWT({ scope })
    .setProtectedHeader({ alg: "RS256" })
    .setIssuer(account.client_email)
    .setAudience("https://oauth2.googleapis.com/token")
    .setIssuedAt(iat)
    .setExpirationTime(iat + 3600)
    // 대시보드에 한 줄로 붙여 넣으면 개행이 \n 문자열로 남는다
    .sign(
      await importPKCS8(account.private_key.replace(/\\n/g, "\n"), "RS256"),
    );
  const response = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    signal: AbortSignal.timeout(5000),
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  if (!response.ok) throw new Error(`Google OAuth ${response.status}`);
  const { access_token, expires_in } = await response.json();
  cached.set(key, { token: access_token, expires: now + expires_in * 1000 });
  return access_token;
}

export type FcmResult = {
  ok: boolean;
  /** 지워야 할 토큰(앱 삭제·토큰 교체). */
  invalid: boolean;
  status: number;
  /** 실패 응답 본문 앞 500자. 토큰 값은 들어 있지 않다. */
  error?: string;
};

/** FCM v1 messages:send. message = FCM의 `message` 객체(token·notification·data·android·apns) — 앱마다 다르게 짠다. */
export async function fcmSend(
  projectId: string,
  bearer: string,
  message: Record<string, unknown>,
): Promise<FcmResult> {
  const response = await fetch(
    `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${bearer}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ message }),
    },
  );
  if (response.ok) return { ok: true, invalid: false, status: response.status };
  const text = await response.text();
  const invalid = response.status === 404 || text.includes("UNREGISTERED") ||
    text.includes("registration token is not a valid");
  return {
    ok: false,
    invalid,
    status: response.status,
    error: text.slice(0, 500),
  };
}

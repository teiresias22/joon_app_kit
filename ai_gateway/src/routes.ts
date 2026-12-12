// AI 게이트웨이 라우팅 — ai.joon.is-a.dev/<앱>/<경로> → 앱별 agent-api 함수.
// 설계: "AI 커넥터 설계 — MCP + OAuth (v2)" 전체 구조. 상태 없음 — 키·토큰 확인과 데이터는 전부 앱 함수가 한다.
//
// 2단계(OAuth)에서 게이트웨이가 맡는 것(앱 함수는 JSON만 답한다):
//   - 발견 문서: /.well-known/oauth-protected-resource/<앱>/mcp, /.well-known/oauth-authorization-server/<앱> 등.
//     주소는 요청이 들어온 호스트로 만든다(joon-ai.pages.dev든 ai.joon.is-a.dev든 그대로 맞는다).
//   - /<앱>/mcp의 401에 WWW-Authenticate resource_metadata를 붙여 AI가 OAuth를 시작하게 한다.
//   - GET /<앱>/oauth/authorize → 앱 함수 POST /oauth/authorize(JSON) → 승인 페이지(HTML)를 그린다.
//     Supabase 기본 도메인은 함수의 HTML을 text/plain으로 바꿔서 페이지는 여기서 만든다.
import { authorizePage, errorPage, pickLang } from "./authorize_page.ts";

/** oauth: 앱 함수에 OAuth(agent_oauth.ts)와 마이그레이션이 배포됐는가 — 아니면 발견 문서·승인 페이지·401 안내를 내지 않는다. */
export const APPS: Record<string, { backend: string; title: string; oauth?: boolean }> = {
  colorofdays: { backend: "https://uvonbpeniprufdpmbhse.supabase.co/functions/v1/agent-api", title: "Color of Days", oauth: true },
  "time-with-me": { backend: "https://piwlnsqjnwpecinqelkz.supabase.co/functions/v1/agent-api", title: "Time with Me", oauth: true },
  almost: { backend: "https://br-green-star-b324gsmm-agentapi.compute.c-4.ap-southeast-1.aws.neon.tech", title: "Almost", oauth: true },
  discard: { backend: "https://br-small-waterfall-b3eh932y-agentapi.compute.c-4.ap-southeast-1.aws.neon.tech", title: "Discard", oauth: true },
};
/** 호환용(테스트·문서) — 앱 → 함수 주소. */
export const BACKENDS: Record<string, string> = Object.fromEntries(Object.entries(APPS).map(([k, v]) => [k, v.backend]));

/** 앱 함수로 그대로 넘기는 경로: MCP, v1 REST, OAuth(JSON·폼). authorize는 handle이 따로 처리한다. */
const ALLOWED = /^\/(mcp|v1(\/[^]*)?|oauth\/(register|token|revoke|poll))$/;

/** 앱 함수로 넘기는 요청 헤더(나머지 — 쿠키·CF 헤더 등 — 는 버린다). */
const FORWARD_REQ = ["authorization", "content-type", "accept", "mcp-protocol-version", "idempotency-key", "user-agent"];
/** 돌려주는 응답 헤더. */
const FORWARD_RES = ["content-type", "www-authenticate", "retry-after", "allow", "idempotent-replay", "pragma"];

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers": "Authorization, Content-Type, Mcp-Protocol-Version",
  "Access-Control-Expose-Headers": "WWW-Authenticate",
  "Access-Control-Max-Age": "86400",
};

export function target(url: URL): string | null {
  const m = url.pathname.match(/^\/([a-z-]+)(\/.*)$/);
  if (!m) return null;
  const app = APPS[m[1]];
  const rest = m[2].replace(/\/$/, "");
  if (!app || !ALLOWED.test(rest)) return null;
  return `${app.backend}${rest}${url.search}`;
}

const metaJson = (body: unknown) =>
  Response.json(body, { headers: { ...CORS, "Cache-Control": "public, max-age=3600" } });

/** RFC 9728 보호 자원 메타데이터. */
export function resourceMetadata(origin: string, app: string) {
  return {
    resource: `${origin}/${app}/mcp`,
    authorization_servers: [`${origin}/${app}`],
    scopes_supported: ["read", "write"],
    bearer_methods_supported: ["header"],
    resource_name: APPS[app].title,
  };
}

/** RFC 8414 인가 서버 메타데이터. 발급자 = <origin>/<앱>(앱마다 따로 — 토큰·DB가 앱마다 다르다). */
export function authServerMetadata(origin: string, app: string) {
  const issuer = `${origin}/${app}`;
  return {
    issuer,
    authorization_endpoint: `${issuer}/oauth/authorize`,
    token_endpoint: `${issuer}/oauth/token`,
    registration_endpoint: `${issuer}/oauth/register`,
    revocation_endpoint: `${issuer}/oauth/revoke`,
    response_types_supported: ["code"],
    grant_types_supported: ["authorization_code", "refresh_token"],
    code_challenge_methods_supported: ["S256"],
    token_endpoint_auth_methods_supported: ["none"],
    revocation_endpoint_auth_methods_supported: ["none"],
    scopes_supported: ["read", "write"],
    client_id_metadata_document_supported: true,
  };
}

/** /.well-known/* — 여러 클라이언트가 시도하는 위치를 다 받는다. 앱을 모르면 null. */
function wellKnown(path: string, origin: string): Response | null {
  let m = path.match(/^\/\.well-known\/oauth-protected-resource\/([a-z-]+)(?:\/mcp)?\/?$/);
  if (m && APPS[m[1]]?.oauth) return metaJson(resourceMetadata(origin, m[1]));
  m = path.match(/^\/\.well-known\/(?:oauth-authorization-server|openid-configuration)\/([a-z-]+)\/?$/) ??
    path.match(/^\/([a-z-]+)\/\.well-known\/(?:oauth-authorization-server|openid-configuration)\/?$/);
  if (m && APPS[m[1]]?.oauth) return metaJson(authServerMetadata(origin, m[1]));
  return null;
}

function forwardHeaders(req: Request): Headers {
  const headers = new Headers();
  for (const h of FORWARD_REQ) {
    const v = req.headers.get(h);
    if (v) headers.set(h, v);
  }
  // 앱 함수의 IP별 한도(OAuth 등록·승인 요청)용 — Cloudflare가 넣는 실제 클라이언트 IP
  const ip = req.headers.get("cf-connecting-ip");
  if (ip) headers.set("x-client-ip", ip);
  return headers;
}

const html = (body: string, status: number, nonce?: string) =>
  new Response(body, {
    status,
    headers: {
      "Content-Type": "text/html; charset=utf-8",
      "Cache-Control": "no-store",
      "Content-Security-Policy":
        `default-src 'none'; style-src 'unsafe-inline'; img-src 'self'; connect-src 'self'; ${nonce ? `script-src 'nonce-${nonce}'; ` : ""}` +
        "frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
      "X-Frame-Options": "DENY",
      "Referrer-Policy": "no-referrer",
    },
  });

/** GET /<앱>/oauth/authorize — 앱 함수에 승인 요청을 만들고 페이지를 그린다. */
async function authorize(req: Request, url: URL, app: string, fetcher: typeof fetch): Promise<Response> {
  const lang = pickLang(req.headers.get("accept-language"));
  const { backend, title } = APPS[app];
  const headers = forwardHeaders(req);
  headers.set("content-type", "application/json");
  let res: Response;
  try {
    res = await fetcher(`${backend}/oauth/authorize`, {
      method: "POST",
      headers,
      body: JSON.stringify(Object.fromEntries(url.searchParams)),
      redirect: "manual",
    });
  } catch {
    return html(errorPage(lang, title, "upstream unavailable"), 502);
  }
  let body: Record<string, unknown> = {};
  try {
    body = await res.json();
  } catch { /* 아래 오류 페이지 */ }
  if (res.ok && typeof body.request_id === "string") {
    const nonce = crypto.randomUUID().replace(/-/g, "");
    return html(authorizePage(lang, title, body as never, `/${app}/oauth/poll`, nonce), 200, nonce);
  }
  // redirect_uri가 확인된 뒤의 오류는 AI에게 돌려보낸다(앱 함수가 redirect를 만들어 준다)
  if (typeof body.redirect === "string" && /^https?:\/\//.test(body.redirect)) {
    return new Response(null, { status: 302, headers: { Location: body.redirect, "Cache-Control": "no-store" } });
  }
  return html(errorPage(lang, title, String(body.error_description ?? body.error ?? `error ${res.status}`)), res.status >= 500 ? 502 : 400);
}

export async function handle(req: Request, fetcher: typeof fetch = fetch): Promise<Response> {
  const url = new URL(req.url);
  const origin = url.origin;
  const oauthish = url.pathname.startsWith("/.well-known/") || /^\/[a-z-]+\/(oauth\/|\.well-known\/|mcp\/?$)/.test(url.pathname);
  if (req.method === "OPTIONS" && oauthish) return new Response(null, { status: 204, headers: CORS });

  if (req.method === "GET") {
    const meta = wellKnown(url.pathname, origin);
    if (meta) return meta;
    const a = url.pathname.match(/^\/([a-z-]+)\/oauth\/authorize\/?$/);
    if (a && APPS[a[1]]?.oauth) return authorize(req, url, a[1], fetcher);
  }

  // "/"는 public/index.html(안내 페이지, _routes.json이 함수에서 뺀다)
  const to = target(url);
  if (!to) return Response.json({ error: "not_found" }, { status: 404 });
  const app = url.pathname.split("/")[1];

  const hasBody = req.method !== "GET" && req.method !== "HEAD";
  let res: Response;
  try {
    res = await fetcher(to, {
      method: req.method,
      headers: forwardHeaders(req),
      body: hasBody ? await req.arrayBuffer() : undefined,
      redirect: "manual",
    });
  } catch {
    return Response.json({ error: "upstream_unavailable" }, { status: 502 });
  }
  const out = new Headers({ "Cache-Control": "no-store" });
  for (const h of FORWARD_RES) {
    const v = res.headers.get(h);
    if (v) out.set(h, v);
  }
  if (oauthish) for (const [k, v] of Object.entries(CORS)) out.set(k, v);
  // MCP 401 → OAuth 시작점을 알려 준다(앱 함수는 자기 공개 주소를 모른다)
  if (res.status === 401 && APPS[app].oauth && /\/mcp\/?$/.test(url.pathname)) {
    const err = (res.headers.get("www-authenticate") ?? "").match(/error="[^"]*"/)?.[0];
    out.set(
      "WWW-Authenticate",
      `Bearer resource_metadata="${origin}/.well-known/oauth-protected-resource/${app}/mcp", scope="read write"${err ? `, ${err}` : ""}`,
    );
  }
  return new Response(res.body, { status: res.status, headers: out });
}

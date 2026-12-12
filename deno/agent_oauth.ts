// agent-api의 OAuth 2.1 인가 서버(설계 "AI 커넥터 설계 — MCP + OAuth (v2)" OAuth 절, 2단계).
// 정본 = joon_app_kit/deno/agent_oauth.ts. 앱 레포 사본은 tools/sync_deno.sh로 배포한다. 런타임 중립(Web API만).
// 테이블·함수 = deno/agent_oauth.sql. 저장은 전부 그 SQL 함수(rpc)로 한다 — Supabase는 admin.rpc, Neon은 sql.query.
//
// 이 함수는 JSON·폼만 답한다. 사람이 보는 승인 페이지와 발견 문서(/.well-known/*)는 게이트웨이(ai_gateway)가
// 만든다 — Supabase 기본 도메인은 HTML을 text/plain으로 바꾸고, 발견 문서는 도메인 루트에 있어야 해서다.
//
//   POST <base>/oauth/register   DCR(RFC 7591) — 공개 클라이언트, 비밀 없음
//   POST <base>/oauth/authorize  게이트웨이가 authorize 쿼리를 JSON으로 넘긴다 → 승인 요청 + 사용자 코드
//   POST <base>/oauth/poll       승인 페이지 폴링(요청 id + 페이지 비밀) → 승인되면 redirect(code, state)
//   POST <base>/oauth/token      authorization_code(PKCE S256) · refresh_token(회전형)
//   POST <base>/oauth/revoke     RFC 7009
// 그 밖의 경로는 next(MCP·v1)로 넘긴다.

import { type AgentKey, type AgentStore, sha256Hex } from "./agent_api.ts";

/** SQL 함수 호출 — 이름 있는 인자, 결과 행 배열. 실패하면 던진다. */
export type OAuthRpc = (fn: string, args: Record<string, unknown>) => Promise<Record<string, unknown>[]>;

export type OAuthConfig = {
  rpc: OAuthRpc;
  /** 토큰 접두어 — "cod"면 cod_at_…(접근), cod_rt_…(갱신). */
  prefix: string;
  /** agentApiHandler와 같은 값. Supabase는 "/agent-api". */
  basePath?: string;
  /** CIMD 문서를 받는 fetch(테스트에서 바꿔 끼운다). */
  fetcher?: typeof fetch;
  now?: () => number;
  accessTtlSec?: number;
  refreshTtlSec?: number;
};

type Client = { id: string; name: string; redirect_uris: string[]; kind: "dcr" | "cimd"; fetched_at?: string };

export const SCOPES = ["read", "write"] as const;
const CODE_ALPHABET = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"; // 혼동 없는 32자
const DAY = 86_400_000;

const enc = new TextEncoder();
const hex = (bytes: Uint8Array) => [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
export const randomHex = (n: number) => hex(crypto.getRandomValues(new Uint8Array(n)));

/** 8자리 사용자 코드(저장은 대시 없이). 32자라 바이트 & 31이 고르다. */
export function userCode(): string {
  return [...crypto.getRandomValues(new Uint8Array(8))].map((b) => CODE_ALPHABET[b & 31]).join("");
}
export const showCode = (c: string) => `${c.slice(0, 4)}-${c.slice(4)}`;

/** PKCE S256 — base64url(sha256(verifier)). */
export async function s256(verifier: string): Promise<string> {
  const d = new Uint8Array(await crypto.subtle.digest("SHA-256", enc.encode(verifier)));
  return btoa(String.fromCharCode(...d)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

const json = (body: unknown, status = 200, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store", ...headers },
  });
const oauthError = (error: string, description?: string, status = 400) =>
  json({ error, ...(description ? { error_description: description } : {}) }, status);

const LOOPBACK = new Set(["localhost", "127.0.0.1", "[::1]"]);

/** 등록할 수 있는 redirect_uri: https(조각 없음) 또는 루프백 http(Claude Code 같은 CLI). */
export function validRedirect(u: string): boolean {
  if (typeof u !== "string" || u.length > 500) return false;
  let url: URL;
  try {
    url = new URL(u);
  } catch {
    return false;
  }
  if (url.hash || url.username || url.password) return false;
  if (url.protocol === "https:") return true;
  return url.protocol === "http:" && LOOPBACK.has(url.hostname);
}

/** 등록값과 같은가. 루프백은 포트만 달라도 같다고 본다(RFC 8252 7.3). */
export function redirectMatches(registered: string[], asked: string): boolean {
  if (registered.includes(asked)) return true;
  let a: URL;
  try {
    a = new URL(asked);
  } catch {
    return false;
  }
  if (a.protocol !== "http:" || !LOOPBACK.has(a.hostname)) return false;
  return registered.some((r) => {
    try {
      const u = new URL(r);
      return u.protocol === "http:" && u.hostname === a.hostname && u.pathname === a.pathname && u.search === a.search;
    } catch {
      return false;
    }
  });
}

/** CIMD 주소로 받아도 되는 곳인가 — https, 경로 있음, 사설·루프백 IP 리터럴 아님. */
export function fetchableClientId(id: string): boolean {
  let u: URL;
  try {
    u = new URL(id);
  } catch {
    return false;
  }
  if (u.protocol !== "https:" || u.pathname === "/" || u.hash || u.username || u.port) return false;
  const h = u.hostname;
  if (h === "localhost" || h.endsWith(".localhost") || h.startsWith("[")) return false;
  const m = h.match(/^(\d+)\.(\d+)\.(\d+)\.(\d+)$/);
  if (m) {
    const [a, b] = [Number(m[1]), Number(m[2])];
    if (a === 10 || a === 127 || a === 0 || (a === 169 && b === 254) || (a === 172 && b >= 16 && b <= 31) ||
      (a === 192 && b === 168) || (a === 100 && b >= 64 && b <= 127)) return false;
  }
  return true;
}

/** IP별 시간당 요청 수(메모리, 인스턴스마다 따로 — 근사치). */
class Window {
  private hits = new Map<string, number[]>();
  constructor(private max: number, private ms: number) {}
  take(key: string, now: number): boolean {
    const h = (this.hits.get(key) ?? []).filter((t) => t > now - this.ms);
    if (h.length >= this.max) {
      this.hits.set(key, h);
      return false;
    }
    h.push(now);
    this.hits.set(key, h);
    if (this.hits.size > 10_000) this.hits.clear();
    return true;
  }
}

const clientIp = (req: Request) =>
  req.headers.get("x-client-ip") ?? req.headers.get("x-forwarded-for")?.split(",")[0].trim() ?? "-";

async function readParams(req: Request): Promise<Record<string, string>> {
  const type = req.headers.get("content-type") ?? "";
  const text = await req.text();
  if (type.includes("application/json")) {
    try {
      const o = JSON.parse(text);
      if (o && typeof o === "object" && !Array.isArray(o)) {
        return Object.fromEntries(Object.entries(o).filter(([, v]) => typeof v === "string")) as Record<string, string>;
      }
    } catch { /* 아래에서 빈 값 */ }
    return {};
  }
  return Object.fromEntries(new URLSearchParams(text));
}

/** v1 키를 먼저 보고, 없으면 OAuth 접근 토큰으로 찾는다. agentApiHandler·mcpHandler의 findKey에 넣는다. */
export function withOAuthKeys(findKey: AgentStore["findKey"], rpc: OAuthRpc): AgentStore["findKey"] {
  return async (hash) => {
    const key = await findKey(hash);
    if (key) return key;
    const rows = await rpc("agent_oauth_find_access", { p_hash: hash });
    const r = rows[0];
    return r
      ? ({ id: String(r.id), user_id: String(r.user_id), scopes: r.scopes as string[], revoked_at: r.revoked_at ? String(r.revoked_at) : null } satisfies AgentKey)
      : null;
  };
}

export function oauthHandler(cfg: OAuthConfig, next: (req: Request) => Promise<Response>): (req: Request) => Promise<Response> {
  const base = (cfg.basePath ?? "").replace(/\/$/, "");
  const now = cfg.now ?? Date.now;
  const fetcher = cfg.fetcher ?? fetch;
  const accessTtl = cfg.accessTtlSec ?? 3600;
  const refreshTtl = cfg.refreshTtlSec ?? 90 * 86_400;
  const { rpc, prefix } = cfg;
  const registerLimit = new Window(20, 3600_000);
  const authorizeLimit = new Window(30, 600_000);
  const pollLimit = new Window(120, 60_000);

  async function fetchCimd(id: string): Promise<Client | null> {
    if (!fetchableClientId(id)) return null;
    try {
      const res = await fetcher(id, { redirect: "error", signal: AbortSignal.timeout(5000), headers: { Accept: "application/json" } });
      if (!res.ok || Number(res.headers.get("content-length") ?? 0) > 65_536) return null;
      const text = await res.text();
      if (text.length > 65_536) return null;
      const doc = JSON.parse(text);
      if (doc?.client_id !== id || !Array.isArray(doc.redirect_uris)) return null;
      const uris = doc.redirect_uris.filter(validRedirect).slice(0, 10);
      if (!uris.length) return null;
      const name = typeof doc.client_name === "string" && doc.client_name.trim() ? doc.client_name.trim().slice(0, 80) : new URL(id).hostname;
      return { id, name, redirect_uris: uris, kind: "cimd" };
    } catch {
      return null;
    }
  }

  /** DCR이면 DB에서, CIMD(https client_id)면 하루 캐시 후 다시 받는다. 받기에 실패하면 캐시를 쓴다. */
  async function resolveClient(id: string): Promise<Client | null> {
    if (!id || id.length > 500) return null;
    const c = (await rpc("agent_oauth_client_get", { p_id: id }))[0] as Client | undefined;
    if (c && (c.kind === "dcr" || now() - Date.parse(String(c.fetched_at)) < DAY)) return c;
    if (!id.startsWith("https://")) return c ?? null;
    const doc = await fetchCimd(id);
    if (!doc) return c ?? null;
    await rpc("agent_oauth_client_put", { p_id: doc.id, p_name: doc.name, p_redirect_uris: doc.redirect_uris, p_kind: "cimd" });
    return doc;
  }

  async function register(req: Request): Promise<Response> {
    if (!registerLimit.take(clientIp(req), now())) return oauthError("too_many_requests", "try again later", 429);
    let body: Record<string, unknown>;
    try {
      body = await req.json();
    } catch {
      return oauthError("invalid_client_metadata", "body must be JSON");
    }
    const uris = body?.redirect_uris;
    if (!Array.isArray(uris) || !uris.length || uris.length > 10 || !uris.every(validRedirect)) {
      return oauthError("invalid_redirect_uri", "redirect_uris must be https or loopback http URLs");
    }
    const name = typeof body.client_name === "string" && body.client_name.trim() ? body.client_name.trim().slice(0, 80) : "AI";
    const id = `dcr_${randomHex(16)}`;
    await rpc("agent_oauth_client_put", { p_id: id, p_name: name, p_redirect_uris: uris, p_kind: "dcr" });
    // 비밀은 주지 않는다(공개 클라이언트) — 요청한 인증 방식과 상관없이 none으로 답한다(RFC 7591 3.2.1)
    return json({
      client_id: id,
      client_id_issued_at: Math.floor(now() / 1000),
      client_name: name,
      redirect_uris: uris,
      grant_types: ["authorization_code", "refresh_token"],
      response_types: ["code"],
      token_endpoint_auth_method: "none",
    }, 201);
  }

  async function authorize(req: Request): Promise<Response> {
    if (!authorizeLimit.take(clientIp(req), now())) return oauthError("too_many_requests", "try again later", 429);
    const p = await readParams(req);
    const client = await resolveClient(p.client_id ?? "");
    if (!client) return oauthError("invalid_client", "unknown client_id");
    const redirect = p.redirect_uri || (client.redirect_uris.length === 1 ? client.redirect_uris[0] : "");
    if (!redirect || !redirectMatches(client.redirect_uris, redirect)) {
      return oauthError("invalid_request", "redirect_uri does not match the registered ones");
    }
    // 여기부터 오류는 클라이언트로 돌려보낸다
    const back = (error: string, description: string) => {
      const u = new URL(redirect);
      u.searchParams.set("error", error);
      u.searchParams.set("error_description", description);
      if (p.state) u.searchParams.set("state", p.state);
      return json({ error, error_description: description, redirect: u.toString() }, 400);
    };
    if (p.response_type !== "code") return back("unsupported_response_type", "response_type must be code");
    if (!p.code_challenge || p.code_challenge_method !== "S256" || !/^[A-Za-z0-9_-]{43}$/.test(p.code_challenge)) {
      return back("invalid_request", "PKCE with code_challenge_method=S256 is required");
    }
    if ((p.state ?? "").length > 1000) return back("invalid_request", "state is too long");
    const asked = (p.scope ?? "").split(" ").filter(Boolean);
    if (asked.some((s) => !(SCOPES as readonly string[]).includes(s))) return back("invalid_scope", "scopes are read and write");
    const scopes = asked.length ? SCOPES.filter((s) => asked.includes(s)) : [...SCOPES];

    const secret = randomHex(32);
    for (let i = 0; i < 3; i++) {
      const code = userCode();
      const rows = await rpc("agent_oauth_request_create", {
        p_user_code: code,
        p_poll_hash: await sha256Hex(secret),
        p_client_id: client.id,
        p_redirect_uri: redirect,
        p_code_challenge: p.code_challenge,
        p_scopes: scopes,
        p_state: p.state ?? null,
      });
      if (rows[0]?.id) {
        return json({
          request_id: String(rows[0].id),
          user_code: showCode(code),
          poll_secret: secret,
          client_name: client.name,
          redirect_host: new URL(redirect).host,
          scopes,
          expires_in: 600,
        });
      }
    }
    throw new Error("user code collision");
  }

  async function poll(req: Request): Promise<Response> {
    if (!pollLimit.take(clientIp(req), now())) return oauthError("too_many_requests", "slow down", 429);
    const p = await readParams(req);
    if (!/^[0-9a-f-]{36}$/i.test(p.request_id ?? "") || !/^[0-9a-f]{64}$/.test(p.poll_secret ?? "")) {
      return json({ status: "not_found" }, 404);
    }
    const code = `${prefix}_ac_${randomHex(32)}`;
    const r = (await rpc("agent_oauth_poll", {
      p_id: p.request_id,
      p_poll_hash: await sha256Hex(p.poll_secret),
      p_code_hash: await sha256Hex(code),
    }))[0] ?? { status: "not_found" };
    const status = String(r.status);
    const to = (params: Record<string, string>) => {
      const u = new URL(String(r.redirect_uri));
      for (const [k, v] of Object.entries(params)) u.searchParams.set(k, v);
      if (r.state) u.searchParams.set("state", String(r.state));
      return u.toString();
    };
    if (status === "issued") return json({ status: "approved", redirect: to({ code }) });
    if (status === "denied") return json({ status, redirect: to({ error: "access_denied", error_description: "the user denied the connection" }) });
    return json({ status }, status === "not_found" ? 404 : 200);
  }

  async function issue(keyHashSeed: string, fn: string, args: Record<string, unknown>): Promise<Response> {
    const access = `${prefix}_at_${randomHex(32)}`;
    const refresh = `${prefix}_rt_${randomHex(32)}`;
    const r = (await rpc(fn, {
      ...args,
      ...(fn === "agent_oauth_exchange" ? { p_key_hash: await sha256Hex(keyHashSeed) } : {}),
      p_access_hash: await sha256Hex(access),
      [fn === "agent_oauth_exchange" ? "p_refresh_hash" : "p_new_refresh_hash"]: await sha256Hex(refresh),
      p_access_ttl: accessTtl,
      p_refresh_ttl: refreshTtl,
    }))[0];
    if (!r || r.error) return oauthError(String(r?.error ?? "invalid_grant"));
    return json(
      { access_token: access, token_type: "Bearer", expires_in: accessTtl, refresh_token: refresh, scope: (r.scopes as string[]).join(" ") },
      200,
      { Pragma: "no-cache" },
    );
  }

  async function token(req: Request): Promise<Response> {
    const p = await readParams(req);
    if (p.grant_type === "authorization_code") {
      if (!p.code || !p.client_id || !p.redirect_uri || !/^[A-Za-z0-9._~-]{43,128}$/.test(p.code_verifier ?? "")) {
        return oauthError("invalid_request", "code, client_id, redirect_uri and code_verifier are required");
      }
      return issue(`${prefix}_ok_${randomHex(32)}`, "agent_oauth_exchange", {
        p_code_hash: await sha256Hex(p.code),
        p_client_id: p.client_id,
        p_redirect_uri: p.redirect_uri,
        p_verifier: p.code_verifier,
      });
    }
    if (p.grant_type === "refresh_token") {
      if (!p.refresh_token || !p.client_id) return oauthError("invalid_request", "refresh_token and client_id are required");
      return issue("", "agent_oauth_refresh", { p_refresh_hash: await sha256Hex(p.refresh_token), p_client_id: p.client_id });
    }
    return oauthError("unsupported_grant_type");
  }

  async function revoke(req: Request): Promise<Response> {
    const p = await readParams(req);
    if (p.token) await rpc("agent_oauth_revoke", { p_hash: await sha256Hex(p.token) });
    return json({});
  }

  const routes: Record<string, (req: Request) => Promise<Response>> = {
    "/oauth/register": register,
    "/oauth/authorize": authorize,
    "/oauth/poll": poll,
    "/oauth/token": token,
    "/oauth/revoke": revoke,
  };

  return async (req) => {
    const url = new URL(req.url);
    let path = url.pathname;
    const at = base ? path.indexOf(base) : -1;
    if (at >= 0) path = path.slice(at + base.length) || "/";
    const route = routes[path.replace(/\/$/, "")];
    if (!route) return next(req);
    if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405, { Allow: "POST" });
    try {
      return await route(req);
    } catch (e) {
      console.error("oauth", path, e);
      return oauthError("server_error", undefined, 500);
    }
  };
}

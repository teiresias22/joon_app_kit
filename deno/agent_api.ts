// AI 에이전트용 범용 API(agent-api) 핵심 — 사용자별 API 키 확인·스코프·속도 제한·멱등·감사 로그·라우팅.
// 정본 = joon_app_kit/deno/agent_api.ts. 앱 레포의 사본(supabase/functions/_shared/, functions/agent-api/)은
// 정본을 고치고 tools/sync_deno.sh로 배포한다.
// 설계: "Agent API 설계 — 4개 앱 (v1)" 문서. 런타임 중립(Web API만) — Supabase Edge(Deno)와 Neon Function(Node)이 같이 쓴다.
//
// 흐름: Bearer <api key> → sha256 → store.findKey → 해지·스코프·속도 확인 → store.userToken(uid)
//       → 라우트 핸들러(사용자 토큰으로 DB 호출, RLS 그대로) → 감사 로그.

export type Scope = "read" | "write";

export type AgentKey = {
  id: string;
  user_id: string;
  scopes: string[];
  revoked_at: string | null;
};

export type AuditEntry = {
  key_id: string;
  user_id: string;
  method: string;
  /** 라우트 패턴(/v1/days/:date) — 실제 경로의 날짜·id는 target_id로만 남긴다. */
  path: string;
  status: number;
  target_id: string | null;
};

export type StoredResponse = { status: number; body: unknown };

/** DB·인증 접근. 키 조회·감사·멱등은 권한 있는 역할, 사용자 데이터는 userToken으로만. 테스트에서 바꿔 끼운다. */
export type AgentStore = {
  findKey(keyHash: string): Promise<AgentKey | null>;
  touchKey(keyId: string): Promise<void>;
  audit(entry: AuditEntry): Promise<void>;
  getIdempotent(keyId: string, idemKey: string): Promise<StoredResponse | null>;
  putIdempotent(keyId: string, idemKey: string, res: StoredResponse): Promise<void>;
  /**
   * 멱등 키를 실행 전에 원자적으로 잡는다(인스턴스 사이 중복 실행 막기). 저장소에 없으면 같은 인스턴스 안에서만 막는다.
   * "claimed" = 이 요청이 실행한다. StoredResponse = 이미 끝난 응답을 다시 준다. "busy" = 다른 요청이 실행 중.
   * 대기 표시는 status 0 행이다. 오래 멈춘 대기(PENDING_STALE_MS)와 24시간 지난 응답은 넘겨받는다.
   */
  claimIdempotent?(keyId: string, idemKey: string): Promise<StoredResponse | "claimed" | "busy">;
  /** 실행이 실패해 응답을 저장하지 않을 때 대기 표시(status 0)를 지운다 — 다시 시도할 수 있게. */
  releaseIdempotent?(keyId: string, idemKey: string): Promise<void>;
  /** 그 사용자의 짧은 수명 토큰(Supabase access token / Firebase ID token). 발급할 수 없는 계정이면 null. */
  userToken(userId: string): Promise<string | null>;
};

export type Ctx = {
  userId: string;
  /** 사용자 토큰 — DB 호출에 그대로 쓴다(RLS 적용). */
  token: string;
  params: Record<string, string>;
  query: URLSearchParams;
  body: Record<string, unknown>;
  keyId: string;
};

export type Result = { status?: number; body: unknown; targetId?: string | null };

export type Route = {
  method: "GET" | "POST" | "PATCH" | "DELETE";
  /** "/v1/days/:date" 처럼. basePath 뒤의 경로와 맞춘다. */
  pattern: string;
  scope: Scope;
  handler(ctx: Ctx): Promise<Result>;
};

export type AgentApiConfig = {
  routes: Route[];
  store: AgentStore;
  /** 함수 이름 등 경로 앞부분. Supabase는 "/agent-api". */
  basePath?: string;
  limits?: { perMinute: number; writesPerMinute: number };
  /** 같은 멱등 키가 다른 인스턴스에서 실행 중일 때 기다리는 횟수·간격. 기본 20번 × 250ms, 넘으면 409. */
  idempotencyWait?: { tries: number; ms: number };
  now?: () => number;
};

/** 이보다 오래된 대기 표시는 멈춘 실행(인스턴스 종료 등)으로 보고 넘겨받는다. 저장소 구현이 쓴다. */
export const PENDING_STALE_MS = 60_000;

/** 핸들러가 던지면 그 상태·코드로 응답한다(검증 400, 권한 403, 없음 404 등). */
export class ApiError extends Error {
  constructor(public status: number, public code: string, message?: string) {
    super(message ?? code);
  }
}

/** DB·인증 서버 오류 — 500으로 응답하고 에이전트가 다시 시도한다. */
export class StoreError extends Error {}

const enc = new TextEncoder();

export async function sha256Hex(text: string): Promise<string> {
  const buf = await crypto.subtle.digest("SHA-256", enc.encode(text));
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

const json = (body: unknown, status = 200, headers: Record<string, string> = {}) =>
  new Response(status === 204 ? null : JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", ...headers },
  });

const err = (status: number, code: string, message?: string, headers?: Record<string, string>) =>
  json({ error: code, ...(message && message !== code ? { message } : {}) }, status, headers);

function match(pattern: string, path: string): Record<string, string> | null {
  const p = pattern.split("/").filter(Boolean);
  const a = path.split("/").filter(Boolean);
  if (p.length !== a.length) return null;
  const params: Record<string, string> = {};
  for (let i = 0; i < p.length; i++) {
    if (p[i].startsWith(":")) params[p[i].slice(1)] = decodeURIComponent(a[i]);
    else if (p[i] !== a[i]) return null;
  }
  return params;
}

/** 키별 분당 요청 수(메모리). 인스턴스마다 따로 세므로 상한은 근사치다. */
export class RateLimiter {
  private hits = new Map<string, { all: number[]; writes: number[] }>();
  constructor(private perMinute: number, private writesPerMinute: number) {}

  /** 허용이면 0, 아니면 다시 시도할 때까지의 초. */
  take(keyId: string, write: boolean, now: number): number {
    const h = this.hits.get(keyId) ?? { all: [], writes: [] };
    const since = now - 60_000;
    h.all = h.all.filter((t) => t > since);
    h.writes = h.writes.filter((t) => t > since);
    const full = h.all.length >= this.perMinute ? h.all : write && h.writes.length >= this.writesPerMinute ? h.writes : null;
    if (full) {
      this.hits.set(keyId, h);
      return Math.max(1, Math.ceil((full[0] + 60_000 - now) / 1000));
    }
    h.all.push(now);
    if (write) h.writes.push(now);
    this.hits.set(keyId, h);
    return 0;
  }
}

export function agentApiHandler(config: AgentApiConfig): (req: Request) => Promise<Response> {
  const { routes, store } = config;
  const base = (config.basePath ?? "").replace(/\/$/, "");
  const limits = config.limits ?? { perMinute: 60, writesPerMinute: 20 };
  const limiter = new RateLimiter(limits.perMinute, limits.writesPerMinute);
  const now = config.now ?? Date.now;
  const idemWait = config.idempotencyWait ?? { tries: 20, ms: 250 };
  // 같은 인스턴스에서 실행 중인 멱등 키 — 뒤에 온 요청은 앞 요청이 끝날 때까지 기다렸다 저장된 응답을 받는다
  const inflight = new Map<string, Promise<void>>();

  return async (req) => {
    const url = new URL(req.url);
    let path = url.pathname;
    const at = base ? path.indexOf(base) : -1;
    if (at >= 0) path = path.slice(at + base.length) || "/";

    // 1) 라우트
    let route: Route | undefined;
    let params: Record<string, string> = {};
    let pathKnown = false;
    for (const r of routes) {
      const m = match(r.pattern, path);
      if (!m) continue;
      pathKnown = true;
      if (r.method === req.method) {
        route = r;
        params = m;
        break;
      }
    }
    if (!route) return pathKnown ? err(405, "method_not_allowed") : err(404, "not_found");

    // 2) 키
    const raw = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "").trim();
    if (!raw) return err(401, "missing_key");
    let key: AgentKey | null;
    try {
      key = await store.findKey(await sha256Hex(raw));
    } catch (e) {
      console.error("findKey", e);
      return err(500, "server_error");
    }
    if (!key || key.revoked_at) return err(401, "invalid_key");
    if (!key.scopes.includes(route.scope)) return err(403, "insufficient_scope", `needs ${route.scope}`);

    // 3) 속도
    const write = route.method !== "GET";
    const wait = limiter.take(key.id, write, now());
    if (wait) return err(429, "rate_limited", undefined, { "Retry-After": String(wait) });

    // 4) 멱등(POST만) — 같은 키·같은 멱등 키는 한 번만 실행한다.
    // 같은 인스턴스는 메모리 잠금으로 줄 세우고, 인스턴스 사이는 store.claimIdempotent로 실행 전에 키를 잡는다.
    const idem = req.method === "POST" ? req.headers.get("Idempotency-Key")?.trim() ?? "" : "";
    if (req.method === "POST" && (!idem || idem.length > 200)) return err(400, "idempotency_key_required");
    let unlock: (() => void) | null = null;
    if (idem) {
      const lockKey = `${key.id}\n${idem}`;
      while (inflight.has(lockKey)) await inflight.get(lockKey);
      let done!: () => void;
      inflight.set(lockKey, new Promise<void>((r) => (done = r)));
      unlock = () => {
        inflight.delete(lockKey);
        done();
      };
    }

    let claimed = false;
    let settled = false; // 응답을 저장했거나 저장을 시도했다 — 대기 표시를 지우지 않는다
    try {
      if (idem) {
        try {
          if (store.claimIdempotent) {
            for (let i = 0;; i++) {
              const c = await store.claimIdempotent(key.id, idem);
              if (c === "claimed") {
                claimed = true;
                break;
              }
              if (c !== "busy") return json(c.body, c.status, { "Idempotent-Replay": "true" });
              if (i >= idemWait.tries) {
                return err(409, "idempotency_in_progress", "the same request is still running, try again", { "Retry-After": "1" });
              }
              await new Promise((r) => setTimeout(r, idemWait.ms));
            }
          } else {
            const prev = await store.getIdempotent(key.id, idem);
            if (prev) return json(prev.body, prev.status, { "Idempotent-Replay": "true" });
          }
        } catch (e) {
          console.error("claimIdempotent", e);
          return err(500, "server_error");
        }
      }

      // 5) 본문
      let body: Record<string, unknown> = {};
      if (req.method === "POST" || req.method === "PATCH") {
        const text = await req.text();
        if (text) {
          try {
            const parsed = JSON.parse(text);
            if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return err(400, "body_must_be_object");
            body = parsed;
          } catch {
            return err(400, "invalid_json");
          }
        }
      }

      // 6) 실행
      let status: number;
      let out: unknown;
      let targetId: string | null = null;
      try {
        const token = await store.userToken(key.user_id);
        if (!token) return err(409, "account_not_supported", "this account cannot be used with API keys");
        await store.touchKey(key.id).catch((e) => console.error("touchKey", e));
        const r = await route.handler({ userId: key.user_id, token, params, query: url.searchParams, body, keyId: key.id });
        status = r.status ?? 200;
        out = r.body;
        targetId = r.targetId ?? null;
      } catch (e) {
        if (e instanceof ApiError) {
          status = e.status;
          out = { error: e.code, ...(e.message !== e.code ? { message: e.message } : {}) };
        } else {
          console.error(route.method, route.pattern, e);
          status = 500;
          out = { error: "server_error" };
        }
      }

      // 7) 멱등 저장(성공만 — 실패는 다시 시도할 수 있어야 한다) + 감사
      if (idem && status < 300) {
        settled = true; // 저장이 실패해도 대기 표시는 남긴다 — 지우면 다시 시도가 같은 쓰기를 또 한다
        await store.putIdempotent(key.id, idem, { status, body: out }).catch((e) => console.error("putIdempotent", e));
      }
      // MCP 도구 호출(agent_mcp.ts가 X-Mcp-Tool을 붙인다)은 mcp:<도구>로 남긴다
      const tool = req.headers.get("X-Mcp-Tool") ?? "";
      const auditPath = /^[a-z_]{1,64}$/.test(tool) ? `mcp:${tool}` : route.pattern;
      await store
        .audit({ key_id: key.id, user_id: key.user_id, method: route.method, path: auditPath, status, target_id: targetId })
        .catch((e) => console.error("audit", e));
      return json(out, status);
    } finally {
      if (claimed && !settled && store.releaseIdempotent) {
        await store.releaseIdempotent(key.id, idem).catch((e) => console.error("releaseIdempotent", e));
      }
      unlock?.();
    }
  };
}

// ── 검증 도우미 ─────────────────────────────────────────────────────

const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

export function isDate(v: unknown): v is string {
  if (typeof v !== "string" || !DATE_RE.test(v)) return false;
  const d = new Date(`${v}T00:00:00Z`);
  return !isNaN(d.getTime()) && d.toISOString().slice(0, 10) === v;
}

export function reqDate(v: unknown, field: string): string {
  if (!isDate(v)) throw new ApiError(400, "invalid_field", `${field} must be YYYY-MM-DD`);
  return v;
}

export function optDate(v: unknown, field: string): string | undefined {
  return v === undefined || v === null ? undefined : reqDate(v, field);
}

export function reqEnum<T extends string>(v: unknown, allowed: readonly T[], field: string): T {
  if (typeof v !== "string" || !(allowed as readonly string[]).includes(v)) {
    throw new ApiError(400, "invalid_field", `${field} must be one of ${allowed.join(", ")}`);
  }
  return v as T;
}

export function optEnum<T extends string>(v: unknown, allowed: readonly T[], field: string): T | undefined {
  return v === undefined || v === null ? undefined : reqEnum(v, allowed, field);
}

export function reqInt(v: unknown, min: number, max: number, field: string): number {
  if (typeof v !== "number" || !Number.isInteger(v) || v < min || v > max) {
    throw new ApiError(400, "invalid_field", `${field} must be an integer ${min}-${max}`);
  }
  return v;
}

export function optInt(v: unknown, min: number, max: number, field: string): number | undefined {
  return v === undefined || v === null ? undefined : reqInt(v, min, max, field);
}

export function reqString(v: unknown, min: number, max: number, field: string): string {
  if (typeof v !== "string") throw new ApiError(400, "invalid_field", `${field} must be a string`);
  const t = v.trim();
  if (t.length < min || t.length > max) throw new ApiError(400, "invalid_field", `${field} length must be ${min}-${max}`);
  return t;
}

export function optString(v: unknown, max: number, field: string): string | undefined {
  return v === undefined || v === null ? undefined : reqString(v, 0, max, field);
}

export function optBool(v: unknown, field: string): boolean | undefined {
  if (v === undefined || v === null) return undefined;
  if (typeof v !== "boolean") throw new ApiError(400, "invalid_field", `${field} must be a boolean`);
  return v;
}

export function reqUuid(v: unknown, field: string): string {
  if (typeof v !== "string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v)) {
    throw new ApiError(400, "invalid_field", `${field} must be a uuid`);
  }
  return v.toLowerCase();
}

/** 허용 목록에 없는 키가 오면 400 — 에이전트가 오타 난 필드를 조용히 잃지 않게. */
export function onlyFields(body: Record<string, unknown>, allowed: readonly string[]): void {
  const extra = Object.keys(body).filter((k) => !allowed.includes(k));
  if (extra.length) throw new ApiError(400, "unknown_field", `unknown field(s): ${extra.join(", ")}`);
}

// ── 날짜·시간대 ─────────────────────────────────────────────────────

/** IANA 시간대 확인. 앱 저장값을 못 믿는 경우가 있어 v1은 요청의 tz를 받는다. */
export function reqTz(v: unknown): string {
  if (typeof v !== "string" || !v) throw new ApiError(400, "tz_required", "tz (IANA time zone) is required");
  try {
    new Intl.DateTimeFormat("en-US", { timeZone: v });
  } catch {
    throw new ApiError(400, "invalid_tz", "tz must be an IANA time zone");
  }
  return v;
}

/** 그 시간대의 오늘(YYYY-MM-DD). */
export function todayIn(tz: string, nowMs = Date.now()): string {
  return new Intl.DateTimeFormat("en-CA", { timeZone: tz, year: "numeric", month: "2-digit", day: "2-digit" }).format(
    new Date(nowMs),
  );
}

export function addDays(date: string, days: number): string {
  const d = new Date(`${date}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

/** 두 날짜 사이 일수(b - a). */
export function daysBetween(a: string, b: string): number {
  return Math.round((Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / 86_400_000);
}

/** 그 시간대에서 날짜의 자정을 UTC ISO로(timestamptz 컬럼용). */
export function midnightIn(date: string, tz: string): string {
  const guess = Date.parse(`${date}T00:00:00Z`);
  // 그 순간의 tz 오프셋을 구해 보정(자정이 DST 경계에 걸리는 드문 경우는 1시간 어긋날 수 있다)
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: tz,
    hourCycle: "h23",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
  }).formatToParts(new Date(guess));
  const get = (t: string) => Number(parts.find((p) => p.type === t)!.value);
  const asUtc = Date.UTC(get("year"), get("month") - 1, get("day"), get("hour"), get("minute"));
  return new Date(guess - (asUtc - guess)).toISOString();
}

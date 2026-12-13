// agent-api의 Supabase 저장소 — 키·감사·멱등은 서비스 롤, 사용자 데이터는 그 사용자의 access token(RLS 그대로).
// 정본 = joon_app_kit/deno/agent_api_supabase.ts(사본: supabase/functions/_shared/). 테이블 = agent_api_keys.sql.
//
// 사용자 토큰: restore_key.ts와 같은 방식 — admin.generateLink(magiclink, 메일 안 보냄)의 hashed_token을
// anon 클라이언트로 verifyOtp해 세션을 받는다. JWT secret이 필요 없다. 이메일 없는 계정은 null(409).
// 세션은 사용자별로 만료 2분 전까지 인스턴스 메모리에 둔다. 키를 해지하면 다음 요청부터 findKey에서 막힌다.
// 같은 사용자의 링크를 새로 만들면 앞의 링크가 무효가 된다 — 그래서 같은 인스턴스의 동시 요청은 발급 하나를
// 함께 기다리고(inflight), 다른 인스턴스와 겹쳐 verifyOtp가 실패하면 조금 기다렸다 새 링크로 다시 받는다.
import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";
import { type AgentKey, type AgentStore, PENDING_STALE_MS, StoreError } from "./agent_api.ts";

type Cached = { token: string; expiresAt: number };

export function supabaseAgentStore(url: string, serviceKey: string, anonKey: string): AgentStore {
  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  let lastPrune = 0;

  async function mint(userId: string): Promise<Cached | null> {
    const { data: found, error: findError } = await admin.auth.admin.getUserById(userId);
    if (findError) throw new StoreError(`getUserById: ${findError.status}`);
    const email = found.user?.email;
    if (!email) return null;
    const { data: link, error: linkError } = await admin.auth.admin.generateLink({ type: "magiclink", email });
    if (linkError) throw new StoreError(`generateLink: ${linkError.status}`);
    const anon = createClient(url, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
    const { data, error } = await anon.auth.verifyOtp({ token_hash: link.properties.hashed_token, type: "magiclink" });
    if (error || !data.session) throw new StoreError(`verifyOtp: ${error?.status}`);
    return { token: data.session.access_token, expiresAt: (data.session.expires_at ?? 0) * 1000 };
  }
  const tokens = userTokens(mint);

  return {
    async findKey(keyHash) {
      const { data, error } = await admin
        .from("agent_api_keys")
        .select("id, user_id, scopes, revoked_at")
        .eq("key_hash", keyHash)
        .maybeSingle();
      if (error) throw new StoreError(`findKey: ${error.code}`);
      return data as AgentKey | null;
    },
    async touchKey(keyId) {
      await admin.from("agent_api_keys").update({ last_used_at: new Date().toISOString() }).eq("id", keyId);
    },
    async audit(entry) {
      const { error } = await admin.from("agent_audit_log").insert(entry);
      if (error) throw new StoreError(`audit: ${error.code}`);
      // 감사 90일·멱등 24시간 정리 — 인스턴스마다 하루 한 번쯤
      if (Date.now() - lastPrune > 24 * 3600_000) {
        lastPrune = Date.now();
        await admin.rpc("prune_agent_logs");
      }
    },
    async getIdempotent(keyId, idemKey) {
      const { data, error } = await admin
        .from("agent_idempotency")
        .select("status, body")
        .eq("key_id", keyId)
        .eq("idem_key", idemKey)
        .gt("status", 0) // status 0 = 실행 중 표시
        .gt("created_at", new Date(Date.now() - 24 * 3600_000).toISOString())
        .maybeSingle();
      if (error) throw new StoreError(`getIdempotent: ${error.code}`);
      return data;
    },
    // 실행 전에 키를 잡는다: 없으면 대기 행(status 0)을 넣고(on conflict do nothing), 있으면 멈춘 대기·24시간 지난
    // 응답만 조건부 update로 넘겨받는다. 두 문장 모두 한 번에 한 요청만 성공한다(행 잠금 뒤 조건을 다시 본다).
    async claimIdempotent(keyId, idemKey) {
      const t = Date.now();
      const row = { key_id: keyId, idem_key: idemKey, status: 0, body: {}, created_at: new Date(t).toISOString() };
      const ins = await admin
        .from("agent_idempotency")
        .upsert(row, { onConflict: "key_id,idem_key", ignoreDuplicates: true })
        .select("key_id");
      if (ins.error) throw new StoreError(`claimIdempotent: ${ins.error.code}`);
      if (ins.data?.length) return "claimed";
      const stale = new Date(t - PENDING_STALE_MS).toISOString();
      const expired = new Date(t - 24 * 3600_000).toISOString();
      const took = await admin
        .from("agent_idempotency")
        .update({ status: 0, body: {}, created_at: row.created_at })
        .eq("key_id", keyId)
        .eq("idem_key", idemKey)
        .or(`and(status.eq.0,created_at.lt."${stale}"),created_at.lt."${expired}"`)
        .select("key_id");
      if (took.error) throw new StoreError(`claimIdempotent: ${took.error.code}`);
      if (took.data?.length) return "claimed";
      const { data, error } = await admin
        .from("agent_idempotency")
        .select("status, body")
        .eq("key_id", keyId)
        .eq("idem_key", idemKey)
        .maybeSingle();
      if (error) throw new StoreError(`claimIdempotent: ${error.code}`);
      return data && data.status > 0 ? data : "busy";
    },
    async releaseIdempotent(keyId, idemKey) {
      const { error } = await admin
        .from("agent_idempotency")
        .delete()
        .eq("key_id", keyId)
        .eq("idem_key", idemKey)
        .eq("status", 0);
      if (error) throw new StoreError(`releaseIdempotent: ${error.code}`);
    },
    async putIdempotent(keyId, idemKey, res) {
      const { error } = await admin
        .from("agent_idempotency")
        .upsert({ key_id: keyId, idem_key: idemKey, status: res.status, body: res.body, created_at: new Date().toISOString() });
      if (error) throw new StoreError(`putIdempotent: ${error.code}`);
    },
    userToken: tokens.get,
  };
}

/** OAuth(agent_oauth.ts)의 SQL 함수 호출 — 서비스 롤. 테이블 반환 함수는 행 배열, void는 빈 배열. */
export function supabaseOAuthRpc(url: string, serviceKey: string) {
  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  return async (fn: string, args: Record<string, unknown>): Promise<Record<string, unknown>[]> => {
    const { data, error } = await admin.rpc(fn, args);
    if (error) throw new StoreError(`${fn}: ${error.code}`);
    return Array.isArray(data) ? data : data == null ? [] : [data];
  };
}

/** 사용자 토큰으로 PostgREST를 부르는 클라이언트 — RLS가 그대로 걸린다. */
export function userClient(url: string, anonKey: string, token: string): SupabaseClient {
  return createClient(url, anonKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: `Bearer ${token}` } },
  });
}

/**
 * 사용자 토큰 캐시 — 만료 2분 전까지 재사용, 같은 사용자의 동시 발급은 하나로 합치고,
 * 발급이 실패하면(다른 인스턴스가 링크를 무효로 만든 경우) 잠깐 쉬었다 retries번까지 다시 한다.
 */
export function userTokens(
  mint: (userId: string) => Promise<Cached | null>,
  opts: { retries?: number; sleep?: (ms: number) => Promise<void>; now?: () => number } = {},
) {
  const retries = opts.retries ?? 2;
  const sleep = opts.sleep ?? ((ms) => new Promise((r) => setTimeout(r, ms)));
  const now = opts.now ?? Date.now;
  const cache = new Map<string, Cached>();
  const inflight = new Map<string, Promise<string | null>>();

  async function fresh(userId: string): Promise<string | null> {
    for (let attempt = 0; ; attempt++) {
      try {
        const got = await mint(userId);
        if (!got) return null;
        cache.set(userId, got);
        return got.token;
      } catch (e) {
        if (attempt >= retries) throw e;
        await sleep(150 + Math.floor(Math.random() * 250) * (attempt + 1));
      }
    }
  }

  return {
    get(userId: string): Promise<string | null> {
      const hit = cache.get(userId);
      if (hit && hit.expiresAt - 120_000 > now()) return Promise.resolve(hit.token);
      let p = inflight.get(userId);
      if (!p) {
        p = fresh(userId).finally(() => inflight.delete(userId));
        inflight.set(userId, p);
      }
      return p;
    },
  };
}

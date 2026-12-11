// agent-api의 Supabase 저장소 — 키·감사·멱등은 서비스 롤, 사용자 데이터는 그 사용자의 access token(RLS 그대로).
// 정본 = joon_app_kit/deno/agent_api_supabase.ts(사본: supabase/functions/_shared/). 테이블 = agent_api_keys.sql.
//
// 사용자 토큰: restore_key.ts와 같은 방식 — admin.generateLink(magiclink, 메일 안 보냄)의 hashed_token을
// anon 클라이언트로 verifyOtp해 세션을 받는다. JWT secret이 필요 없다. 이메일 없는 계정은 null(409).
// 세션은 사용자별로 만료 2분 전까지 인스턴스 메모리에 둔다. 키를 해지하면 다음 요청부터 findKey에서 막힌다.
import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";
import { type AgentKey, type AgentStore, StoreError } from "./agent_api.ts";

type Cached = { token: string; expiresAt: number };

export function supabaseAgentStore(url: string, serviceKey: string, anonKey: string): AgentStore {
  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const cache = new Map<string, Cached>();
  let lastPrune = 0;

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
        .gt("created_at", new Date(Date.now() - 24 * 3600_000).toISOString())
        .maybeSingle();
      if (error) throw new StoreError(`getIdempotent: ${error.code}`);
      return data;
    },
    async putIdempotent(keyId, idemKey, res) {
      const { error } = await admin
        .from("agent_idempotency")
        .upsert({ key_id: keyId, idem_key: idemKey, status: res.status, body: res.body, created_at: new Date().toISOString() });
      if (error) throw new StoreError(`putIdempotent: ${error.code}`);
    },
    async userToken(userId) {
      const hit = cache.get(userId);
      if (hit && hit.expiresAt - 120_000 > Date.now()) return hit.token;
      const { data: found, error: findError } = await admin.auth.admin.getUserById(userId);
      if (findError) throw new StoreError(`getUserById: ${findError.status}`);
      const email = found.user?.email;
      if (!email) return null;
      const { data: link, error: linkError } = await admin.auth.admin.generateLink({ type: "magiclink", email });
      if (linkError) throw new StoreError(`generateLink: ${linkError.status}`);
      const anon = createClient(url, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
      const { data, error } = await anon.auth.verifyOtp({ token_hash: link.properties.hashed_token, type: "magiclink" });
      if (error || !data.session) throw new StoreError(`verifyOtp: ${error?.status}`);
      const token = data.session.access_token;
      cache.set(userId, { token, expiresAt: (data.session.expires_at ?? 0) * 1000 });
      return token;
    },
  };
}

/** 사용자 토큰으로 PostgREST를 부르는 클라이언트 — RLS가 그대로 걸린다. */
export function userClient(url: string, anonKey: string, token: string): SupabaseClient {
  return createClient(url, anonKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: `Bearer ${token}` } },
  });
}

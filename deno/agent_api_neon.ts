// agent-api의 Neon 저장소 — 키·감사·멱등은 DB 소유자 역할 연결(sql), 사용자 데이터는 Firebase ID 토큰으로 Data API.
// 정본 = joon_app_kit/deno/agent_api_neon.ts. sql은 @neondatabase/serverless의 neon(DATABASE_URL)처럼
// (strings, ...values) => Promise<rows[]> 인 태그 함수를 넘긴다 — 이 파일은 import가 없어 Node·Deno 둘 다 된다.
import { type AgentKey, type AgentStore } from "./agent_api.ts";

export type SqlTag = (strings: TemplateStringsArray, ...values: unknown[]) => Promise<Record<string, unknown>[]>;

/** @neondatabase/serverless의 sql.query(text, params) — 이름이 정해진 SQL 함수만 부르므로 문자열 조합이 안전하다. */
export type SqlQuery = (text: string, params: unknown[]) => Promise<Record<string, unknown>[]>;

/** OAuth(agent_oauth.ts)의 SQL 함수 호출 — DB 소유자 역할. */
export function neonOAuthRpc(query: SqlQuery) {
  return (fn: string, args: Record<string, unknown>): Promise<Record<string, unknown>[]> => {
    if (!/^agent_oauth_[a-z_]+$/.test(fn)) throw new Error(`not an oauth function: ${fn}`);
    const keys = Object.keys(args);
    if (!keys.every((k) => /^p_[a-z_]+$/.test(k))) throw new Error("bad argument name");
    return query(`select * from ${fn}(${keys.map((k, i) => `${k} => $${i + 1}`).join(", ")})`, Object.values(args));
  };
}

export function neonAgentStore(sql: SqlTag, userToken: (uid: string) => Promise<string | null>): AgentStore {
  let lastPrune = 0;
  return {
    async findKey(keyHash) {
      const rows = await sql`select id, user_id, scopes, revoked_at from agent_api_keys where key_hash = ${keyHash}`;
      const r = rows[0];
      return r
        ? ({
          id: String(r.id),
          user_id: String(r.user_id),
          scopes: r.scopes as string[],
          revoked_at: r.revoked_at ? String(r.revoked_at) : null,
        } satisfies AgentKey)
        : null;
    },
    async touchKey(keyId) {
      await sql`update agent_api_keys set last_used_at = now() where id = ${keyId}`;
    },
    async audit(e) {
      await sql`insert into agent_audit_log (key_id, user_id, method, path, status, target_id)
                values (${e.key_id}, ${e.user_id}, ${e.method}, ${e.path}, ${e.status}, ${e.target_id})`;
      // Neon에는 pg_cron이 없어 하루 한 번쯤 여기서 지운다
      if (Date.now() - lastPrune > 24 * 3600_000) {
        lastPrune = Date.now();
        await sql`select prune_agent_logs()`;
      }
    },
    async getIdempotent(keyId, idemKey) {
      const rows = await sql`select status, body from agent_idempotency
                             where key_id = ${keyId} and idem_key = ${idemKey}
                               and created_at > now() - interval '24 hours'`;
      return rows[0] ? { status: Number(rows[0].status), body: rows[0].body } : null;
    },
    async putIdempotent(keyId, idemKey, res) {
      await sql`insert into agent_idempotency (key_id, idem_key, status, body)
                values (${keyId}, ${idemKey}, ${res.status}, ${JSON.stringify(res.body)}::jsonb)
                on conflict (key_id, idem_key) do update set status = excluded.status, body = excluded.body, created_at = now()`;
    },
    userToken,
  };
}

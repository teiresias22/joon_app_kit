// agent-api의 Neon 저장소 — 키·감사·멱등은 DB 소유자 역할 연결(sql), 사용자 데이터는 Firebase ID 토큰으로 Data API.
// 정본 = joon_app_kit/deno/agent_api_neon.ts. sql은 @neondatabase/serverless의 neon(DATABASE_URL)처럼
// (strings, ...values) => Promise<rows[]> 인 태그 함수를 넘긴다 — 이 파일은 import가 없어 Node·Deno 둘 다 된다.
import { type AgentKey, type AgentStore } from "./agent_api.ts";

export type SqlTag = (strings: TemplateStringsArray, ...values: unknown[]) => Promise<Record<string, unknown>[]>;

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

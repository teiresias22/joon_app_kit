// agent_api_neon.ts 멱등 SQL 통합 테스트 — PGlite(메모리 Postgres)에 agent_api_keys.sql을 올려 실제 문장을 돈다.
// 실행: deno test -A deno/agent_api_neon_test.ts
import { assert, assertEquals } from "jsr:@std/assert@1";
import { PGlite } from "npm:@electric-sql/pglite@0.3";
import { neonAgentStore, type SqlTag } from "./agent_api_neon.ts";

const root = new URL("..", import.meta.url).pathname;
const USER = "11111111-1111-4111-8111-111111111111";
const KEY = "33333333-3333-4333-8333-333333333333";

async function setup() {
  const out = await new Deno.Command("sh", { args: [`${root}tools/agent_api_sql.sh`, "supabase", "cod"] }).output();
  assert(out.success, new TextDecoder().decode(out.stderr));
  const db = new PGlite();
  await db.exec(`
    create role anon; create role authenticated; create role service_role;
    create schema auth;
    create table auth.users (id uuid primary key, email text);
    create function auth.uid() returns uuid language sql stable as 'select null::uuid';
    insert into auth.users values ('${USER}', 'a@example.com');
  `);
  await db.exec(new TextDecoder().decode(out.stdout));
  await db.exec(`insert into agent_api_keys (id, user_id, name, key_hash, scopes)
                 values ('${KEY}', '${USER}', 't', 'h', '{read,write}')`);
  const sql: SqlTag = async (strings, ...values) => {
    const text = strings.reduce((a, s, i) => `${a}$${i}${s}`);
    return (await db.query(text, values)).rows as Record<string, unknown>[];
  };
  return { db, store: neonAgentStore(sql, () => Promise.resolve("t")) };
}

Deno.test("Neon 멱등: 동시에 잡으면 하나만 claimed, 나머지는 busy", async () => {
  const { store } = await setup();
  const got = await Promise.all([1, 2, 3].map(() => store.claimIdempotent!(KEY, "i")));
  assertEquals(got.filter((g) => g === "claimed").length, 1);
  assertEquals(got.filter((g) => g === "busy").length, 2);
  assertEquals(await store.getIdempotent(KEY, "i"), null); // 실행 중 표시는 응답이 아니다
});

Deno.test("Neon 멱등: 저장 뒤에는 응답을 주고, 풀면 다시 잡힌다", async () => {
  const { store } = await setup();
  assertEquals(await store.claimIdempotent!(KEY, "a"), "claimed");
  await store.putIdempotent(KEY, "a", { status: 201, body: { id: "x" } });
  assertEquals(await store.claimIdempotent!(KEY, "a"), { status: 201, body: { id: "x" } });
  assertEquals(await store.getIdempotent(KEY, "a"), { status: 201, body: { id: "x" } });
  await store.releaseIdempotent!(KEY, "a"); // 끝난 응답은 지우지 않는다
  assertEquals(await store.getIdempotent(KEY, "a"), { status: 201, body: { id: "x" } });

  assertEquals(await store.claimIdempotent!(KEY, "b"), "claimed");
  await store.releaseIdempotent!(KEY, "b");
  assertEquals(await store.claimIdempotent!(KEY, "b"), "claimed");
});

Deno.test("Neon 멱등: 멈춘 대기(1분)와 24시간 지난 응답은 넘겨받는다", async () => {
  const { db, store } = await setup();
  assertEquals(await store.claimIdempotent!(KEY, "s"), "claimed");
  assertEquals(await store.claimIdempotent!(KEY, "s"), "busy");
  await db.exec(`update agent_idempotency set created_at = now() - interval '2 minutes' where idem_key = 's'`);
  assertEquals(await store.claimIdempotent!(KEY, "s"), "claimed");

  await store.putIdempotent(KEY, "old", { status: 200, body: {} });
  await db.exec(`update agent_idempotency set created_at = now() - interval '25 hours' where idem_key = 'old'`);
  assertEquals(await store.claimIdempotent!(KEY, "old"), "claimed");
});

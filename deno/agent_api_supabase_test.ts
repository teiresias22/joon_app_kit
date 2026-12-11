import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import { userTokens } from "./agent_api_supabase.ts";

const noSleep = () => Promise.resolve();

Deno.test("userTokens: 같은 사용자의 동시 요청은 발급 한 번", async () => {
  let calls = 0;
  const t = userTokens(async () => {
    calls++;
    await new Promise((r) => setTimeout(r, 10));
    return { token: `t${calls}`, expiresAt: Date.now() + 3600_000 };
  }, { sleep: noSleep });
  const got = await Promise.all([t.get("u"), t.get("u"), t.get("u")]);
  assertEquals(got, ["t1", "t1", "t1"]);
  assertEquals(calls, 1);
  assertEquals(await t.get("u"), "t1"); // 캐시
  assertEquals(calls, 1);
});

Deno.test("userTokens: 발급 실패는 다시 시도, 한도를 넘으면 에러", async () => {
  let calls = 0;
  const t = userTokens(() => {
    calls++;
    if (calls < 3) return Promise.reject(new Error("verifyOtp: 403"));
    return Promise.resolve({ token: "ok", expiresAt: Date.now() + 3600_000 });
  }, { sleep: noSleep });
  assertEquals(await t.get("u"), "ok");
  assertEquals(calls, 3);

  let n = 0;
  const bad = userTokens(() => { n++; return Promise.reject(new Error("verifyOtp: 403")); }, { sleep: noSleep });
  await assertRejects(() => bad.get("u"));
  assertEquals(n, 3);
  // 실패 뒤 다음 요청은 새로 시도
  await assertRejects(() => bad.get("u"));
  assertEquals(n, 6);
});

Deno.test("userTokens: 만료 2분 전이면 새로 받고, 이메일 없는 계정은 null", async () => {
  let clock = 0;
  let calls = 0;
  const t = userTokens(() => {
    calls++;
    return Promise.resolve({ token: `t${calls}`, expiresAt: 300_000 });
  }, { sleep: noSleep, now: () => clock });
  assertEquals(await t.get("u"), "t1");
  clock = 200_000;
  assertEquals(await t.get("u"), "t2");
  const none = userTokens(() => Promise.resolve(null), { sleep: noSleep });
  assertEquals(await none.get("u"), null);
});

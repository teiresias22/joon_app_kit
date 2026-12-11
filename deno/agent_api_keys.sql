-- agent-api 사용자별 API 키·감사 로그·멱등 응답. 정본 = joon_app_kit/deno/agent_api_keys.sql
-- 앱 사본은 tools/agent_api_sql.sh <supabase|almost|discard> <접두어>로 만든다 — 키 접두어(cod/twm/alm/dsc),
-- 현재 사용자 함수(Supabase auth.uid() / Almost private.uid() / Discard auth.user_id()), 역할 이름을 바꾼다.
-- 키 원문은 어디에도 저장하지 않는다 — create_agent_key가 한 번만 돌려주고 sha256 hex만 남긴다.
-- 앱(authenticated)은 자기 키의 메타데이터만 읽고, 만들기·해지는 함수로만 한다. key_hash는 못 읽는다.
-- 서버 함수(agent-api, 서비스 롤/소유자 역할)가 key_hash로 조회하고 감사·멱등 행을 쓴다.

create table if not exists agent_api_keys (
  id uuid primary key default gen_random_uuid(),
  user_id __USER_ID_TYPE__ not null __USER_ID_DEFAULT__,
  key_hash text not null unique,
  name text not null check (char_length(name) between 1 and 40),
  scopes text[] not null check (scopes <@ array['read', 'write']::text[] and cardinality(scopes) > 0),
  last_used_at timestamptz,
  revoked_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists agent_api_keys_user_idx on agent_api_keys (user_id);

create table if not exists agent_audit_log (
  id bigint generated always as identity primary key,
  key_id uuid not null references agent_api_keys (id) on delete cascade,
  user_id __USER_ID_TYPE__ not null,
  method text not null,
  path text not null,
  status int not null,
  target_id text,
  created_at timestamptz not null default now()
);
create index if not exists agent_audit_log_user_idx on agent_audit_log (user_id, created_at desc);
create index if not exists agent_audit_log_created_idx on agent_audit_log (created_at);

create table if not exists agent_idempotency (
  key_id uuid not null references agent_api_keys (id) on delete cascade,
  idem_key text not null,
  status int not null,
  body jsonb not null,
  created_at timestamptz not null default now(),
  primary key (key_id, idem_key)
);
create index if not exists agent_idempotency_created_idx on agent_idempotency (created_at);

alter table agent_api_keys enable row level security;
alter table agent_audit_log enable row level security;
alter table agent_idempotency enable row level security;

revoke all on agent_api_keys, agent_audit_log, agent_idempotency from __APP_ROLES__;

-- 앱: 내 키 목록(해시 제외)·내 활동 기록 읽기
grant select (id, name, scopes, last_used_at, revoked_at, created_at) on agent_api_keys to __AUTH_ROLE__;
grant select on agent_audit_log to __AUTH_ROLE__;
drop policy if exists "own keys" on agent_api_keys;
create policy "own keys" on agent_api_keys for select to __AUTH_ROLE__ using (user_id = __UID__);
drop policy if exists "own audit" on agent_audit_log;
create policy "own audit" on agent_audit_log for select to __AUTH_ROLE__ using (user_id = __UID__);

-- 키 만들기 — 원문은 이 응답에서 한 번만. 사람당 살아 있는 키 10개까지.
create or replace function create_agent_key(p_name text, p_scopes text[])
  returns table (id uuid, key text)
  language plpgsql security definer set search_path = __SEARCH_PATH__
as $$
declare
  me __USER_ID_TYPE__ := __UID__;
  raw text;
begin
  if me is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if (select count(*) from agent_api_keys k where k.user_id = me and k.revoked_at is null) >= 10 then
    raise exception 'too many keys' using errcode = 'P0001', hint = 'limit';
  end if;
  -- uuid v4 두 개 = 난수 244비트
  raw := '__PREFIX___' || replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
  return query
    insert into agent_api_keys as k (user_id, key_hash, name, scopes)
    values (me, encode(sha256(convert_to(raw, 'UTF8')), 'hex'), trim(p_name), p_scopes)
    returning k.id, raw;
end;
$$;

create or replace function revoke_agent_key(p_id uuid)
  returns void
  language sql security definer set search_path = __SEARCH_PATH__
as $$
  update agent_api_keys set revoked_at = now()
  where id = p_id and user_id = __UID__ and revoked_at is null;
$$;

revoke execute on function create_agent_key(text, text[]) from public;
revoke execute on function revoke_agent_key(uuid) from public;
grant execute on function create_agent_key(text, text[]) to __AUTH_ROLE__;
grant execute on function revoke_agent_key(uuid) to __AUTH_ROLE__;

-- 보관: 감사 90일, 멱등 24시간. agent-api 함수가 인스턴스마다 하루 한 번쯤 부른다(pg_cron 없는 프로젝트도 같게).
create or replace function prune_agent_logs()
  returns void
  language sql security definer set search_path = __SEARCH_PATH__
as $$
  delete from agent_audit_log where created_at < now() - interval '90 days';
  delete from agent_idempotency where created_at < now() - interval '24 hours';
$$;
revoke execute on function prune_agent_logs() from public;
__SERVICE_GRANT__

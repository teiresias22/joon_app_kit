-- agent-api OAuth(설계 "AI 커넥터 설계 — MCP + OAuth (v2)" 2단계). 정본 = joon_app_kit/deno/agent_oauth.sql
-- agent_api_keys.sql 다음에 적용한다. 앱 사본: tools/agent_api_sql.sh <supabase|almost|discard> <접두어> deno/agent_oauth.sql
--
-- 승인 한 건 = agent_api_keys 한 행(kind 'oauth') — 해지·감사·속도 제한은 v1 키와 같다.
-- 토큰·코드·폴링 비밀은 sha256 hex만 저장한다(원문은 agent-api 함수가 만들어 한 번만 돌려준다).
-- 흐름: authorize → 요청(pending, 사용자 코드) → 앱에서 승인(approve_agent_request) → 승인 페이지 폴링이
--       인가 코드를 받음(issued, 60초) → token 교환(used) → 접근 토큰 1시간 + 갱신 토큰(회전형, 90일 미사용 만료).
-- 앱(authenticated)은 get/approve/deny_agent_request만 부른다. 나머지 agent_oauth_* 함수와 테이블은 서버 전용.

alter table agent_api_keys add column if not exists kind text not null default 'manual';
alter table agent_api_keys add column if not exists client_id text;
alter table agent_api_keys drop constraint if exists agent_api_keys_kind_check;
alter table agent_api_keys add constraint agent_api_keys_kind_check check (kind in ('manual', 'oauth'));
grant select (kind, client_id) on agent_api_keys to __AUTH_ROLE__;

create table if not exists agent_oauth_clients (
  id text primary key,
  name text not null,
  redirect_uris text[] not null,
  kind text not null check (kind in ('dcr', 'cimd')),
  fetched_at timestamptz not null default now(),
  last_used_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

create table if not exists agent_oauth_requests (
  id uuid primary key default gen_random_uuid(),
  user_code text not null unique,
  poll_hash text not null,
  client_id text not null references agent_oauth_clients (id) on delete cascade,
  redirect_uri text not null,
  code_challenge text not null,
  scopes text[] not null,
  state text,
  status text not null default 'pending' check (status in ('pending', 'approved', 'denied', 'issued', 'used')),
  user_id __USER_ID_TYPE__,
  allow_write boolean,
  code_hash text unique,
  code_expires_at timestamptz,
  expires_at timestamptz not null default now() + interval '10 minutes',
  created_at timestamptz not null default now()
);
create index if not exists agent_oauth_requests_created_idx on agent_oauth_requests (created_at);

create table if not exists agent_oauth_tokens (
  token_hash text primary key,
  key_id uuid not null references agent_api_keys (id) on delete cascade,
  kind text not null check (kind in ('access', 'refresh')),
  expires_at timestamptz not null,
  used_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists agent_oauth_tokens_key_idx on agent_oauth_tokens (key_id);
create index if not exists agent_oauth_tokens_expires_idx on agent_oauth_tokens (expires_at);

-- 틀린 승인 코드 — 사용자당 10분에 5번까지
create table if not exists agent_oauth_failures (
  user_id __USER_ID_TYPE__ not null,
  created_at timestamptz not null default now()
);
create index if not exists agent_oauth_failures_user_idx on agent_oauth_failures (user_id, created_at);

alter table agent_oauth_clients enable row level security;
alter table agent_oauth_requests enable row level security;
alter table agent_oauth_tokens enable row level security;
alter table agent_oauth_failures enable row level security;
revoke all on agent_oauth_clients, agent_oauth_requests, agent_oauth_tokens, agent_oauth_failures from __APP_ROLES__;

-- ── 앱이 부르는 함수 ───────────────────────────────────────────────

-- 코드(대시·공백·소문자 무시)로 대기 중 요청을 본다. 없으면 오답 1회.
create or replace function get_agent_request(p_code text)
  returns table (client_name text, redirect_host text, scopes text[], expires_at timestamptz)
  language plpgsql security definer set search_path = __SEARCH_PATH__
as $$
declare
  me __USER_ID_TYPE__ := __UID__;
  c text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
begin
  if me is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if (select count(*) from agent_oauth_failures f
      where f.user_id = me and f.created_at > now() - interval '10 minutes') >= 5 then
    raise exception 'too many attempts' using errcode = 'P0001', hint = 'attempts';
  end if;
  return query
    select cl.name, substring(r.redirect_uri from '^[A-Za-z][A-Za-z0-9+.-]*://([^/?#]+)'), r.scopes, r.expires_at
    from agent_oauth_requests r join agent_oauth_clients cl on cl.id = r.client_id
    where r.user_code = c and r.status = 'pending' and r.expires_at > now();
  if not found then
    insert into agent_oauth_failures (user_id) values (me);
  end if;
end;
$$;

-- 승인 — 요청을 호출한 사용자에 묶는다. 인가 코드는 승인 페이지가 폴링할 때 만든다.
create or replace function approve_agent_request(p_code text, p_allow_write boolean)
  returns void
  language plpgsql security definer set search_path = __SEARCH_PATH__
as $$
declare
  me __USER_ID_TYPE__ := __UID__;
  c text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
begin
  if me is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  __APPROVE_CHECK__
  if (select count(*) from agent_api_keys k where k.user_id = me and k.revoked_at is null) >= 10 then
    raise exception 'too many keys' using errcode = 'P0001', hint = 'limit';
  end if;
  update agent_oauth_requests r set status = 'approved', user_id = me, allow_write = coalesce(p_allow_write, false)
  where r.user_code = c and r.status = 'pending' and r.expires_at > now();
  if not found then
    raise exception 'request not found' using errcode = 'P0001', hint = 'not_found';
  end if;
end;
$$;

create or replace function deny_agent_request(p_code text)
  returns void
  language plpgsql security definer set search_path = __SEARCH_PATH__
as $$
declare
  c text := upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g'));
begin
  if __UID__ is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  update agent_oauth_requests r set status = 'denied'
  where r.user_code = c and r.status = 'pending' and r.expires_at > now();
end;
$$;

-- Supabase·Neon은 기본 권한으로 새 함수 실행을 앱 역할에 직접 준다 — public만 빼서는 안 막힌다
revoke execute on function get_agent_request(text) from public, __APP_ROLES__;
revoke execute on function approve_agent_request(text, boolean) from public, __APP_ROLES__;
revoke execute on function deny_agent_request(text) from public, __APP_ROLES__;
grant execute on function get_agent_request(text) to __AUTH_ROLE__;
grant execute on function approve_agent_request(text, boolean) to __AUTH_ROLE__;
grant execute on function deny_agent_request(text) to __AUTH_ROLE__;

-- ── 서버(agent-api 함수) 전용 ──────────────────────────────────────

create or replace function agent_oauth_client_get(p_id text)
  returns table (id text, name text, redirect_uris text[], kind text, fetched_at timestamptz)
  language sql security definer set search_path = __SEARCH_PATH__
as $$
  update agent_oauth_clients c set last_used_at = now() where c.id = p_id
  returning c.id, c.name, c.redirect_uris, c.kind, c.fetched_at;
$$;

create or replace function agent_oauth_client_put(p_id text, p_name text, p_redirect_uris text[], p_kind text)
  returns void
  language sql security definer set search_path = __SEARCH_PATH__
as $$
  insert into agent_oauth_clients (id, name, redirect_uris, kind) values (p_id, p_name, p_redirect_uris, p_kind)
  on conflict (id) do update set name = excluded.name, redirect_uris = excluded.redirect_uris,
    fetched_at = now(), last_used_at = now();
$$;

-- 사용자 코드가 겹치면 null — 함수가 새 코드로 다시 부른다.
create or replace function agent_oauth_request_create(
  p_user_code text, p_poll_hash text, p_client_id text, p_redirect_uri text,
  p_code_challenge text, p_scopes text[], p_state text)
  returns table (id uuid)
  language sql security definer set search_path = __SEARCH_PATH__
as $$
  insert into agent_oauth_requests as r (user_code, poll_hash, client_id, redirect_uri, code_challenge, scopes, state)
  values (p_user_code, p_poll_hash, p_client_id, p_redirect_uri, p_code_challenge, p_scopes, p_state)
  on conflict (user_code) do nothing
  returning r.id;
$$;

-- 승인 페이지 폴링. 승인됐으면 이번 호출의 코드 해시를 저장하고 'issued'(한 번만), 그 뒤로는 'done'.
create or replace function agent_oauth_poll(p_id uuid, p_poll_hash text, p_code_hash text)
  returns table (status text, redirect_uri text, state text)
  language plpgsql security definer set search_path = __SEARCH_PATH__
as $$
declare
  r agent_oauth_requests;
begin
  select * into r from agent_oauth_requests q where q.id = p_id and q.poll_hash = p_poll_hash for update;
  if not found then
    return query select 'not_found'::text, null::text, null::text;
    return;
  end if;
  if r.status = 'pending' and r.expires_at <= now() then
    return query select 'expired'::text, r.redirect_uri, r.state;
  elsif r.status = 'approved' then
    if r.expires_at + interval '10 minutes' <= now() then
      return query select 'expired'::text, r.redirect_uri, r.state;
      return;
    end if;
    update agent_oauth_requests q set status = 'issued', code_hash = p_code_hash,
      code_expires_at = now() + interval '60 seconds'
    where q.id = p_id;
    return query select 'issued'::text, r.redirect_uri, r.state;
  elsif r.status in ('issued', 'used') then
    return query select 'done'::text, r.redirect_uri, r.state;
  else
    return query select r.status, r.redirect_uri, r.state;
  end if;
end;
$$;

-- 인가 코드 → 연결(키 행) + 토큰. PKCE(S256)는 여기서 확인한다. 코드는 맞든 틀리든 한 번 쓰면 끝.
create or replace function agent_oauth_exchange(
  p_code_hash text, p_client_id text, p_redirect_uri text, p_verifier text,
  p_key_hash text, p_access_hash text, p_refresh_hash text, p_access_ttl int, p_refresh_ttl int)
  returns table (error text, key_id uuid, scopes text[])
  language plpgsql security definer set search_path = __SEARCH_PATH__
as $$
declare
  r agent_oauth_requests;
  cname text;
  sc text[];
  kid uuid;
begin
  update agent_oauth_requests q set status = 'used'
  where q.code_hash = p_code_hash and q.status = 'issued'
  returning * into r;
  if not found or r.code_expires_at <= now() or r.client_id <> p_client_id or r.redirect_uri <> p_redirect_uri
     or rtrim(translate(encode(sha256(convert_to(p_verifier, 'UTF8')), 'base64'), '+/', '-_'), '=') <> r.code_challenge then
    return query select 'invalid_grant'::text, null::uuid, null::text[];
    return;
  end if;
  sc := case when r.allow_write then r.scopes else array_remove(r.scopes, 'write') end;
  if cardinality(sc) = 0 then
    sc := array['read'];
  end if;
  select coalesce(nullif(left(trim(c.name), 40), ''), 'AI') into cname from agent_oauth_clients c where c.id = r.client_id;
  insert into agent_api_keys as k (user_id, key_hash, name, scopes, kind, client_id)
  values (r.user_id, p_key_hash, coalesce(cname, 'AI'), sc, 'oauth', r.client_id)
  returning k.id into kid;
  insert into agent_oauth_tokens (token_hash, key_id, kind, expires_at) values
    (p_access_hash, kid, 'access', now() + make_interval(secs => p_access_ttl)),
    (p_refresh_hash, kid, 'refresh', now() + make_interval(secs => p_refresh_ttl));
  return query select null::text, kid, sc;
end;
$$;

-- 갱신 토큰 회전. 이미 쓴 갱신 토큰이 다시 오면 그 연결 전체를 해지한다(탈취 탐지).
create or replace function agent_oauth_refresh(
  p_refresh_hash text, p_client_id text, p_access_hash text, p_new_refresh_hash text,
  p_access_ttl int, p_refresh_ttl int)
  returns table (error text, key_id uuid, scopes text[])
  language plpgsql security definer set search_path = __SEARCH_PATH__
as $$
declare
  t agent_oauth_tokens;
  k agent_api_keys;
begin
  select * into t from agent_oauth_tokens x where x.token_hash = p_refresh_hash and x.kind = 'refresh' for update;
  if not found then
    return query select 'invalid_grant'::text, null::uuid, null::text[];
    return;
  end if;
  select * into k from agent_api_keys x where x.id = t.key_id;
  if k.revoked_at is not null or k.client_id is distinct from p_client_id then
    return query select 'invalid_grant'::text, null::uuid, null::text[];
    return;
  end if;
  if t.used_at is not null then
    update agent_api_keys x set revoked_at = now() where x.id = k.id;
    delete from agent_oauth_tokens x where x.key_id = k.id;
    return query select 'invalid_grant'::text, null::uuid, null::text[];
    return;
  end if;
  if t.expires_at <= now() then
    return query select 'invalid_grant'::text, null::uuid, null::text[];
    return;
  end if;
  update agent_oauth_tokens x set used_at = now() where x.token_hash = p_refresh_hash;
  insert into agent_oauth_tokens (token_hash, key_id, kind, expires_at) values
    (p_access_hash, k.id, 'access', now() + make_interval(secs => p_access_ttl)),
    (p_new_refresh_hash, k.id, 'refresh', now() + make_interval(secs => p_refresh_ttl));
  update agent_oauth_clients c set last_used_at = now() where c.id = k.client_id;
  return query select null::text, k.id, k.scopes;
end;
$$;

-- 살아 있는 접근 토큰 → 그 연결의 키 행(findKey와 같은 모양).
create or replace function agent_oauth_find_access(p_hash text)
  returns table (id uuid, user_id __USER_ID_TYPE__, scopes text[], revoked_at timestamptz)
  language sql stable security definer set search_path = __SEARCH_PATH__
as $$
  select k.id, k.user_id, k.scopes, k.revoked_at
  from agent_oauth_tokens t join agent_api_keys k on k.id = t.key_id
  where t.token_hash = p_hash and t.kind = 'access' and t.expires_at > now();
$$;

-- 토큰 해지(RFC 7009) — 접근·갱신 어느 쪽이든 그 연결 전체를 끊는다.
create or replace function agent_oauth_revoke(p_hash text)
  returns void
  language plpgsql security definer set search_path = __SEARCH_PATH__
as $$
declare
  kid uuid;
begin
  select t.key_id into kid from agent_oauth_tokens t where t.token_hash = p_hash;
  if kid is null then
    return;
  end if;
  update agent_api_keys k set revoked_at = now() where k.id = kid and k.revoked_at is null;
  delete from agent_oauth_tokens t where t.key_id = kid;
end;
$$;

revoke execute on function agent_oauth_client_get(text) from public, __APP_ROLES__;
revoke execute on function agent_oauth_client_put(text, text, text[], text) from public, __APP_ROLES__;
revoke execute on function agent_oauth_request_create(text, text, text, text, text, text[], text) from public, __APP_ROLES__;
revoke execute on function agent_oauth_poll(uuid, text, text) from public, __APP_ROLES__;
revoke execute on function agent_oauth_exchange(text, text, text, text, text, text, text, int, int) from public, __APP_ROLES__;
revoke execute on function agent_oauth_refresh(text, text, text, text, int, int) from public, __APP_ROLES__;
revoke execute on function agent_oauth_find_access(text) from public, __APP_ROLES__;
revoke execute on function agent_oauth_revoke(text) from public, __APP_ROLES__;
__SERVER_GRANTS__

-- 보관: v1(감사 90일, 멱등 24시간)에 더해 만료 1일 지난 요청·토큰·오답, 30일 안 쓴 클라이언트(살아 있는 연결 제외).
create or replace function prune_agent_logs()
  returns void
  language sql security definer set search_path = __SEARCH_PATH__
as $$
  delete from agent_audit_log where created_at < now() - interval '90 days';
  delete from agent_idempotency where created_at < now() - interval '24 hours';
  delete from agent_oauth_requests where created_at < now() - interval '1 day';
  delete from agent_oauth_tokens where expires_at < now() - interval '1 day';
  delete from agent_oauth_failures where created_at < now() - interval '1 day';
  delete from agent_oauth_clients c where c.last_used_at < now() - interval '30 days'
    and not exists (select 1 from agent_api_keys k where k.client_id = c.id and k.revoked_at is null);
$$;
revoke execute on function prune_agent_logs() from public, __APP_ROLES__;

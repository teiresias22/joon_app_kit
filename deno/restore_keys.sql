-- 제로탭 로그인 복원 키(Android Restore Credentials). 정본 = joon_app_kit/deno/restore_keys.sql
-- 서버 함수(restore-key, 서비스 롤)만 읽고 쓴다 — 앱(anon·authenticated)에는 권한이 없다.
create table if not exists public.restore_keys (
  credential_id text primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  public_key text not null,
  counter bigint not null default 0,
  created_at timestamptz not null default now(),
  last_used_at timestamptz,
  -- 로그아웃하면 유예(3일) 뒤 시각을 넣는다 — 그 뒤로는 복원에 못 쓴다
  disabled_after timestamptz
);

create index if not exists restore_keys_user_id_idx on public.restore_keys (user_id);

alter table public.restore_keys enable row level security;
revoke all on public.restore_keys from anon, authenticated;

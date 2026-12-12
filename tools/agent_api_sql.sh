#!/bin/sh
# 정본 deno/agent_api_keys.sql을 앱용으로 바꿔 표준 출력에 낸다(마이그레이션 파일로 저장).
# 사용: tools/agent_api_sql.sh supabase cod > ../color_of_days/supabase/migrations/<시각>_agent_api_keys.sql
#       tools/agent_api_sql.sh almost alm  > ../almost/db/migrations/013_agent_api_keys.sql
#       tools/agent_api_sql.sh discard dsc > ../discard/db/migrations/007_agent_api_keys.sql
#       세 번째 인자로 다른 정본을 준다: tools/agent_api_sql.sh supabase cod deno/agent_oauth.sql (OAuth, 2단계)
set -e
kind="$1"; prefix="$2"
src="${3:-$(dirname "$0")/../deno/agent_api_keys.sql}"
oauth_fns='agent_oauth_client_get(text), agent_oauth_client_put(text, text, text[], text), agent_oauth_request_create(text, text, text, text, text, text[], text), agent_oauth_poll(uuid, text, text), agent_oauth_exchange(text, text, text, text, text, text, text, int, int), agent_oauth_refresh(text, text, text, text, int, int), agent_oauth_find_access(text), agent_oauth_revoke(text)'
approve='' ; grants=
case "$kind" in
  supabase) uid='auth.uid()'; idtype='uuid'; iddef='references auth.users (id) on delete cascade'
            roles='anon, authenticated'; auth='authenticated'; sp='public, pg_temp'
            svc='grant execute on function prune_agent_logs() to service_role;'
            grants="grant execute on function $oauth_fns to service_role;"
            # 사용자 토큰을 이메일로 만들기 때문에(agent_api_supabase.ts) 이메일 없는 계정은 승인 단계에서 막는다
            approve="if not exists (select 1 from auth.users u where u.id = me and coalesce(u.email, '') <> '') then raise exception 'account not supported' using errcode = 'P0001', hint = 'account'; end if;" ;;
  almost)   uid='(SELECT private.uid())'; idtype='text'; iddef=''
            roles='anonymous, authenticated'; auth='authenticated'; sp='public, pg_temp' ;;
  discard)  uid='auth.user_id()'; idtype='text'; iddef=''
            roles='anonymous, authenticated'; auth='authenticated'; sp='public, pg_temp' ;;
  *) echo "kind: supabase|almost|discard" >&2; exit 1 ;;
esac
sed -e "s/__PREFIX__/$prefix/g" -e "s/__UID__/$uid/g" -e "s/__USER_ID_TYPE__/$idtype/g" \
    -e "s/__USER_ID_DEFAULT__/$iddef/g" -e "s/__APP_ROLES__/$roles/g" -e "s/__AUTH_ROLE__/$auth/g" \
    -e "s/__SEARCH_PATH__/$sp/g" -e "s/__SERVICE_GRANT__/${svc:-}/" \
    -e "s/__SERVER_GRANTS__/$grants/" -e "s/__APPROVE_CHECK__/$approve/" "$src"

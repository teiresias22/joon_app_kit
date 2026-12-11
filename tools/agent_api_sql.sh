#!/bin/sh
# 정본 deno/agent_api_keys.sql을 앱용으로 바꿔 표준 출력에 낸다(마이그레이션 파일로 저장).
# 사용: tools/agent_api_sql.sh supabase cod > ../color_of_days/supabase/migrations/<시각>_agent_api_keys.sql
#       tools/agent_api_sql.sh almost alm  > ../almost/db/migrations/013_agent_api_keys.sql
#       tools/agent_api_sql.sh discard dsc > ../discard/db/migrations/007_agent_api_keys.sql
set -e
kind="$1"; prefix="$2"
src="$(dirname "$0")/../deno/agent_api_keys.sql"
case "$kind" in
  supabase) uid='auth.uid()'; idtype='uuid'; iddef='references auth.users (id) on delete cascade'
            roles='anon, authenticated'; auth='authenticated'; sp='public, pg_temp'
            svc='grant execute on function prune_agent_logs() to service_role;' ;;
  almost)   uid='(SELECT private.uid())'; idtype='text'; iddef=''
            roles='anonymous, authenticated'; auth='authenticated'; sp='public, pg_temp' ;;
  discard)  uid='auth.user_id()'; idtype='text'; iddef=''
            roles='anonymous, authenticated'; auth='authenticated'; sp='public, pg_temp' ;;
  *) echo "kind: supabase|almost|discard" >&2; exit 1 ;;
esac
sed -e "s/__PREFIX__/$prefix/g" -e "s/__UID__/$uid/g" -e "s/__USER_ID_TYPE__/$idtype/g" \
    -e "s/__USER_ID_DEFAULT__/$iddef/g" -e "s/__APP_ROLES__/$roles/g" -e "s/__AUTH_ROLE__/$auth/g" \
    -e "s/__SEARCH_PATH__/$sp/g" -e "s/__SERVICE_GRANT__/${svc:-}/" "$src"

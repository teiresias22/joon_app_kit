#!/bin/sh
# 정본 deno/*.ts(테스트 제외)를 앱 레포로 복사한다. 기본 대상은 supabase/functions/_shared/.
# 사용: tools/sync_deno.sh <레포> [모듈…]   예) tools/sync_deno.sh ../color_of_days google apple
#       DEST=functions/agent-api/src tools/sync_deno.sh ../almost agent_api agent_api_firebase agent_api_neon  (Neon Function)
set -e
dir="$(dirname "$0")/../deno"
repo="$1"; shift
dest="${DEST:-supabase/functions/_shared}"
for m in "$@"; do cp "$dir/$m.ts" "$repo/$dest/$m.ts" && echo "$repo/$dest $m"; done

#!/bin/sh
# 정본 deno/*.ts(테스트 제외)를 앱 레포의 supabase/functions/_shared/로 복사한다.
# 사용: tools/sync_deno.sh <레포> [모듈…]   예) tools/sync_deno.sh ../color_of_days google apple
set -e
dir="$(dirname "$0")/../deno"
repo="$1"; shift
for m in "$@"; do cp "$dir/$m.ts" "$repo/supabase/functions/_shared/$m.ts" && echo "$repo $m"; done

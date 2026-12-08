#!/bin/sh
# 정본 l10n.py를 앱 레포의 tool/l10n.py로 복사한다. 사용: tools/sync_l10n.sh ../almost ../discard ...
set -e
src="$(dirname "$0")/l10n.py"
for app in "$@"; do cp "$src" "$app/tool/l10n.py" && echo "$app"; done

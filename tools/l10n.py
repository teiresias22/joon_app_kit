#!/usr/bin/env python3
"""lib/l10n/parts/*.json(영역별 문구) → lib/l10n/app_{ko,en,es,ja}.arb → flutter gen-l10n → dart format.

정본 = joon_app_kit/tools/l10n.py. 앱의 tool/l10n.py는 사본이다 — 고칠 땐 정본을 고치고 joon_app_kit/tools/sync_l10n.sh로 배포.

parts 파일 형식: {"key": {"ko": "...", "en": "...", "es": "...", "ja": "...",
                         "placeholders": {...}(선택, ARB와 같음), "description": "..."(선택)}}
키는 영역 접두사로 시작하는 lowerCamelCase(예: shopTitle). 겹치는 키·빠진 언어는 오류.
여러 사람이 동시에 돌려도 되게 잠금을 건다(마지막 실행이 전부를 다시 만든다).
"""
import fcntl
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PARTS = ROOT / "lib/l10n/parts"
LOCALES = ["ko", "en", "es", "ja"]


def main() -> int:
    lock = open(ROOT / "build/.l10n.lock", "w") if (ROOT / "build").exists() else open(f"/tmp/{ROOT.name}_l10n.lock", "w")
    fcntl.flock(lock, fcntl.LOCK_EX)
    merged: dict[str, dict] = {}
    owner: dict[str, str] = {}
    errors = []
    for part in sorted(PARTS.glob("*.json")):
        try:
            data = json.loads(part.read_text(encoding="utf-8"))
        except json.JSONDecodeError as e:
            errors.append(f"{part.name}: JSON 오류 {e}")
            continue
        for key, entry in data.items():
            if key in merged:
                errors.append(f"{part.name}: '{key}'가 {owner[key]}에도 있다")
                continue
            missing = [l for l in LOCALES if not entry.get(l)]
            if missing:
                errors.append(f"{part.name}: '{key}'에 {missing} 없음")
            merged[key] = entry
            owner[key] = part.name
    if errors:
        print("\n".join(errors), file=sys.stderr)
        return 1
    for loc in LOCALES:
        arb = {"@@locale": loc}
        for key in sorted(merged):
            entry = merged[key]
            arb[key] = entry.get(loc) or entry["ko"]
            if loc == "ko":
                meta = {k: entry[k] for k in ("description", "placeholders") if k in entry}
                if meta:
                    arb[f"@{key}"] = meta
        (ROOT / f"lib/l10n/app_{loc}.arb").write_text(
            json.dumps(arb, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
        )
    r = subprocess.run(["flutter", "gen-l10n"], cwd=ROOT, capture_output=True, text=True)
    out = (r.stdout + r.stderr).strip()
    if r.returncode != 0:
        print(out, file=sys.stderr)
        return r.returncode
    # CI 형식 검사(dart format --set-exit-if-changed)가 생성 파일도 보므로 맞춰 둔다
    subprocess.run(["dart", "format", "lib/l10n/gen"], cwd=ROOT, capture_output=True)
    print(f"{len(merged)} keys × {len(LOCALES)} locales")
    return 0


if __name__ == "__main__":
    sys.exit(main())

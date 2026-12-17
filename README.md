# joon_app_kit

Small Flutter packages shared by my indie apps. Each package is used on its own, so an app only pulls the plugins it needs.

| Package | What it does |
|---|---|
| `joon_other_apps` | "Other apps by this developer" screen. Reads `https://apps.joon.is-a.dev/developer-apps.json` |
| `joon_review_prompt` | Asks for a store review after a few good moments, at most once every 120 days |
| `joon_posthog` | PostHog setup with `app`/`environment`/`installer` properties, identity switching, Android install attribution |
| `joon_restore_credentials` | Android zero-tap sign-in restore on a new device (Credential Manager Restore Credentials) for Supabase apps. Server: `deno/restore_key.ts` |

## Use

```yaml
dependencies:
  joon_other_apps:
    git:
      url: https://github.com/teiresias22/joon_app_kit.git
      path: packages/joon_other_apps
      ref: v1.0.0
```

No keys live here. Apps pass their PostHog key and attribution endpoint in.

## Release

Change code → run `flutter test` in each changed package → tag `vX.Y.Z` → bump `ref` in the apps.

## Tools

`tools/l10n.py` builds `lib/l10n/app_{ko,en,es,ja}.arb` from `lib/l10n/parts/*.json`, then runs `flutter gen-l10n` and `dart format`.
Apps keep a copy at `tool/l10n.py`. Edit this copy, then push it to the apps:

```sh
tools/sync_l10n.sh ../almost ../discard ../trace_line ../way_archive ../signal_bid
```

## CI

`.github/workflows/flutter-ci.yml` is a reusable check (format · analyze · test, no secrets). Call it from an app:

```yaml
jobs:
  check:
    uses: teiresias22/joon_app_kit/.github/workflows/flutter-ci.yml@v1.1.0
    with:
      setup: touch .env   # stub gitignored assets
      format: changed     # all | changed | none
      fatal-infos: false
```

## Edge Function modules

`deno/google.ts` (service-account OAuth token, FCM v1 send) and `deno/apple.ts` (Sign in with Apple client secret, code exchange, revoke).
Each repo keeps a copy in `supabase/functions/_shared/` so deploys don't depend on GitHub. Edit here, run `cd deno && deno test`, then:

```sh
tools/sync_deno.sh ../color_of_days google apple
```

`deno/restore_key.ts` is the WebAuthn server for `joon_restore_credentials` (Google Play requires zero-tap restore from 2027-04). Each app adds:

1. `restore_keys` table: copy `deno/restore_keys.sql` into `supabase/migrations/`
2. `_shared/restore_key.ts` (sync) and a `restore-key` function that calls `restoreKeyHandler` with the app's signing cert SHA-256 list. Deploy with `--no-verify-jwt`
3. In the app: `restore()` before deciding signed-in state, `ensureKey()` on sign-in, `forget()` right before sign-out

Copies: color_of_days (google, apple, restore_key) · trace_line (google, apple) · time_with_me (apple) · munjang_gyeot (google, apple) · indie-marketing (google).

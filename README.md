# joon_app_kit

Small Flutter packages shared by my indie apps. Each package is used on its own, so an app only pulls the plugins it needs.

| Package | What it does |
|---|---|
| `joon_other_apps` | "Other apps by this developer" screen. Reads `https://apps.joon.is-a.dev/developer-apps.json` |
| `joon_review_prompt` | Asks for a store review after a few good moments, at most once every 120 days |
| `joon_posthog` | PostHog setup with `app`/`environment` properties, identity switching, Android install attribution |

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

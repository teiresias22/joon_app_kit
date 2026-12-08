/// 인디 앱 공용 PostHog 프로젝트 하나에 여러 앱이 보낸다 — 앱 구분은 `app` 속성.
/// 설계: indie-marketing docs/superpowers/specs/2026-10-26-posthog-unified-design.md
/// 로그인 연결(Firebase·Supabase)은 앱마다 달라 앱에 남기고, 여기엔 공통 조각만 둔다.
library;

export 'src/install_attribution.dart';
export 'src/posthog.dart';

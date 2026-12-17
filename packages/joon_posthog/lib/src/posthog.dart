import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:posthog_flutter/posthog_flutter.dart';

String? _app;

/// PostHog를 켜고 모든 이벤트에 app·environment를 붙인다. [app]은 PostHog 앱 id(하이픈 없음).
/// 실패해도 앱 실행은 막지 않는다(분석은 부가 기능).
Future<void> initPosthog(
  String app, {
  required String apiKey,
  String host = 'https://us.i.posthog.com',
}) async {
  _app = app;
  try {
    final config = PostHogConfig(apiKey)
      ..host = host
      ..captureApplicationLifecycleEvents = true
      ..sessionReplay = false
      // 푸시 토큰·알림 열람·서베이는 보내지 않는다(방침 고지 범위 밖) — posthog_flutter 5.35+ 기본값이 켜짐
      ..capturePushNotificationSubscriptions = false
      ..capturePushNotificationOpened = false
      ..surveys = false
      ..debug = kDebugMode;
    await Posthog().setup(config);
    await registerPosthogBase();
  } catch (e) {
    debugPrint('PostHog 초기화 실패: $e');
  }
}

/// 모든 이벤트에 붙는 공통 속성. 초기화 때와 reset 뒤에 부른다 — reset이 등록 속성까지 지운다.
Future<void> registerPosthogBase() async {
  final app = _app;
  if (app == null) return;
  await Posthog().register('app', app);
  await Posthog().register(
    'environment',
    kDebugMode ? 'staging' : 'production',
  );
  await registerInstaller();
}

/// 스토어가 알려 준 설치 경로. 값이 없으면 'none'
/// (adb·Flutter로 올린 빌드는 'none'이거나 'com.android.shell' 같은 패키지 이름).
String installerOf(String? installerStore) =>
    installerStore == null || installerStore.isEmpty ? 'none' : installerStore;

/// 이 설치본의 설치 경로(package_info_plus `installerStore`).
/// Android는 설치를 시작한 패키지 — Play에서 받았으면 `com.android.vending`.
/// iOS는 `com.apple`(App Store) · `com.apple.testflight`(샌드박스 영수증) · `com.apple.simulator`.
/// 못 읽으면 null — 'none'(읽었는데 없음)과 구분한다.
Future<String?> readInstaller() async {
  try {
    return installerOf((await PackageInfo.fromPlatform()).installerStore);
  } catch (_) {
    return null;
  }
}

/// 설치 경로를 모든 이벤트에 붙인다 — 내 기기에 올린 빌드를 PostHog에서 가려내는 데 쓴다.
/// 공통 속성을 앱이 직접 등록한다면 초기화 때와 reset 뒤에 이것도 같이 부른다.
Future<void> registerInstaller() async {
  final installer = await readInstaller();
  if (installer != null) await Posthog().register('installer', installer);
}

/// 계정 생성 10분 안이면 신규 가입(전 앱 공통 기준).
bool isFreshSignup(DateTime? createdAt, DateTime now) =>
    createdAt != null &&
    now.difference(createdAt) < const Duration(minutes: 10);

/// Play referrer의 `ph`(joon-dev-web Google Play 버튼이 붙이는 웹 PostHog distinct_id).
/// 모양이 아니면 null — referrer는 누구나 만들 수 있는 링크라 아무 값이나 alias하지 않는다.
String? webDistinctIdFrom(String referrer) {
  try {
    final ph = Uri.splitQueryString(referrer)['ph'];
    return ph != null && RegExp(r'^[A-Za-z0-9-]{1,64}$').hasMatch(ph)
        ? ph
        : null;
  } catch (_) {
    return null;
  }
}

/// Android 첫 실행의 설치 귀인 직후. 웹에서 왔으면 웹 사람을 앱 사람에 합친다.
/// 오가닉도 보낸다 — Application Installed엔 app 속성이 없어 퍼널 단계로 못 쓴다.
void trackInstallAttributed(String referrer) => unawaited(
  safePosthog(() async {
    final p = Uri.splitQueryString(referrer);
    final webId = webDistinctIdFrom(referrer);
    if (webId != null) await Posthog().alias(alias: webId);
    await Posthog().capture(
      eventName: 'install_attributed',
      properties: {
        'source': p['utm_source'] ?? 'none',
        'medium': p['utm_medium'] ?? 'none',
        'campaign': p['utm_campaign'] ?? 'none',
        'web_linked': webId != null,
      },
    );
  }),
);

/// 분석은 부가 기능 — 실패해도 호출한 흐름을 막지 않는다.
Future<void> safePosthog(Future<void> Function() f) async {
  try {
    await f();
  } catch (e) {
    debugPrint('PostHog 이벤트 실패: $e');
  }
}

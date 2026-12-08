// 목록 원본: https://apps.joon.is-a.dev/developer-apps.json (joon-dev-web `pnpm generate:metadata`가 만든다).
import 'dart:convert';

class DeveloperAppReel {
  final String mp4;
  final String poster;

  const DeveloperAppReel({required this.mp4, required this.poster});
}

class DeveloperApp {
  final String id;
  final String name;
  final String tagline;
  final String icon;
  final String webUrl;
  final String? androidPackage;
  final String? iosUrlScheme;

  /// 현재 플랫폼 스토어 주소. 없는 앱은 목록에서 빠지므로 항상 있다.
  final String storeUrl;
  final DeveloperAppReel? reel;

  const DeveloperApp({
    required this.id,
    required this.name,
    required this.tagline,
    required this.icon,
    required this.webUrl,
    required this.androidPackage,
    required this.iosUrlScheme,
    required this.storeUrl,
    required this.reel,
  });
}

/// 현재 플랫폼에서 받을 수 없는 앱과 자기 자신([selfId] = 패키지/번들 ID)을 빼고,
/// 설명은 [lang]이 JSON에 있으면 그 언어, 없으면 영어. 이름·쇼릴은 ko/en뿐이라
/// [lang]이 'ko'면 한국어, 그 밖은 영어. 순서는 JSON 그대로.
List<DeveloperApp> parseDeveloperApps(
  String body, {
  required bool isAndroid,
  required String selfId,
  required String lang,
}) {
  final key = lang == 'ko' ? 'ko' : 'en';
  String pick(dynamic m) => (m as Map<String, dynamic>)[key] as String;
  String pickLang(dynamic m) =>
      ((m as Map<String, dynamic>)[lang] ?? m['en']) as String;
  final apps =
      (jsonDecode(body) as Map<String, dynamic>)['apps'] as List<dynamic>;
  return [
    for (final raw in apps.cast<Map<String, dynamic>>())
      if ((isAndroid ? raw['play_store_url'] : raw['app_store_url']) != null &&
          (isAndroid ? raw['android_package'] : raw['ios_bundle_id']) != selfId)
        DeveloperApp(
          id: raw['id'] as String,
          name: pick(raw['name']),
          tagline: pickLang(raw['tagline']),
          icon: raw['icon'] as String,
          webUrl: raw['web_url'] as String,
          androidPackage: raw['android_package'] as String?,
          iosUrlScheme: raw['ios_url_scheme'] as String?,
          storeUrl:
              (isAndroid ? raw['play_store_url'] : raw['app_store_url'])
                  as String,
          reel: _reel(raw['reel'], key),
        ),
  ];
}

DeveloperAppReel? _reel(dynamic raw, String key) {
  if (raw is! Map<String, dynamic>) return null;
  final r = raw[key] as Map<String, dynamic>;
  return DeveloperAppReel(
    mp4: r['mp4'] as String,
    poster: r['poster'] as String,
  );
}

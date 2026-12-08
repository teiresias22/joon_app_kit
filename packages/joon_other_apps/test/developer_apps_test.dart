import 'package:joon_other_apps/joon_other_apps.dart';
import 'package:flutter_test/flutter_test.dart';

const _body = '''
{"version": 1, "apps": [
  {"id": "self", "name": {"ko": "나", "en": "Me"}, "tagline": {"ko": "가", "en": "a"},
   "icon": "i0", "web_url": "w0", "android_package": "p.self", "ios_bundle_id": "b.self",
   "ios_url_scheme": "self", "app_store_url": "as0", "play_store_url": "ps0", "reel": null},
  {"id": "both", "name": {"ko": "둘", "en": "Both"}, "tagline": {"ko": "나", "en": "b", "ja": "び"},
   "icon": "i1", "web_url": "w1", "android_package": "p.both", "ios_bundle_id": "b.both",
   "ios_url_scheme": "both", "app_store_url": "as1", "play_store_url": "ps1",
   "reel": {"ko": {"mp4": "k.mp4", "poster": "k.webp"}, "en": {"mp4": "e.mp4", "poster": "e.webp"}},
   "future_field": 1},
  {"id": "iosonly", "name": {"ko": "아", "en": "I"}, "tagline": {"ko": "다", "en": "c"},
   "icon": "i2", "web_url": "w2", "android_package": "p.ios", "ios_bundle_id": "b.ios",
   "ios_url_scheme": null, "app_store_url": "as2", "play_store_url": null, "reel": null}
]}
''';

void main() {
  test('Android: 자기 자신·play 없는 앱 숨김, 스토어는 play', () {
    final apps = parseDeveloperApps(
      _body,
      isAndroid: true,
      selfId: 'p.self',
      lang: 'ko',
    );
    expect(apps.map((a) => a.id), ['both']);
    expect(apps.single.storeUrl, 'ps1');
    expect(apps.single.androidPackage, 'p.both');
  });

  test('iOS: 번들 ID로 자기 자신 숨김, 스토어는 App Store, 순서 유지', () {
    final apps = parseDeveloperApps(
      _body,
      isAndroid: false,
      selfId: 'b.self',
      lang: 'ko',
    );
    expect(apps.map((a) => a.id), ['both', 'iosonly']);
    expect(apps.last.storeUrl, 'as2');
    expect(apps.last.iosUrlScheme, isNull);
    expect(apps.last.reel, isNull);
  });

  test('언어: ko면 한국어, 그 밖은 영어(이름·설명·쇼릴)', () {
    final ko = parseDeveloperApps(
      _body,
      isAndroid: true,
      selfId: '',
      lang: 'ko',
    )[1];
    expect((ko.name, ko.tagline, ko.reel!.mp4), ('둘', '나', 'k.mp4'));
    final en = parseDeveloperApps(
      _body,
      isAndroid: true,
      selfId: '',
      lang: 'en',
    )[1];
    expect((en.name, en.tagline, en.reel!.poster), ('Both', 'b', 'e.webp'));
  });

  test('언어: 설명은 기기 언어가 있으면 그 언어, 없으면 영어 — 이름·쇼릴은 ko 외 영어', () {
    final ja = parseDeveloperApps(
      _body,
      isAndroid: true,
      selfId: '',
      lang: 'ja',
    );
    expect(
      (ja[1].name, ja[1].tagline, ja[1].reel!.mp4),
      ('Both', 'び', 'e.mp4'),
    );
    expect(ja[0].tagline, 'a');
    final es = parseDeveloperApps(
      _body,
      isAndroid: true,
      selfId: '',
      lang: 'es',
    )[1];
    expect(es.tagline, 'b');
  });
}

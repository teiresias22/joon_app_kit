import 'package:flutter_test/flutter_test.dart';
import 'package:joon_posthog/joon_posthog.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  group('installerOf — 설치 경로', () {
    test('스토어가 준 값은 그대로', () {
      expect(installerOf('com.android.vending'), 'com.android.vending');
      expect(installerOf('com.apple.testflight'), 'com.apple.testflight');
    });
    test('값이 없으면 none', () {
      expect(installerOf(null), 'none');
      expect(installerOf(''), 'none');
    });
  });

  group('readInstaller — 이 설치본의 설치 경로', () {
    void mock(String? store) => PackageInfo.setMockInitialValues(
      appName: 'app',
      packageName: 'com.example.app',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
      installerStore: store,
    );
    test('Play에서 받은 설치본', () async {
      mock('com.android.vending');
      expect(await readInstaller(), 'com.android.vending');
    });
    test('adb·Flutter로 올린 빌드는 none', () async {
      mock(null);
      expect(await readInstaller(), 'none');
    });
  });

  group('installAttributionBody — attribute-install 요청 본문', () {
    test('설치 경로를 넣는다', () {
      expect(
        installAttributionBody(
          project: 'almost',
          deviceHash: 'd-1',
          referrer: 'utm_source=google-play&utm_medium=organic',
          isDebug: false,
          installer: 'com.android.vending',
        ),
        {
          'project': 'almost',
          'platform': 'android',
          'device_hash': 'd-1',
          'referrer': 'utm_source=google-play&utm_medium=organic',
          'is_debug': false,
          'installer': 'com.android.vending',
        },
      );
    });
    test('설치 경로를 못 읽었으면 키를 뺀다 — 서버는 옛 앱처럼 처리한다', () {
      expect(
        installAttributionBody(
          project: 'almost',
          deviceHash: 'd-1',
          referrer: '',
          isDebug: true,
        ),
        {
          'project': 'almost',
          'platform': 'android',
          'device_hash': 'd-1',
          'referrer': '',
          'is_debug': true,
        },
      );
    });
  });
}

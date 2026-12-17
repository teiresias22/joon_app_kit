import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:http/http.dart' as http;
import 'package:play_install_referrer/play_install_referrer.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'posthog.dart' show readInstaller;

const String _flagKey = 'install_attribution_done_v1';
const String _deviceKey = 'install_attribution_device_v1';

/// 설치 귀인(방문→설치): Android 최초 실행 1회에 Play Install Referrer를 읽어
/// attribute-install 엣지 함수([endpoint], 마케팅 공용 Supabase 프로젝트)로 보낸다. iOS는 아무 것도 안 한다.
/// [project]는 마케팅 project 값(예: `time_with_me`). [anonKey]는 그 프로젝트의 공개 anon 키(함수가 verify_jwt=true).
/// [onReferrer]는 전송 전에 한 번 referrer를 받는다(예: 초대 링크 처리). 전송에 성공하면 [onAttributed].
/// 한 번 성공하면 플래그로 재전송하지 않는다(실패 시 다음 실행에서 재시도).
/// 본문에는 설치 경로(`installer`)도 넣는다 — 서버가 Play 스토어가 아닌 설치를 테스트 설치로 표시한다.
Future<void> runInstallAttribution({
  required String project,
  required Uri endpoint,
  required String anonKey,
  Future<void> Function(String referrer, SharedPreferences prefs)? onReferrer,
  void Function(String referrer)? onAttributed,
}) async {
  if (!Platform.isAndroid) return;

  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(_flagKey) ?? false) return;

  try {
    final details = await PlayInstallReferrer.installReferrer;
    final referrer = details.installReferrer ?? '';
    if (onReferrer != null) await onReferrer(referrer, prefs);

    var deviceHash = prefs.getString(_deviceKey);
    if (deviceHash == null) {
      deviceHash =
          '${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(0xFFFFFFFF)}';
      await prefs.setString(_deviceKey, deviceHash);
    }

    final res = await http.post(
      endpoint,
      headers: {
        'Authorization': 'Bearer $anonKey',
        'apikey': anonKey,
        'Content-Type': 'application/json',
      },
      body: jsonEncode(
        installAttributionBody(
          project: project,
          deviceHash: deviceHash,
          referrer: referrer,
          isDebug: !kReleaseMode,
          installer: await readInstaller(),
        ),
      ),
    );
    if (res.statusCode != 200) return; // 다음 실행에서 재시도
    await prefs.setBool(_flagKey, true);
    onAttributed?.call(referrer);
  } catch (_) {
    // 실패 시 플래그를 두지 않아 다음 실행에서 재시도
  }
}

/// attribute-install 요청 본문. [installer]는 [readInstaller] 값이다 — null(못 읽음)이면 키를 넣지 않고,
/// 서버는 키가 없으면 옛 앱처럼 처리한다. 자체 전송 코드를 가진 앱도 본문은 이것으로 만든다.
Map<String, Object> installAttributionBody({
  required String project,
  required String deviceHash,
  required String referrer,
  required bool isDebug,
  String? installer,
}) => {
  'project': project,
  'platform': 'android',
  'device_hash': deviceHash,
  'referrer': referrer,
  'is_debug': isDebug,
  'installer': ?installer,
};

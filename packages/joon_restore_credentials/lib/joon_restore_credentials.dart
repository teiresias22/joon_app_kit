/// Android 새 기기 제로탭 로그인 복원 (Google Play 기술 품질 요구사항, 2027-04 시행).
///
/// 기기를 바꿀 때 Play 서비스가 이 앱 전용 복원 키(WebAuthn ES256 키쌍)를 새 기기로 옮긴다.
/// 새 기기에서 앱을 처음 열면 [restore]가 그 키로 서명해 서버(`restore-key` 엣지 함수)에서
/// Supabase 세션을 받아 온다 — 사용자는 아무것도 누르지 않는다.
///
/// 앱이 할 일:
/// - 로그인 상태 판정 전(세션이 없을 때) [restore] — 시간 제한을 걸어 부른다
/// - 로그인 직후·앱 시작 때 [ensureKey] (이 기기에서 한 번만 실제로 만든다)
/// - 로그아웃 직전(세션이 살아 있을 때) [forget]
///
/// 서버 = joon_app_kit/deno/restore_key.ts (+ supabase/migrations 의 restore_keys 테이블).
/// iOS·웹에서는 모두 아무것도 하지 않는다.
library;

import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class RestoreCredentials {
  RestoreCredentials(
    this._client, {
    this.functionName = 'restore-key',
    @visibleForTesting MethodChannel? channel,
    @visibleForTesting bool? isAndroid,
  }) : _channel = channel ?? const MethodChannel('joon_restore_credentials'),
       _isAndroid = isAndroid ?? (!kIsWeb && Platform.isAndroid);

  final SupabaseClient _client;
  final String functionName;
  final MethodChannel _channel;
  final bool _isAndroid;

  // 기기별 표시 — 자동 백업에서 빠지는 noBackupFilesDir에 둔다(네이티브 쪽).
  static const _keyMarker = 'key'; // 값 = 서버에 등록한 credential id
  static const _attemptMarker = 'restore_attempted';

  Future<bool> _supported() async =>
      _isAndroid && (await _channel.invokeMethod<bool>('isSupported') ?? false);

  Future<String?> _read(String name) =>
      _channel.invokeMethod<String>('readMarker', {'name': name});

  Future<void> _write(String name, String value) =>
      _channel.invokeMethod('writeMarker', {'name': name, 'value': value});

  Future<Map<String, dynamic>> _call(String action, [Map<String, dynamic>? body]) async {
    final res = await _client.functions.invoke(functionName, body: {'action': action, ...?body});
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<void>? _ensuring;

  /// 로그인돼 있고 이 기기에 아직 키가 없으면 만들어 서버에 등록한다.
  /// 실패해도 로그인에는 영향이 없다 — 다음 앱 시작 때 다시 시도한다.
  /// 겹쳐 불려도(로그인 이벤트가 연달아 와도) 한 번만 돈다.
  Future<void> ensureKey() => _ensuring ??= _ensureKey().whenComplete(() => _ensuring = null);

  Future<void> _ensureKey() async {
    try {
      if (_client.auth.currentSession == null || !await _supported()) return;
      if (await _read(_keyMarker) != null) return;
      final options = await _call('register-options');
      final response = await _channel.invokeMethod<String>('create', jsonEncode(options['options']));
      if (response == null) return;
      final registered = await _call('register', {'response': jsonDecode(response)});
      await _write(_keyMarker, registered['credentialId'] as String);
    } catch (e) {
      debugPrint('restore key 등록 실패(다음에 재시도): $e');
    }
  }

  /// 세션이 없을 때 이 기기의 복원 키로 로그인한다. 로그인되면 true.
  /// 설치마다 한 번만 서버에 묻는다(키가 없거나 거절되면 다시 묻지 않음, 네트워크 오류는 다음에 재시도).
  Future<bool> restore() async {
    try {
      if (_client.auth.currentSession != null || !await _supported()) return false;
      if (await _read(_attemptMarker) != null) return false;
      final options = await _call('restore-options');
      final response = await _channel.invokeMethod<String>('get', jsonEncode(options['options']));
      if (response == null) {
        await _write(_attemptMarker, 'no_key');
        return false;
      }
      final assertion = jsonDecode(response) as Map<String, dynamic>;
      final Map<String, dynamic> restored;
      try {
        restored = await _call('restore', {'response': assertion});
      } on FunctionException catch (e) {
        // 4xx = 서버가 키를 모르거나 끈 경우 — 다시 물어도 같다
        if (e.status >= 400 && e.status < 500) await _write(_attemptMarker, 'rejected');
        rethrow;
      }
      await _client.auth.verifyOTP(
        type: OtpType.magiclink,
        tokenHash: restored['tokenHash'] as String,
      );
      await _write(_attemptMarker, 'restored');
      // 옮겨 온 키가 이제 이 기기의 키다 — 표시를 남겨 ensureKey가 새 키를 또 만들지 않게(서버에 안 쓰는 키가 쌓이지 않게)
      await _write(_keyMarker, assertion['id'] as String);
      return _client.auth.currentSession != null;
    } catch (e) {
      debugPrint('restore key 로그인 실패: $e');
      return false;
    }
  }

  /// 로그아웃 직전(세션이 살아 있을 때) 부른다 — 서버에서 키를 끄고 기기에서 지운다.
  /// 서버 호출이 실패해도 기기 키는 지운다.
  Future<void> forget() async {
    try {
      if (!await _supported()) return;
      final credentialId = await _read(_keyMarker);
      if (credentialId != null && _client.auth.currentSession != null) {
        try {
          await _call('revoke', {'credentialId': credentialId});
        } catch (e) {
          debugPrint('restore key 서버 해지 실패(기기 키는 지움): $e');
        }
      }
      await _channel.invokeMethod('clear');
    } catch (e) {
      debugPrint('restore key 삭제 실패: $e');
    }
  }
}

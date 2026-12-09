import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:joon_restore_credentials/joon_restore_credentials.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _channel = MethodChannel('joon_restore_credentials');

/// 네이티브 쪽 흉내: 표시 파일과 이 기기의 복원 키 유무.
class FakeDevice {
  final markers = <String, String>{};
  bool hasKey = false;
  final calls = <String>[];

  Future<Object?> handle(MethodCall call) async {
    calls.add(call.method);
    final args = call.arguments;
    switch (call.method) {
      case 'isSupported':
        return true;
      case 'readMarker':
        return markers[(args as Map)['name']];
      case 'writeMarker':
        markers[(args as Map)['name'] as String] = args['value'] as String;
        return null;
      case 'create':
        hasKey = true;
        return jsonEncode({'id': 'cred-1', 'kind': 'registration'});
      case 'get':
        return hasKey ? jsonEncode({'id': 'cred-1', 'kind': 'assertion'}) : null;
      case 'clear':
        hasKey = false;
        markers.remove('key');
        return null;
    }
    return null;
  }
}

Map<String, dynamic> _session() => {
  'access_token': 'access',
  'token_type': 'bearer',
  'expires_in': 3600,
  'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
  'refresh_token': 'refresh',
  'user': {
    'id': 'user-1',
    'aud': 'authenticated',
    'app_metadata': <String, dynamic>{},
    'user_metadata': <String, dynamic>{},
    'created_at': '2026-01-01T00:00:00Z',
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeDevice device;
  late List<Map<String, dynamic>> functionCalls;
  late int restoreStatus;

  SupabaseClient client() => SupabaseClient(
    'https://example.supabase.co',
    'anon',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((req) async {
      if (req.url.path == '/functions/v1/restore-key') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        functionCalls.add(body);
        final res = switch (body['action']) {
          'restore-options' || 'register-options' => (200, {
            'options': {'challenge': 'c'},
          }),
          'restore' => (restoreStatus, {'tokenHash': 'hash-1'}),
          'register' => (200, {'credentialId': 'cred-1'}),
          'revoke' => (200, {'ok': true}),
          _ => (400, <String, dynamic>{}),
        };
        return http.Response(jsonEncode(res.$2), res.$1, headers: {'content-type': 'application/json'});
      }
      if (req.url.path == '/auth/v1/verify') {
        expect(jsonDecode(req.body)['token_hash'], 'hash-1');
        return http.Response(jsonEncode(_session()), 200, headers: {'content-type': 'application/json'});
      }
      if (req.url.path == '/auth/v1/logout') return http.Response('', 204);
      return http.Response('not mocked ${req.url}', 500);
    }),
  );

  setUp(() {
    device = FakeDevice();
    functionCalls = [];
    restoreStatus = 200;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      _channel,
      device.handle,
    );
  });

  test('새 기기: 복원 키로 세션을 받고, 다시 묻지 않는다', () async {
    device.hasKey = true;
    final c = client();
    final rc = RestoreCredentials(c, isAndroid: true);

    expect(await rc.restore(), isTrue);
    expect(c.auth.currentSession?.accessToken, 'access');
    expect(functionCalls.map((b) => b['action']), ['restore-options', 'restore']);
    expect(functionCalls.last['response'], {'id': 'cred-1', 'kind': 'assertion'});
    expect(device.markers['restore_attempted'], 'restored');
    // 옮겨 온 키를 이 기기의 키로 쓴다 — 새로 만들지 않는다
    expect(device.markers['key'], 'cred-1');
    await rc.ensureKey();
    expect(functionCalls.map((b) => b['action']), ['restore-options', 'restore']);
    expect(device.calls.where((m) => m == 'create'), isEmpty);
  });

  test('키가 없는 기기는 한 번만 묻는다', () async {
    final rc = RestoreCredentials(client(), isAndroid: true);
    expect(await rc.restore(), isFalse);
    expect(await rc.restore(), isFalse);
    expect(functionCalls.where((b) => b['action'] == 'restore-options'), hasLength(1));
  });

  test('서버 오류(5xx)는 다음에 다시, 거절(4xx)은 그만', () async {
    device.hasKey = true;
    restoreStatus = 500;
    final rc = RestoreCredentials(client(), isAndroid: true);
    expect(await rc.restore(), isFalse);
    expect(device.markers['restore_attempted'], isNull);

    restoreStatus = 404;
    expect(await rc.restore(), isFalse);
    expect(device.markers['restore_attempted'], 'rejected');
  });

  test('로그인 뒤 키를 한 번 만들고, 로그아웃 때 서버 해지 후 지운다', () async {
    device.hasKey = true;
    final c = client();
    final rc = RestoreCredentials(c, isAndroid: true);
    await rc.restore(); // 세션 확보
    device.hasKey = false;
    device.markers.remove('key'); // 일반 로그인처럼 이 기기에 키가 없는 상태로
    functionCalls.clear();

    await Future.wait([rc.ensureKey(), rc.ensureKey()]); // 겹친 호출
    await rc.ensureKey(); // 표시가 있으면 다시 만들지 않음
    expect(functionCalls.map((b) => b['action']), ['register-options', 'register']);
    expect(device.markers['key'], 'cred-1');

    await rc.forget();
    expect(functionCalls.last, {'action': 'revoke', 'credentialId': 'cred-1'});
    expect(device.markers['key'], isNull);
    expect(device.calls.last, 'clear');
  });

  test('세션 없으면 키를 만들지 않고, Android가 아니면 아무것도 안 한다', () async {
    await RestoreCredentials(client(), isAndroid: true).ensureKey();
    expect(device.calls.where((m) => m == 'create'), isEmpty);

    final ios = RestoreCredentials(client(), isAndroid: false);
    expect(await ios.restore(), isFalse);
    await ios.forget();
    expect(device.calls, isEmpty);
    expect(functionCalls, isEmpty);
  });
}

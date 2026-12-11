import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joon_agent_keys/joon_agent_keys.dart';

class _Fake implements AgentKeysBackend {
  final keys = <AgentKey>[];
  List<String>? lastScopes;
  bool full = false;

  @override
  Future<List<AgentKey>> list() async => List.of(keys);

  @override
  Future<CreatedAgentKey> create(String name, List<String> scopes) async {
    if (full) throw const AgentKeyLimitException();
    lastScopes = scopes;
    keys.add(
      AgentKey(
        id: 'k${keys.length}',
        name: name,
        scopes: scopes,
        createdAt: DateTime(2026, 12, 11),
      ),
    );
    return (id: 'k', key: 'cod_SECRET');
  }

  @override
  Future<void> revoke(String id) async {
    final i = keys.indexWhere((k) => k.id == id);
    final k = keys[i];
    keys[i] = AgentKey(
      id: k.id,
      name: k.name,
      scopes: k.scopes,
      createdAt: k.createdAt,
      revokedAt: DateTime(2026, 12, 12),
    );
  }
}

final _s = AgentKeysStrings(
  title: 'AI',
  intro: 'intro',
  apiUrlLabel: 'url',
  empty: 'empty',
  create: 'new',
  nameLabel: 'name',
  nameHint: 'hint',
  allowWrite: 'write',
  allowWriteHint: 'wh',
  readOnly: 'RO',
  readWrite: 'RW',
  createdTitle: 'created',
  createdBody: 'once',
  copy: 'copy',
  copied: 'copied',
  done: 'done',
  revoke: 'revoke',
  revokeConfirmTitle: 'sure',
  revokeConfirmBody: (n) => 'bye $n',
  cancel: 'cancel',
  revoked: 'revoked',
  lastUsed: (d) => 'used $d',
  neverUsed: 'never',
  loadFailed: 'fail',
  retry: 'retry',
  limitReached: 'limit',
  failed: 'err',
);

Finder _sel(String s) =>
    find.byWidgetPredicate((w) => w is SelectableText && w.data == s);

Widget _app(AgentKeysBackend b) => MaterialApp(
  home: AgentKeysScreen(backend: b, strings: _s, apiUrl: 'https://x/agent-api'),
);

void main() {
  test('parseCreatedKey: 배열·객체', () {
    expect(
      parseCreatedKey([
        {'id': 'a', 'key': 'b'},
      ]).key,
      'b',
    );
    expect(parseCreatedKey({'id': 'a', 'key': 'b'}).id, 'a');
  });

  testWidgets('만들기 → 키 한 번 보여 주고 목록에 · 해지', (t) async {
    final b = _Fake();
    await t.pumpWidget(_app(b));
    await t.pumpAndSettle();
    expect(find.text('empty'), findsOneWidget);
    expect(_sel('https://x/agent-api'), findsOneWidget);

    await t.tap(find.text('new'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Claude');
    await t.tap(find.text('write'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(TextButton, 'new'));
    await t.pumpAndSettle();
    expect(b.lastScopes, ['read', 'write']);
    expect(_sel('cod_SECRET'), findsOneWidget);
    await t.tap(find.text('done'));
    await t.pumpAndSettle();
    expect(_sel('cod_SECRET'), findsNothing);
    expect(find.text('RW · never'), findsOneWidget);

    await t.tap(find.text('revoke'));
    await t.pumpAndSettle();
    expect(find.text('bye Claude'), findsOneWidget);
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('revoke')));
    await t.pumpAndSettle();
    expect(find.text('RW · revoked'), findsOneWidget);
  });

  testWidgets('한도면 안내', (t) async {
    final b = _Fake()..full = true;
    await t.pumpWidget(_app(b));
    await t.pumpAndSettle();
    await t.tap(find.text('new'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'x');
    await t.pump();
    await t.tap(find.widgetWithText(TextButton, 'new'));
    await t.pumpAndSettle();
    expect(find.text('limit'), findsOneWidget);
  });

  test('AgentConnector: Claude Code 명령·데스크톱 설정에 키가 들어간다', () {
    const c = AgentConnector(name: 'almost', url: 'https://ai.example/almost/mcp');
    expect(
      c.claudeCodeCommand('alm_K'),
      'claude mcp add --transport http almost https://ai.example/almost/mcp '
      '--header "Authorization: Bearer alm_K"',
    );
    final cfg = jsonDecode(c.claudeDesktopConfig('alm_K')) as Map;
    final server = cfg['mcpServers']['almost'] as Map;
    expect(server['command'], 'npx');
    expect(server['args'], [
      '-y',
      'mcp-remote',
      'https://ai.example/almost/mcp',
      '--header',
      r'Authorization:${AUTH_HEADER}',
    ]);
    expect(server['env'], {'AUTH_HEADER': 'Bearer alm_K'});
  });

  testWidgets('커넥터: 주소·안내, REST 주소는 접고, 만든 직후 설정 복사', (t) async {
    final copied = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
      return null;
    });
    final b = _Fake();
    await t.pumpWidget(MaterialApp(
      home: AgentKeysScreen(
        backend: b,
        strings: _s,
        apiUrl: 'https://x/agent-api',
        connector: const AgentConnector(name: 'cod', url: 'https://ai.example/cod/mcp'),
        connectorStrings: _cs,
      ),
    ));
    await t.pumpAndSettle();
    expect(_sel('https://ai.example/cod/mcp'), findsOneWidget);
    expect(find.text('curl-label'), findsNothing);
    expect(_sel('https://x/agent-api'), findsNothing); // 고급 아래 접힘
    await t.tap(find.text('how'));
    await t.pumpAndSettle();
    expect(find.text('code step two'), findsOneWidget);
    expect(find.text('2.'), findsWidgets);
    expect(find.text('desk step one'), findsOneWidget);
    await t.tap(find.text('adv'));
    await t.pumpAndSettle();
    expect(_sel('https://x/agent-api'), findsOneWidget);

    await t.tap(find.text('new'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Claude');
    await t.pump();
    await t.tap(find.widgetWithText(TextButton, 'new'));
    await t.pumpAndSettle();
    expect(find.text('hint-copy'), findsOneWidget);
    await t.tap(find.text('copy-code'));
    await t.tap(find.text('copy-desk'));
    await t.pump();
    expect(copied.first, contains('Bearer cod_SECRET'));
    expect(copied.first, startsWith('claude mcp add --transport http cod '));
    expect(copied.last, contains('"AUTH_HEADER": "Bearer cod_SECRET"'));
  });
}

const _cs = AgentConnectorStrings(
  urlLabel: 'connector',
  howToTitle: 'how',
  codeTitle: 'code',
  codeSteps: 'code step one\ncode step two',
  desktopTitle: 'desk',
  desktopSteps: 'desk step one\ndesk step two',
  webNote: 'soon',
  copyCodeCommand: 'copy-code',
  copyDesktopConfig: 'copy-desk',
  copyHint: 'hint-copy',
  advancedTitle: 'adv',
);

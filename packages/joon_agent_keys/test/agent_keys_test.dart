import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joon_agent_keys/joon_agent_keys.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

/// 목록을 내려 [text]가 든 복사 칸을 찾고 그 칸의 복사 버튼을 누른다.
Future<void> _tapCopyOf(WidgetTester t, String text) async {
  await t.scrollUntilVisible(
    _sel(text),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await t.pumpAndSettle();
  await t.tap(
    find.descendant(
      of: find.ancestor(of: _sel(text), matching: find.byType(AgentCopyBox)),
      matching: find.byTooltip('copy'),
    ),
  );
}

Finder _sel(String s) =>
    find.byWidgetPredicate((w) => w is SelectableText && w.data == s);

Widget _app(AgentKeysBackend b) => MaterialApp(
  home: AgentKeysScreen(backend: b, strings: _s, apiUrl: 'https://x/agent-api'),
);

void main() {
  setUp(
    () => SharedPreferences.setMockInitialValues({agentGuideSeenKey: true}),
  );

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
    await t.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('revoke'),
      ),
    );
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
    const c = AgentConnector(
      name: 'almost',
      url: 'https://ai.example/almost/mcp',
    );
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
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData')
          copied.add((call.arguments as Map)['text'] as String);
        return null;
      },
    );
    final b = _Fake();
    await t.pumpWidget(
      MaterialApp(
        home: AgentKeysScreen(
          backend: b,
          strings: _s,
          apiUrl: 'https://x/agent-api',
          connector: const AgentConnector(
            name: 'cod',
            url: 'https://ai.example/cod/mcp',
          ),
          connectorStrings: _cs,
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(_sel('https://ai.example/cod/mcp'), findsOneWidget);
    expect(find.text('curl-label'), findsNothing);
    expect(_sel('https://x/agent-api'), findsNothing); // 고급 아래 접힘
    await t.tap(find.text('How to connect an AI'));
    await t.pumpAndSettle();
    // 기본은 Claude — 웹·앱 묶음과 Claude Code 묶음
    expect(find.text('Claude web and desktop app'), findsOneWidget);
    expect(find.text('Claude Code (terminal)'), findsOneWidget);
    expect(
      find.textContaining("'Approve connection'"),
      findsWidgets,
    ); // 승인 버튼 이름(없으면 내장 문구)
    expect(
      find.text('· The Claude Free plan allows one custom connector'),
      findsOneWidget,
    );
    expect(find.text('desk step one'), findsNothing); // 키 방식은 고급 아래
    await _tapCopyOf(
      t,
      'claude mcp add --transport http cod https://ai.example/cod/mcp',
    ); // OAuth용 Claude Code 명령
    await t.pump();
    expect(
      copied.last,
      'claude mcp add --transport http cod https://ai.example/cod/mcp',
    );
    // 칩으로 Muse 설명서 — 채팅에 보낼 문장을 복사
    await t.ensureVisible(find.byKey(const Key('agent-client-chip-muse')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('agent-client-chip-muse')));
    await t.pumpAndSettle();
    expect(find.text('Claude Code (terminal)'), findsNothing);
    expect(find.text('Send the request'), findsOneWidget);
    await _tapCopyOf(t, musePrompt('cod', 'https://ai.example/cod/mcp'));
    await t.pump();
    expect(copied.last, contains('URL: https://ai.example/cod/mcp'));
    expect(
      (await SharedPreferences.getInstance()).getString(agentClientKey),
      'muse',
    );
    await t.ensureVisible(find.text('adv'));
    await t.pumpAndSettle();
    await t.tap(find.text('adv'));
    await t.pumpAndSettle();
    expect(find.text('desk step one'), findsOneWidget);
    expect(_sel('https://x/agent-api'), findsOneWidget);
    copied.clear();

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

  Widget guideApp() => MaterialApp(
    home: AgentKeysScreen(
      backend: _Fake(),
      strings: _s,
      connector: const AgentConnector(
        name: 'cod',
        url: 'https://ai.example/cod/mcp',
      ),
      connectorStrings: _cs,
    ),
  );

  testWidgets('처음 들어오면 어떤 AI인지 묻고 그 설명서로, 도움말 버튼으로 다시', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.pumpWidget(guideApp());
    await t.pumpAndSettle();
    expect(find.text('Which AI do you want to connect?'), findsOneWidget);
    for (final c in AgentClient.values) {
      expect(find.byKey(Key('agent-client-${c.name}')), findsOneWidget);
    }
    await t.tap(find.byKey(const Key('agent-client-chatgpt')));
    await t.pumpAndSettle();
    expect(find.text('Open plugins'), findsOneWidget);
    expect(_sel('https://ai.example/cod/mcp'), findsOneWidget);
    await t.scrollUntilVisible(
      find.text('start'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(AgentClientGuidePage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await t.tap(find.text('start'));
    await t.pumpAndSettle();
    // 설명서에서 확인 → 고르는 화면까지 같이 닫힌다
    expect(find.text('Which AI do you want to connect?'), findsNothing);
    expect(find.text('Open plugins'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(agentGuideSeenKey), isTrue);
    expect(prefs.getString(agentClientKey), 'chatgpt');

    // 다시 들어오면 안 뜨고, 목록의 안내는 고른 AI(ChatGPT)를 먼저 보여 준다
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(guideApp());
    await t.pumpAndSettle();
    expect(find.text('Which AI do you want to connect?'), findsNothing);
    await t.tap(find.text('How to connect an AI'));
    await t.pumpAndSettle();
    expect(find.text('Open plugins'), findsOneWidget);

    await t.tap(find.byTooltip('show-guide'));
    await t.pumpAndSettle();
    expect(find.text('Which AI do you want to connect?'), findsOneWidget);
    await t.scrollUntilVisible(
      find.byKey(const Key('agent-guide-later')),
      200,
      scrollable: find
          .descendant(
            of: find.byType(AgentConnectorGuidePage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await t.tap(find.byKey(const Key('agent-guide-later')));
    await t.pumpAndSettle();
    expect(find.text('Which AI do you want to connect?'), findsNothing);
  });

  test('설명서 문구 — 5개 언어, 모든 AI, 승인 버튼 이름·커넥터가 들어간다', () {
    for (final lang in ['ko', 'en', 'es', 'ja', 'zh', 'fr']) {
      final t = AgentGuideText.forLanguage(lang);
      for (final c in AgentClient.values) {
        final g = t.guide(
          c,
          approve: 'APPROVE',
          name: 'cod',
          url: 'https://u/mcp',
        );
        expect(g.sections, isNotEmpty, reason: '$lang $c');
        final all = g.sections.expand((s) => s.steps);
        expect(
          all.any((s) => s.body.contains('APPROVE')),
          isTrue,
          reason: '$lang $c',
        );
      }
      final gem = t.guide(
        AgentClient.gemini,
        approve: 'A',
        name: 'cod',
        url: 'https://u/mcp',
      );
      expect(
        gem.sections.expand((s) => s.steps).map((s) => s.copy),
        contains('gemini mcp add -s user --transport http cod https://u/mcp'),
      );
    }
    expect(AgentGuideText.forLanguage('fr').howTo, 'How to connect an AI');
  });

  test('알려진 AI 주소·hint → 예외', () {
    expect(isKnownAgentHost('claude.ai'), isTrue);
    expect(isKnownAgentHost('127.0.0.1:33418'), isTrue);
    expect(isKnownAgentHost('api.chatgpt.com'), isTrue);
    expect(isKnownAgentHost('claude.ai.evil.example'), isFalse);
    expect(isKnownAgentHost('evilclaude.ai'), isFalse);
    expect(
      AgentApprovalException.fromHint('attempts')?.error,
      AgentApprovalError.attempts,
    );
    expect(AgentApprovalException.fromHint('x'), isNull);
    expect(
      AgentKey.fromJson({
        'id': 'a',
        'name': 'Claude',
        'scopes': ['read'],
        'created_at': '2026-12-12T00:00:00Z',
        'kind': 'oauth',
      }).oauth,
      isTrue,
    );
  });

  Widget approvalApp(_Approval a, {String? code}) => MaterialApp(
    home: AgentKeysScreen(
      backend: _Fake(),
      strings: _s,
      approval: a,
      approvalStrings: _as,
      initialApprovalCode: code,
    ),
  );

  testWidgets('연결 승인: 코드 → 요청 확인 → "내가 시작" 체크 뒤에만 승인, 쓰기 끄기', (t) async {
    final a = _Approval()
      ..request = const AgentRequest(
        clientName: 'Claude',
        redirectHost: 'claude.ai',
        scopes: ['read', 'write'],
      );
    await t.pumpWidget(approvalApp(a));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('agent-approve-button')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('agent-approval-code')), 'kq7m-4tz');
    await t.pump();
    expect(
      t
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'next'))
          .onPressed,
      isNull,
    ); // 7자리
    await t.enterText(
      find.byKey(const Key('agent-approval-code')),
      'kq7m-4tzp',
    );
    await t.pump();
    await t.tap(find.text('next'));
    await t.pumpAndSettle();
    expect(a.found, 'KQ7M4TZP');
    expect(find.text('Claude'), findsOneWidget);
    expect(find.text('claude.ai'), findsOneWidget);
    expect(find.byKey(const Key('agent-approval-warning')), findsNothing);
    final approve = find.widgetWithText(FilledButton, 'ok');
    expect(t.widget<FilledButton>(approve).onPressed, isNull);
    await t.tap(find.text('write')); // 쓰기 끄기
    await t.tap(find.byKey(const Key('agent-approval-mine')));
    await t.pumpAndSettle();
    await t.tap(approve);
    await t.pumpAndSettle();
    expect(a.approved, ('KQ7M4TZP', false));
    expect(find.text('approved!'), findsOneWidget);
  });

  testWidgets('모르는 주소면 경고, 거절·없는 코드·오답 한도 안내', (t) async {
    final a = _Approval()
      ..request = const AgentRequest(
        clientName: 'Claude',
        redirectHost: 'claude-ai.example',
        scopes: ['read'],
      );
    await t.pumpWidget(approvalApp(a, code: 'ABCD2345'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('agent-approval-warning')), findsOneWidget);
    expect(find.text('unknown claude-ai.example'), findsOneWidget);
    expect(find.text('write'), findsNothing); // 읽기만 요청
    await t.tap(find.text('no'));
    await t.pumpAndSettle();
    expect(a.denied, 'ABCD2345');
    expect(find.text('denied!'), findsOneWidget);

    a.request = null;
    await t.tap(find.byKey(const Key('agent-approve-button')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('agent-approval-code')), 'ABCD2345');
    await t.pump();
    await t.tap(find.text('next'));
    await t.pumpAndSettle();
    expect(find.text('nf'), findsOneWidget);

    a.error = const AgentApprovalException(AgentApprovalError.attempts);
    await t.tap(find.byKey(const Key('agent-approve-button')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('agent-approval-code')), 'ABCD2345');
    await t.pump();
    await t.tap(find.text('next'));
    await t.pumpAndSettle();
    expect(find.text('slow'), findsOneWidget);
  });
}

class _Approval implements AgentApprovalBackend {
  AgentRequest? request;
  Object? error;
  String? found;
  (String, bool)? approved;
  String? denied;

  @override
  Future<AgentRequest?> find(String code) async {
    if (error case final e?) throw e;
    found = code;
    return request;
  }

  @override
  Future<void> approve(String code, {required bool allowWrite}) async =>
      approved = (code, allowWrite);

  @override
  Future<void> deny(String code) async => denied = code;
}

final _as = AgentApprovalStrings(
  approveConnection: 'approve-conn',
  codeTitle: 'code-title',
  codeBody: 'code-body',
  codeLabel: 'code',
  next: 'next',
  notFound: 'nf',
  tooManyAttempts: 'slow',
  requestTitle: 'connect?',
  requestBody: 'body',
  clientLabel: 'AI',
  redirectLabel: 'to',
  unknownHost: (h) => 'unknown $h',
  confirmMine: 'mine',
  approve: 'ok',
  deny: 'no',
  approved: 'approved!',
  denied: 'denied!',
  accountNotSupported: 'acct',
);

const _cs = AgentConnectorStrings(
  urlLabel: 'connector',
  desktopTitle: 'desk',
  desktopSteps: 'desk step one\ndesk step two',
  copyCodeCommand: 'copy-code',
  copyDesktopConfig: 'copy-desk',
  copyHint: 'hint-copy',
  advancedTitle: 'adv',
  guideDone: 'start',
  guideShow: 'show-guide',
);

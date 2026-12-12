// OAuth 연결 승인(v1.5.0) — AI의 승인 페이지에 뜬 8자리 코드를 앱에서 입력해 연결을 허락한다.
// 서버 = joon_app_kit/deno/agent_oauth.sql(RPC get_agent_request·approve_agent_request·deny_agent_request).
// 설계: "AI 커넥터 설계 — MCP + OAuth (v2)" 앱 승인 흐름·보안(코드 피싱).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 대기 중인 연결 요청 — AI 이름은 누구나 정할 수 있는 값이라 [redirectHost]를 함께 보여 준다.
class AgentRequest {
  const AgentRequest({
    required this.clientName,
    required this.redirectHost,
    required this.scopes,
  });

  /// RPC get_agent_request 행(client_name, redirect_host, scopes, expires_at).
  factory AgentRequest.fromJson(Map<String, dynamic> j) => AgentRequest(
    clientName: j['client_name'] as String,
    redirectHost: (j['redirect_host'] as String?) ?? '',
    scopes: (j['scopes'] as List).cast<String>(),
  );

  final String clientName;
  final String redirectHost;
  final List<String> scopes;

  bool get wantsWrite => scopes.contains('write');
  bool get knownHost => isKnownAgentHost(redirectHost);
}

/// 알려진 AI 서비스(승인 화면에서 경고를 띄우지 않는 곳). 루프백은 Claude Code 같은 내 컴퓨터의 CLI.
const knownAgentHosts = [
  'claude.ai',
  'claude.com',
  'chatgpt.com',
  'openai.com',
  'gemini.google.com',
  'localhost',
  '127.0.0.1',
];

bool isKnownAgentHost(String host) {
  final h = host.toLowerCase().replaceFirst(RegExp(r':\d+$'), '');
  return knownAgentHosts.any((k) => h == k || h.endsWith('.$k'));
}

enum AgentApprovalError {
  /// 코드를 10분에 5번 넘게 틀렸다(hint 'attempts').
  attempts,

  /// 이미 처리됐거나 만료된 요청(hint 'not_found').
  notFound,

  /// 이 계정으로는 연결할 수 없다 — 예: Supabase 이메일 없는 계정(hint 'account').
  account,

  /// 살아 있는 연결·키가 10개(hint 'limit').
  limit,
}

class AgentApprovalException implements Exception {
  const AgentApprovalException(this.error);

  /// 서버 오류의 hint → 예외. 모르는 hint면 null(화면은 일반 실패로 안내).
  static AgentApprovalException? fromHint(String? hint) => switch (hint) {
    'attempts' => const AgentApprovalException(AgentApprovalError.attempts),
    'not_found' => const AgentApprovalException(AgentApprovalError.notFound),
    'account' => const AgentApprovalException(AgentApprovalError.account),
    'limit' => const AgentApprovalException(AgentApprovalError.limit),
    _ => null,
  };

  final AgentApprovalError error;
}

/// 앱 백엔드 연결. 실패는 예외로 — [AgentApprovalException] 또는 그 밖(일반 실패).
abstract class AgentApprovalBackend {
  /// 코드(대시·대소문자 무시)로 대기 중 요청. 없거나 만료면 null.
  Future<AgentRequest?> find(String code);

  Future<void> approve(String code, {required bool allowWrite});

  Future<void> deny(String code);
}

class AgentApprovalStrings {
  const AgentApprovalStrings({
    required this.approveConnection,
    required this.codeTitle,
    required this.codeBody,
    required this.codeLabel,
    required this.next,
    required this.notFound,
    required this.tooManyAttempts,
    required this.requestTitle,
    required this.requestBody,
    required this.clientLabel,
    required this.redirectLabel,
    required this.unknownHost,
    required this.confirmMine,
    required this.approve,
    required this.deny,
    required this.approved,
    required this.denied,
    required this.accountNotSupported,
  });

  /// 버튼 — 예: "연결 승인"
  final String approveConnection;
  final String codeTitle;

  /// AI 화면에 보이는 8자리 코드를 넣으라는 안내.
  final String codeBody;
  final String codeLabel;
  final String next;
  final String notFound;
  final String tooManyAttempts;

  /// 예: "이 AI를 연결할까요?"
  final String requestTitle;

  /// 승인하면 무엇이 되는지 한 문장.
  final String requestBody;
  final String clientLabel;
  final String redirectLabel;

  /// 알려지지 않은 주소 경고 — 주소가 들어간다.
  final String Function(String host) unknownHost;
  final String confirmMine;
  final String approve;
  final String deny;
  final String approved;
  final String denied;
  final String accountNotSupported;
}

/// 코드 입력 → 요청 확인 → 승인·거절. 결과 문구를 돌려준다(null = 취소).
/// [allowWrite]·[allowWriteHint]·[cancel]·[limitReached]·[failed]는 키 화면 문구를 같이 쓴다.
Future<String?> runAgentApproval(
  BuildContext context, {
  required AgentApprovalBackend backend,
  required AgentApprovalStrings strings,
  required String allowWrite,
  required String allowWriteHint,
  required String cancel,
  required String limitReached,
  required String failed,
  String? initialCode,
}) async {
  final s = strings;
  String messageFor(Object e) => switch (e) {
    AgentApprovalException(error: AgentApprovalError.attempts) =>
      s.tooManyAttempts,
    AgentApprovalException(error: AgentApprovalError.notFound) => s.notFound,
    AgentApprovalException(error: AgentApprovalError.account) =>
      s.accountNotSupported,
    AgentApprovalException(error: AgentApprovalError.limit) => limitReached,
    _ => failed,
  };

  final code =
      initialCode ??
      await showDialog<String>(
        context: context,
        builder: (_) => _CodeDialog(strings: s, cancel: cancel),
      );
  if (code == null || !context.mounted) return null;

  final AgentRequest? req;
  try {
    req = await backend.find(code);
  } catch (e) {
    return messageFor(e);
  }
  if (req == null) return s.notFound;
  if (!context.mounted) return null;

  final decision = await showDialog<(bool, bool)>(
    context: context,
    builder: (_) => _ApproveDialog(
      strings: s,
      request: req!,
      allowWrite: allowWrite,
      allowWriteHint: allowWriteHint,
    ),
  );
  if (decision == null) return null;
  try {
    if (decision.$1) {
      await backend.approve(code, allowWrite: decision.$2);
      return s.approved;
    }
    await backend.deny(code);
    return s.denied;
  } catch (e) {
    return messageFor(e);
  }
}

/// 8자리 코드 — 대문자로, 4자리 뒤 대시는 보기용(서버는 무시한다).
class _CodeDialog extends StatefulWidget {
  const _CodeDialog({required this.strings, required this.cancel});

  final AgentApprovalStrings strings;
  final String cancel;

  @override
  State<_CodeDialog> createState() => _CodeDialogState();
}

class _CodeDialogState extends State<_CodeDialog> {
  final _ctrl = TextEditingController();

  String get _clean =>
      _ctrl.text.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (_clean.length == 8) Navigator.pop(context, _clean);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    return AlertDialog(
      title: Text(s.codeTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(s.codeBody),
          const SizedBox(height: 16),
          TextField(
            key: const Key('agent-approval-code'),
            controller: _ctrl,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            autocorrect: false,
            enableSuggestions: false,
            maxLength: 9,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9-]')),
            ],
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 22,
              letterSpacing: 2,
            ),
            decoration: InputDecoration(
              labelText: s.codeLabel,
              hintText: 'XXXX-XXXX',
              counterText: '',
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(widget.cancel),
        ),
        FilledButton(
          onPressed: _clean.length == 8 ? _submit : null,
          child: Text(s.next),
        ),
      ],
    );
  }
}

/// 승인 화면 — AI 이름·돌아갈 주소·권한, 모르는 주소면 경고, "내가 시작한 연결" 확인 뒤에만 승인.
class _ApproveDialog extends StatefulWidget {
  const _ApproveDialog({
    required this.strings,
    required this.request,
    required this.allowWrite,
    required this.allowWriteHint,
  });

  final AgentApprovalStrings strings;
  final AgentRequest request;
  final String allowWrite;
  final String allowWriteHint;

  @override
  State<_ApproveDialog> createState() => _ApproveDialogState();
}

class _ApproveDialogState extends State<_ApproveDialog> {
  late bool _write = widget.request.wantsWrite;
  bool _mine = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    final r = widget.request;
    final theme = Theme.of(context);
    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelMedium),
          Text(
            value,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
    return AlertDialog(
      title: Text(s.requestTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.requestBody),
            const SizedBox(height: 16),
            row(s.clientLabel, r.clientName),
            row(s.redirectLabel, r.redirectHost),
            if (!r.knownHost)
              Container(
                key: const Key('agent-approval-warning'),
                margin: const EdgeInsets.only(top: 4, bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      color: theme.colorScheme.onErrorContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        s.unknownHost(r.redirectHost),
                        style: TextStyle(
                          color: theme.colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (r.wantsWrite)
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: _write,
                onChanged: (v) => setState(() => _write = v),
                title: Text(widget.allowWrite),
                subtitle: Text(widget.allowWriteHint),
              ),
            CheckboxListTile(
              key: const Key('agent-approval-mine'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _mine,
              onChanged: (v) => setState(() => _mine = v ?? false),
              title: Text(s.confirmMine),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, (false, false)),
          style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
          child: Text(s.deny),
        ),
        FilledButton(
          onPressed: _mine
              ? () => Navigator.pop(context, (true, _write))
              : null,
          child: Text(s.approve),
        ),
      ],
    );
  }
}

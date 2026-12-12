// 앱마다 다른 건 AgentKeysBackend(서버), AgentKeysStrings(문구), apiUrl, bodyBuilder뿐. 색은 Theme에서만 가져온다.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'agent_approval.dart';
import 'agent_connector.dart';
import 'agent_clients.dart';
import 'agent_key.dart';

/// 연결 안내 화면을 이미 봤는지 — SharedPreferences 키.
const agentGuideSeenKey = 'joon_agent_keys.guide_seen';

/// 연결 안내에서 고른 AI(AgentClient.name) — 다음에 들어와도 그 AI 설명서를 먼저 보여 준다.
const agentClientKey = 'joon_agent_keys.client';

class AgentKeysStrings {
  const AgentKeysStrings({
    required this.title,
    required this.intro,
    required this.apiUrlLabel,
    required this.empty,
    required this.create,
    required this.nameLabel,
    required this.nameHint,
    required this.allowWrite,
    required this.allowWriteHint,
    required this.readOnly,
    required this.readWrite,
    required this.createdTitle,
    required this.createdBody,
    required this.copy,
    required this.copied,
    required this.done,
    required this.revoke,
    required this.revokeConfirmTitle,
    required this.revokeConfirmBody,
    required this.cancel,
    required this.revoked,
    required this.lastUsed,
    required this.neverUsed,
    required this.loadFailed,
    required this.retry,
    required this.limitReached,
    required this.failed,
  });

  /// 화면 제목 — 예: "AI 연결"
  final String title;

  /// 무엇을 하는 화면인지 한두 문장 — 키를 가진 AI가 내 기록을 읽고 쓸 수 있다는 것.
  final String intro;
  final String apiUrlLabel;
  final String empty;
  final String create;
  final String nameLabel;
  final String nameHint;
  final String allowWrite;
  final String allowWriteHint;
  final String readOnly;
  final String readWrite;
  final String createdTitle;

  /// 키는 지금만 볼 수 있다는 경고.
  final String createdBody;
  final String copy;
  final String copied;
  final String done;
  final String revoke;
  final String revokeConfirmTitle;

  /// 키 이름 → "…를 쓰는 AI는 더 이상 접근할 수 없어요" 류.
  final String Function(String name) revokeConfirmBody;
  final String cancel;
  final String revoked;

  /// 날짜 문자열(이미 현지화됨) → "마지막 사용 …".
  final String Function(String date) lastUsed;
  final String neverUsed;
  final String loadFailed;
  final String retry;
  final String limitReached;
  final String failed;
}

class AgentKeysScreen extends StatefulWidget {
  const AgentKeysScreen({
    super.key,
    required this.backend,
    required this.strings,
    this.apiUrl,
    this.connector,
    this.connectorStrings,
    this.approval,
    this.approvalStrings,
    this.initialApprovalCode,
    this.bodyBuilder,
  }) : assert(
         (connector == null) == (connectorStrings == null),
         'connector와 connectorStrings는 같이 넘긴다',
       ),
       assert(
         (approval == null) == (approvalStrings == null),
         'approval과 approvalStrings는 같이 넘긴다',
       );

  final AgentKeysBackend backend;
  final AgentKeysStrings strings;

  /// v1 REST 함수 주소. null이면 보여 주지 않는다. [connector]가 있으면 "고급" 아래로 접는다.
  final String? apiUrl;

  /// 원격 MCP 커넥터(v1.4.0). 있으면 커넥터 주소·연결 안내·키가 들어간 설정 복사 버튼을 보여 준다.
  final AgentConnector? connector;
  final AgentConnectorStrings? connectorStrings;

  /// OAuth 연결 승인(v1.5.0). 있으면 "연결 승인" 버튼 — AI 승인 페이지의 코드를 넣어 연결을 허락한다.
  final AgentApprovalBackend? approval;
  final AgentApprovalStrings? approvalStrings;

  /// 딥링크로 들어온 승인 코드 — 화면이 열리면 바로 승인 흐름을 시작한다.
  final String? initialApprovalCode;

  /// 본문을 감싼다 — 예: 태블릿에서 폭을 제한하는 앱 공용 위젯.
  final Widget Function(Widget body)? bodyBuilder;

  @override
  State<AgentKeysScreen> createState() => _AgentKeysScreenState();
}

class _AgentKeysScreenState extends State<AgentKeysScreen> {
  late Future<List<AgentKey>> _keys = widget.backend.list();
  bool _busy = false;

  /// 연결 안내에서 고른 AI — 기기에 기억한다(기본 Claude).
  AgentClient _client = AgentClient.claude;

  AgentKeysStrings get s => widget.strings;

  @override
  void initState() {
    super.initState();
    if (widget.approval != null && widget.initialApprovalCode != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _approve(widget.initialApprovalCode),
      );
    } else if (widget.connector != null) {
      _showGuideOnce();
    }
  }

  /// 처음 들어오면 연결 안내 화면을 한 번 띄운다(기기에 한 번 — 앱마다 저장소가 따로라 앱별로 한 번).
  /// 전에 고른 AI도 여기서 읽어 칩에 반영한다.
  Future<void> _showGuideOnce() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = AgentClient.byName(prefs.getString(agentClientKey));
    if (saved != null && mounted) setState(() => _client = saved);
    if (prefs.getBool(agentGuideSeenKey) ?? false) return;
    await prefs.setBool(agentGuideSeenKey, true);
    if (mounted) await _showGuide();
  }

  Future<void> _selectClient(AgentClient c) async {
    setState(() => _client = c);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(agentClientKey, c.name);
  }

  AgentGuideContext _guideContext(void Function(String) onCopy) =>
      AgentGuideContext(
        connector: widget.connector!,
        approveLabel: widget.approvalStrings?.approveConnection,
        copyLabel: s.copy,
        onCopy: onCopy,
      );

  Future<void> _showGuide() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => ScaffoldMessenger(
        child: Builder(
          builder: (ctx) => AgentConnectorGuidePage(
            guide: _guideContext((text) async {
              await Clipboard.setData(ClipboardData(text: text));
              if (!ctx.mounted) return;
              ScaffoldMessenger.of(ctx)
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(content: Text(s.copied)));
            }),
            strings: widget.connectorStrings!,
            selected: _client,
            onSelect: _selectClient,
          ),
        ),
      ),
    ),
  );

  // 대화상자가 모달이라 _busy(버튼의 스피너)는 켜지 않는다
  Future<void> _approve([String? code]) async {
    final msg = await runAgentApproval(
      context,
      backend: widget.approval!,
      strings: widget.approvalStrings!,
      allowWrite: s.allowWrite,
      allowWriteHint: s.allowWriteHint,
      cancel: s.cancel,
      limitReached: s.limitReached,
      failed: s.failed,
      initialCode: code,
    );
    if (!mounted || msg == null) return;
    _say(msg);
    _reload();
  }

  void _reload() => setState(() {
    _keys = widget.backend.list();
  });

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) _say(s.copied);
  }

  Future<void> _create() async {
    final input = await showDialog<(String, bool)>(
      context: context,
      builder: (_) => _CreateDialog(strings: s),
    );
    if (input == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final created = await widget.backend.create(input.$1, [
        'read',
        if (input.$2) 'write',
      ]);
      if (!mounted) return;
      setState(() => _busy = false);
      _reload();
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _CreatedDialog(
          strings: s,
          keyText: created.key,
          apiUrl: widget.connector == null ? widget.apiUrl : null,
          connector: widget.connector,
          connectorStrings: widget.connectorStrings,
          onCopy: _copy,
        ),
      );
    } on AgentKeyLimitException {
      if (mounted) _say(s.limitReached);
    } catch (_) {
      if (mounted) _say(s.failed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revoke(AgentKey k) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.revokeConfirmTitle),
        content: Text(s.revokeConfirmBody(k.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: Text(s.revoke),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.backend.revoke(k.id);
      if (mounted) _reload();
    } catch (_) {
      if (mounted) _say(s.failed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final body = FutureBuilder<List<AgentKey>>(
      future: _keys,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator.adaptive());
        }
        if (snap.hasError) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(s.loadFailed, textAlign: TextAlign.center),
                const SizedBox(height: 12),
                OutlinedButton(onPressed: _reload, child: Text(s.retry)),
              ],
            ),
          );
        }
        final keys = [...snap.data!]
          ..sort((a, b) {
            if (a.active != b.active) return a.active ? -1 : 1;
            return b.createdAt.compareTo(a.createdAt);
          });
        return RefreshIndicator(
          onRefresh: () async {
            _reload();
            await _keys.catchError((_) => <AgentKey>[]);
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
            children: [
              Text(s.intro, style: Theme.of(context).textTheme.bodyMedium),
              if (widget.approvalStrings case final a?) ...[
                const SizedBox(height: 16),
                FilledButton.tonalIcon(
                  key: const Key('agent-approve-button'),
                  onPressed: _busy ? null : _approve,
                  icon: const Icon(Icons.verified_user_outlined),
                  label: Text(a.approveConnection),
                ),
              ],
              if (widget.connector case final c?) ...[
                const SizedBox(height: 16),
                _ApiUrl(
                  label: widget.connectorStrings!.urlLabel,
                  url: c.url,
                  copyLabel: s.copy,
                  onCopy: _copy,
                ),
                const SizedBox(height: 4),
                AgentConnectorGuide(
                  guide: _guideContext(_copy),
                  selected: _client,
                  onSelect: _selectClient,
                ),
                Theme(
                  data: Theme.of(
                    context,
                  ).copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    leading: const Icon(Icons.code_rounded),
                    title: Text(
                      widget.connectorStrings!.advancedTitle,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AgentSteps(
                        title: widget.connectorStrings!.desktopTitle,
                        steps: widget.connectorStrings!.desktopSteps,
                      ),
                      if (widget.apiUrl != null) ...[
                        const SizedBox(height: 12),
                        _ApiUrl(
                          label: s.apiUrlLabel,
                          url: widget.apiUrl!,
                          copyLabel: s.copy,
                          onCopy: _copy,
                        ),
                      ],
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
              ] else if (widget.apiUrl != null) ...[
                const SizedBox(height: 16),
                _ApiUrl(
                  label: s.apiUrlLabel,
                  url: widget.apiUrl!,
                  copyLabel: s.copy,
                  onCopy: _copy,
                ),
              ],
              const SizedBox(height: 16),
              const Divider(height: 1),
              if (keys.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Text(s.empty, textAlign: TextAlign.center),
                )
              else
                for (final k in keys)
                  _KeyTile(
                    agentKey: k,
                    strings: s,
                    onRevoke: _busy ? null : () => _revoke(k),
                  ),
            ],
          ),
        );
      },
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(s.title),
        actions: [
          if (widget.connectorStrings case final cs?)
            IconButton(
              key: const Key('agent-guide-button'),
              tooltip: cs.guideShow,
              icon: const Icon(Icons.help_outline_rounded),
              onPressed: _showGuide,
            ),
        ],
      ),
      body: widget.bodyBuilder?.call(body) ?? body,
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : _create,
        icon: _busy
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator.adaptive(strokeWidth: 2),
              )
            : const Icon(Icons.add),
        label: Text(s.create),
      ),
    );
  }
}

class _ApiUrl extends StatelessWidget {
  const _ApiUrl({
    required this.label,
    required this.url,
    required this.copyLabel,
    required this.onCopy,
  });

  final String label;
  final String url;
  final String copyLabel;
  final void Function(String) onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: theme.textTheme.labelMedium),
                const SizedBox(height: 2),
                SelectableText(
                  url,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: copyLabel,
            icon: const Icon(Icons.copy_rounded),
            onPressed: () => onCopy(url),
          ),
        ],
      ),
    );
  }
}

class _KeyTile extends StatelessWidget {
  const _KeyTile({
    required this.agentKey,
    required this.strings,
    required this.onRevoke,
  });

  final AgentKey agentKey;
  final AgentKeysStrings strings;
  final VoidCallback? onRevoke;

  @override
  Widget build(BuildContext context) {
    final k = agentKey;
    final theme = Theme.of(context);
    final loc = MaterialLocalizations.of(context);
    final scope = k.canWrite ? strings.readWrite : strings.readOnly;
    final used = k.lastUsedAt == null
        ? strings.neverUsed
        : strings.lastUsed(loc.formatMediumDate(k.lastUsedAt!.toLocal()));
    final tile = ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        k.oauth
            ? (k.active ? Icons.link_rounded : Icons.link_off_rounded)
            : (k.active ? Icons.key_rounded : Icons.key_off_rounded),
      ),
      title: Text(k.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        k.active ? '$scope · $used' : '$scope · ${strings.revoked}',
      ),
      trailing: k.active
          ? TextButton(
              onPressed: onRevoke,
              style: TextButton.styleFrom(
                foregroundColor: theme.colorScheme.error,
              ),
              child: Text(strings.revoke),
            )
          : null,
    );
    return k.active ? tile : Opacity(opacity: 0.5, child: tile);
  }
}

class _CreateDialog extends StatefulWidget {
  const _CreateDialog({required this.strings});

  final AgentKeysStrings strings;

  @override
  State<_CreateDialog> createState() => _CreateDialogState();
}

class _CreateDialogState extends State<_CreateDialog> {
  final _name = TextEditingController();
  bool _write = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    Navigator.pop(context, (name, _write));
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    return AlertDialog(
      title: Text(s.create),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            maxLength: 40,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: s.nameLabel,
              hintText: s.nameHint,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit(),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: _write,
            onChanged: (v) => setState(() => _write = v),
            title: Text(s.allowWrite),
            subtitle: Text(s.allowWriteHint),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        TextButton(
          onPressed: _name.text.trim().isEmpty ? null : _submit,
          child: Text(s.create),
        ),
      ],
    );
  }
}

class _CreatedDialog extends StatelessWidget {
  const _CreatedDialog({
    required this.strings,
    required this.keyText,
    required this.apiUrl,
    required this.connector,
    required this.connectorStrings,
    required this.onCopy,
  });

  final AgentKeysStrings strings;
  final String keyText;
  final String? apiUrl;
  final AgentConnector? connector;
  final AgentConnectorStrings? connectorStrings;
  final void Function(String) onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(strings.createdTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(strings.createdBody),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(
                keyText,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                ),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                onPressed: () => onCopy(keyText),
                icon: const Icon(Icons.copy_rounded),
                label: Text(strings.copy),
              ),
            ),
            if (connector case final c?) ...[
              const SizedBox(height: 16),
              Text(connectorStrings!.copyHint),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => onCopy(c.claudeCodeCommand(keyText)),
                  icon: const Icon(Icons.terminal_rounded),
                  label: Text(connectorStrings!.copyCodeCommand),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => onCopy(c.claudeDesktopConfig(keyText)),
                  icon: const Icon(Icons.desktop_windows_rounded),
                  label: Text(connectorStrings!.copyDesktopConfig),
                ),
              ),
            ],
            if (apiUrl != null) ...[
              const SizedBox(height: 12),
              Text(strings.apiUrlLabel, style: theme.textTheme.labelMedium),
              SelectableText(
                apiUrl!,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(strings.done),
        ),
      ],
    );
  }
}

// AI 연결 안내 — 원격 MCP 커넥터 주소와 연결 방법.
// v1.6.0: OAuth(2단계)가 기본 — AI에 주소만 넣고 승인 페이지의 코드를 앱 "연결 승인"에 입력한다.
// 키 방식(Claude Code 헤더, 데스크톱 mcp-remote)은 "고급"으로 내렸다.
// v1.7.0: AI별 설명서(Claude·ChatGPT·Gemini·Muse) — 처음 들어오면 어떤 AI인지 묻고([AgentConnectorGuidePage]) 그 설명서로 안내한다.
import 'package:flutter/material.dart';

import 'agent_clients.dart';

/// 앱의 원격 MCP 커넥터.
class AgentConnector {
  const AgentConnector({required this.name, required this.url});

  /// MCP 서버 이름 — Claude에 보이는 이름. 영문 소문자·숫자·하이픈(예: "almost", "color-of-days").
  final String name;

  /// 커넥터 주소 — 예: https://ai.joon.is-a.dev/almost/mcp
  final String url;

  /// Claude Code(터미널)에 OAuth로 붙이는 명령 — 키 없음. 추가한 뒤 /mcp에서 인증한다.
  String get claudeCodeOAuthCommand =>
      'claude mcp add --transport http $name $url';

  /// Claude Code(터미널)에 키로 붙이는 명령. 키가 들어간다.
  String claudeCodeCommand(String key) =>
      '$claudeCodeOAuthCommand --header "Authorization: Bearer $key"';

  /// Claude 데스크톱 앱 claude_desktop_config.json 내용. 키가 들어간다.
  /// Windows의 Claude 데스크톱은 args 안의 공백을 이스케이프하지 않아서, 공백은 env 값으로 옮긴다(mcp-remote README).
  String claudeDesktopConfig(String key) =>
      '''{
  "mcpServers": {
    "$name": {
      "command": "npx",
      "args": [
        "-y",
        "mcp-remote",
        "$url",
        "--header",
        "Authorization:\${AUTH_HEADER}"
      ],
      "env": {
        "AUTH_HEADER": "Bearer $key"
      }
    }
  }
}''';
}

/// 연결 안내 문구 중 앱이 주는 것 — AI별 설명서 문장은 [AgentGuideText](패키지 내장, v1.7.0).
class AgentConnectorStrings {
  const AgentConnectorStrings({
    required this.urlLabel,
    required this.desktopTitle,
    required this.desktopSteps,
    required this.copyCodeCommand,
    required this.copyDesktopConfig,
    required this.copyHint,
    required this.advancedTitle,
    required this.guideDone,
    required this.guideShow,
  });

  /// 예: "커넥터 주소"
  final String urlLabel;

  /// 고급 — 키로 연결(데스크톱 mcp-remote 등). 예: "API 키로 연결". Steps는 줄마다 한 단계.
  final String desktopTitle;
  final String desktopSteps;

  /// 키를 만든 직후 창의 버튼 — 예: "Claude Code 명령 복사"
  final String copyCodeCommand;

  /// 예: "데스크톱 앱 설정 복사"
  final String copyDesktopConfig;

  /// 키를 만든 직후 창 — 아래 버튼으로 키가 들어간 설정을 바로 복사할 수 있다는 한 줄.
  final String copyHint;

  /// 접어 둔 키 방식·REST 주소 묶음 제목 — 예: "고급: API 키로 연결"
  final String advancedTitle;

  /// AI별 설명서 맨 아래 버튼 — 예: "확인했어요"
  final String guideDone;

  /// 앱바 도움말 버튼 — 예: "연결 방법 보기"
  final String guideShow;
}

/// AI 설명서를 화면에 그릴 때 필요한 것 — 커넥터, 승인 버튼 이름, 복사.
class AgentGuideContext {
  const AgentGuideContext({
    required this.connector,
    required this.approveLabel,
    required this.copyLabel,
    required this.onCopy,
  });

  final AgentConnector connector;

  /// 이 앱의 "연결 승인" 버튼 이름 — 설명서 문장에 그대로 들어간다. null이면 내장 문구.
  final String? approveLabel;
  final String copyLabel;
  final void Function(String) onCopy;

  AgentClientGuide guideFor(AgentGuideText t, AgentClient c) => t.guide(
    c,
    approve: approveLabel ?? t.approveFallback,
    name: connector.name,
    url: connector.url,
  );
}

/// 목록 화면의 연결 안내 — 접었다 펼치고, 펼치면 AI를 칩으로 골라 그 설명서를 본다.
class AgentConnectorGuide extends StatelessWidget {
  const AgentConnectorGuide({
    super.key,
    required this.guide,
    required this.selected,
    required this.onSelect,
  });

  final AgentGuideContext guide;
  final AgentClient selected;
  final ValueChanged<AgentClient> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = AgentGuideText.of(context);
    return Theme(
      data: theme.copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        key: const PageStorageKey('agent_connector_guide'),
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 8),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        leading: const Icon(Icons.help_outline_rounded),
        title: Text(t.howTo, style: theme.textTheme.titleSmall),
        children: [
          AgentClientChips(selected: selected, onSelect: onSelect),
          const SizedBox(height: 16),
          AgentClientGuideBody(
            key: ValueKey('agent-guide-body-${selected.name}'),
            guide: guide.guideFor(t, selected),
            setup: guide,
            commonTips: t.tips,
          ),
        ],
      ),
    );
  }
}

/// AI 고르는 칩 — 좁은 화면에서는 줄을 바꾼다.
class AgentClientChips extends StatelessWidget {
  const AgentClientChips({
    super.key,
    required this.selected,
    required this.onSelect,
  });

  final AgentClient selected;
  final ValueChanged<AgentClient> onSelect;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final c in AgentClient.values)
        ChoiceChip(
          key: Key('agent-client-chip-${c.name}'),
          label: Text(c.label),
          selected: c == selected,
          onSelected: (_) => onSelect(c),
        ),
    ],
  );
}

/// AI 하나의 설명서 본문 — 묶음 제목, 번호 단계(복사 칸 포함), 주의점.
class AgentClientGuideBody extends StatelessWidget {
  const AgentClientGuideBody({
    super.key,
    required this.guide,
    required this.setup,
    required this.commonTips,
  });

  final AgentClientGuide guide;
  final AgentGuideContext setup;
  final List<String> commonTips;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final multi = guide.sections.length > 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (si, section) in guide.sections.indexed) ...[
          if (si > 0) const SizedBox(height: 12),
          if (multi) ...[
            Text(section.title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
          ],
          for (final (i, step) in section.steps.indexed)
            _GuideStep(
              index: i + 1,
              title: step.title,
              body: step.body,
              copy: step.copy,
              copyLabel: setup.copyLabel,
              onCopy: setup.onCopy,
              last: i == section.steps.length - 1,
            ),
        ],
        const SizedBox(height: 8),
        AgentTips(tips: [...guide.tips, ...commonTips].join('\n')),
      ],
    );
  }
}

/// 처음 들어왔을 때 한 번(그 뒤로는 앱바 도움말 버튼으로) 보여 주는 화면 — 어떤 AI에 연결할지 묻는다.
/// 고르면 그 AI의 설명서([AgentClientGuidePage])로 넘어가고, 설명서에서 확인을 누르면 둘 다 닫힌다.
class AgentConnectorGuidePage extends StatelessWidget {
  const AgentConnectorGuidePage({
    super.key,
    required this.guide,
    required this.strings,
    required this.onSelect,
    this.selected,
  });

  final AgentGuideContext guide;
  final AgentConnectorStrings strings;

  /// 고른 AI — 목록 화면의 칩도 같이 바꾸고 기억한다.
  final ValueChanged<AgentClient> onSelect;

  /// 전에 고른 AI — 표시만 한다.
  final AgentClient? selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final t = AgentGuideText.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(t.howTo)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            Text(t.pickTitle, style: theme.textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text(t.pickIntro, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 20),
            for (final c in AgentClient.values)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Card(
                  margin: EdgeInsets.zero,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(
                      color: c == selected ? cs.primary : cs.outlineVariant,
                      width: c == selected ? 1.5 : 1,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    key: Key('agent-client-${c.name}'),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    title: Text(c.label, style: theme.textTheme.titleMedium),
                    subtitle: Text(guide.guideFor(t, c).subtitle),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () async {
                      onSelect(c);
                      final done = await Navigator.of(context).push<bool>(
                        MaterialPageRoute(
                          builder: (_) => AgentClientGuidePage(
                            client: c,
                            guide: guide,
                            strings: strings,
                          ),
                        ),
                      );
                      if (done == true && context.mounted) {
                        Navigator.of(context).pop();
                      }
                    },
                  ),
                ),
              ),
            const SizedBox(height: 4),
            TextButton(
              key: const Key('agent-guide-later'),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(t.later),
            ),
          ],
        ),
      ),
    );
  }
}

/// AI 하나의 설명서 화면 — 커넥터 주소, 단계, 주의점, 확인 버튼(누르면 pop(true)).
class AgentClientGuidePage extends StatelessWidget {
  const AgentClientGuidePage({
    super.key,
    required this.client,
    required this.guide,
    required this.strings,
  });

  final AgentClient client;
  final AgentGuideContext guide;
  final AgentConnectorStrings strings;

  @override
  Widget build(BuildContext context) {
    final t = AgentGuideText.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(client.label)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            AgentCopyBox(
              label: strings.urlLabel,
              text: guide.connector.url,
              copyLabel: guide.copyLabel,
              onCopy: guide.onCopy,
            ),
            const SizedBox(height: 20),
            AgentClientGuideBody(
              guide: guide.guideFor(t, client),
              setup: guide,
              commonTips: t.tips,
            ),
            const SizedBox(height: 24),
            FilledButton(
              key: const Key('agent-guide-done'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(strings.guideDone),
            ),
          ],
        ),
      ),
    );
  }
}

class _GuideStep extends StatelessWidget {
  const _GuideStep({
    required this.index,
    required this.title,
    required this.body,
    required this.last,
    this.copy,
    this.copyLabel = '',
    this.onCopy,
  });

  final int index;
  final String title;
  final String body;
  final bool last;
  final String? copy;
  final String copyLabel;
  final void Function(String)? onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            children: [
              // 앱마다 테마 색 조합이 달라서(예: 검은 primaryContainer) 테두리만 그리고 글자는 onSurface.
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: cs.onSurface, width: 1.5),
                ),
                child: Text(
                  '$index',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: cs.onSurface,
                  ),
                ),
              ),
              if (!last)
                Expanded(
                  child: Container(
                    width: 2,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    color: cs.outlineVariant,
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3, bottom: 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleSmall),
                  if (body.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      body,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (copy case final text?) ...[
                    const SizedBox(height: 8),
                    AgentCopyBox(
                      text: text,
                      copyLabel: copyLabel,
                      onCopy: onCopy ?? (_) {},
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

List<String> _lines(String s) =>
    s.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();

/// 번호 붙은 단계 목록.
class AgentSteps extends StatelessWidget {
  const AgentSteps({super.key, required this.title, required this.steps});

  final String title;
  final String steps;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lines = _lines(steps);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.labelLarge),
        const SizedBox(height: 6),
        for (var i = 0; i < lines.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 22,
                  child: Text('${i + 1}.', style: theme.textTheme.bodyMedium),
                ),
                Expanded(
                  child: Text(lines[i], style: theme.textTheme.bodyMedium),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 자주 막히는 곳 — 전구 아이콘과 점 목록.
class AgentTips extends StatelessWidget {
  const AgentTips({super.key, required this.tips});

  final String tips;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final lines = _lines(tips);
    if (lines.isEmpty) return const SizedBox.shrink();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.lightbulb_outline_rounded,
          size: 18,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final l in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text('· $l', style: style),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 고정폭 글자 + 복사 버튼 칸(주소, 명령).
class AgentCopyBox extends StatelessWidget {
  const AgentCopyBox({
    super.key,
    this.label,
    required this.text,
    required this.copyLabel,
    required this.onCopy,
  });

  final String? label;
  final String text;
  final String copyLabel;
  final void Function(String) onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 위쪽 ExpansionTile의 PageStorageKey(펼침 bool)와 SelectableText 스크롤 위치가 섞이지 않게 따로 키를 준다.
    return Container(
      key: PageStorageKey('agent_copy_box:$text'),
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
                if (label case final l?) ...[
                  Text(l, style: theme.textTheme.labelMedium),
                  const SizedBox(height: 2),
                ],
                SelectableText(
                  text,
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
            onPressed: () => onCopy(text),
          ),
        ],
      ),
    );
  }
}

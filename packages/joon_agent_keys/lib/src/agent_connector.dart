// AI 연결 안내 — 원격 MCP 커넥터 주소와 연결 방법.
// v1.6.0: OAuth(2단계)가 기본 — Claude 앱·웹은 주소만 넣고 승인 페이지의 코드를 앱 "연결 승인"에 입력한다.
// 키 방식(Claude Code 헤더, 데스크톱 mcp-remote)은 "고급"으로 내렸다. 처음 들어오면 [AgentConnectorGuidePage]를 한 번 띄운다.
import 'package:flutter/material.dart';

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

/// 연결 안내 문구. "Steps" 문구는 줄바꿈으로 나눈 여러 줄 — 화면이 줄마다 번호를 붙인다.
class AgentConnectorStrings {
  const AgentConnectorStrings({
    required this.urlLabel,
    required this.howToTitle,
    required this.appTitle,
    required this.appSteps,
    required this.codeTitle,
    required this.codeSteps,
    required this.desktopTitle,
    required this.desktopSteps,
    required this.tips,
    required this.copyCodeCommand,
    required this.copyDesktopConfig,
    required this.copyHint,
    required this.advancedTitle,
    required this.guideTitle,
    required this.guideIntro,
    required this.guideSteps,
    required this.guideDone,
    required this.guideShow,
  });

  /// 예: "커넥터 주소"
  final String urlLabel;

  /// 예: "Claude에 연결하는 방법"
  final String howToTitle;

  /// 예: "Claude 앱·웹 (추천)" — 주소만 넣고 앱에서 승인(OAuth).
  final String appTitle;
  final String appSteps;

  /// 예: "Claude Code (터미널)" — [AgentConnector.claudeCodeOAuthCommand] 복사 칸이 붙는다.
  final String codeTitle;
  final String codeSteps;

  /// 고급 — 키로 연결(데스크톱 mcp-remote 등). 예: "API 키로 연결"
  final String desktopTitle;
  final String desktopSteps;

  /// 자주 막히는 곳 — 줄마다 한 항목(코드 만료, Free 플랜 1개, 해지 방법).
  final String tips;

  /// 키를 만든 직후 창의 버튼 — 예: "Claude Code 명령 복사"
  final String copyCodeCommand;

  /// 예: "데스크톱 앱 설정 복사"
  final String copyDesktopConfig;

  /// 키를 만든 직후 창 — 아래 버튼으로 키가 들어간 설정을 바로 복사할 수 있다는 한 줄.
  final String copyHint;

  /// 접어 둔 키 방식·REST 주소 묶음 제목 — 예: "고급: API 키로 연결"
  final String advancedTitle;

  /// 처음 들어왔을 때 한 번 뜨는 안내 화면 제목 — 예: "AI에 연결해 볼까요?"
  final String guideTitle;
  final String guideIntro;

  /// 안내 화면 단계 — 줄마다 "제목|설명".
  final String guideSteps;

  /// 예: "시작하기"
  final String guideDone;

  /// 앱바 도움말 버튼 — 예: "연결 방법 보기"
  final String guideShow;
}

/// 목록 화면의 연결 안내(접었다 펼치는 단계 설명).
class AgentConnectorGuide extends StatelessWidget {
  const AgentConnectorGuide({
    super.key,
    required this.connector,
    required this.strings,
    required this.copyLabel,
    required this.onCopy,
  });

  final AgentConnector connector;
  final AgentConnectorStrings strings;
  final String copyLabel;
  final void Function(String) onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = strings;
    return Theme(
      data: theme.copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        key: const PageStorageKey('agent_connector_guide'),
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 8),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        leading: const Icon(Icons.help_outline_rounded),
        title: Text(s.howToTitle, style: theme.textTheme.titleSmall),
        children: [
          AgentSteps(title: s.appTitle, steps: s.appSteps),
          const SizedBox(height: 16),
          AgentSteps(title: s.codeTitle, steps: s.codeSteps),
          const SizedBox(height: 6),
          AgentCopyBox(
            text: connector.claudeCodeOAuthCommand,
            copyLabel: copyLabel,
            onCopy: onCopy,
          ),
          const SizedBox(height: 16),
          AgentTips(tips: s.tips),
        ],
      ),
    );
  }
}

/// 처음 들어왔을 때 한 번(그 뒤로는 앱바 도움말 버튼으로) 보여 주는 연결 안내 화면.
class AgentConnectorGuidePage extends StatelessWidget {
  const AgentConnectorGuidePage({
    super.key,
    required this.connector,
    required this.strings,
    required this.copyLabel,
    required this.onCopy,
  });

  final AgentConnector connector;
  final AgentConnectorStrings strings;
  final String copyLabel;
  final void Function(String) onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = strings;
    final steps = _lines(s.guideSteps).map((l) {
      final i = l.indexOf('|');
      return i < 0
          ? (l, '')
          : (l.substring(0, i).trim(), l.substring(i + 1).trim());
    }).toList();
    return Scaffold(
      appBar: AppBar(title: Text(s.howToTitle)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            Text(s.guideTitle, style: theme.textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text(s.guideIntro, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 20),
            AgentCopyBox(
              label: s.urlLabel,
              text: connector.url,
              copyLabel: copyLabel,
              onCopy: onCopy,
            ),
            const SizedBox(height: 20),
            for (var i = 0; i < steps.length; i++)
              _GuideStep(
                index: i + 1,
                title: steps[i].$1,
                body: steps[i].$2,
                last: i == steps.length - 1,
              ),
            const SizedBox(height: 8),
            AgentTips(tips: s.tips),
            const SizedBox(height: 24),
            FilledButton(
              key: const Key('agent-guide-done'),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(s.guideDone),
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
  });

  final int index;
  final String title;
  final String body;
  final bool last;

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

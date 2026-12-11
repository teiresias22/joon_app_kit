// AI 연결 안내(v1.4.0) — 원격 MCP 커넥터 주소와 Claude Code·Claude 데스크톱 앱에 붙이는 방법.
// 1단계(OAuth 전)는 키를 Authorization 헤더로 보내야 해서, URL만 넣는 Claude 앱·웹의 "커스텀 커넥터 추가"는
// 아직 쓸 수 없다(2단계 OAuth에서 지원). 데스크톱 앱은 mcp-remote(npx)로 헤더를 붙여 연결한다.
import 'package:flutter/material.dart';

/// 앱의 원격 MCP 커넥터.
class AgentConnector {
  const AgentConnector({required this.name, required this.url});

  /// MCP 서버 이름 — Claude에 보이는 이름. 영문 소문자·숫자·하이픈(예: "almost", "color-of-days").
  final String name;

  /// 커넥터 주소 — 예: https://ai.joon.is-a.dev/almost/mcp
  final String url;

  /// Claude Code(터미널)에 붙이는 명령. 키가 들어간다.
  String claudeCodeCommand(String key) =>
      'claude mcp add --transport http $name $url '
      '--header "Authorization: Bearer $key"';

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

/// 연결 안내 문구. 단계 문구는 줄바꿈으로 나눈 여러 줄 — 화면이 줄마다 번호를 붙인다.
class AgentConnectorStrings {
  const AgentConnectorStrings({
    required this.urlLabel,
    required this.howToTitle,
    required this.codeTitle,
    required this.codeSteps,
    required this.desktopTitle,
    required this.desktopSteps,
    required this.webNote,
    required this.copyCodeCommand,
    required this.copyDesktopConfig,
    required this.copyHint,
    required this.advancedTitle,
  });

  /// 예: "커넥터 주소"
  final String urlLabel;

  /// 예: "Claude에 연결하는 방법"
  final String howToTitle;

  /// 예: "Claude Code (터미널)"
  final String codeTitle;
  final String codeSteps;

  /// 예: "Claude 데스크톱 앱"
  final String desktopTitle;
  final String desktopSteps;

  /// Claude 앱·웹의 "커스텀 커넥터 추가"(URL만)는 곧 지원한다는 안내.
  final String webNote;

  /// 키를 만든 직후 창의 버튼 — 예: "Claude Code 명령 복사"
  final String copyCodeCommand;

  /// 예: "데스크톱 앱 설정 복사"
  final String copyDesktopConfig;

  /// 키를 만든 직후 창 — 아래 버튼으로 키가 들어간 설정을 바로 복사할 수 있다는 한 줄.
  final String copyHint;

  /// 접어 둔 v1 REST 주소 묶음 제목 — 예: "고급: REST API 주소"
  final String advancedTitle;
}

/// 목록 화면의 연결 안내(접었다 펼치는 단계 설명).
class AgentConnectorGuide extends StatelessWidget {
  const AgentConnectorGuide({super.key, required this.strings});

  final AgentConnectorStrings strings;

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
          _Steps(title: s.codeTitle, steps: s.codeSteps),
          const SizedBox(height: 16),
          _Steps(title: s.desktopTitle, steps: s.desktopSteps),
          const SizedBox(height: 16),
          Text(
            s.webNote,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _Steps extends StatelessWidget {
  const _Steps({required this.title, required this.steps});

  final String title;
  final String steps;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lines = steps
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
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

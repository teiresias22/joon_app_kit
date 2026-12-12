// AI별 연결 설명서(v1.7.0) — Claude / ChatGPT / Gemini / Muse.
// 4개 앱에서 같은 문장이라 앱 번역 파일이 아니라 이 패키지가 언어별로 갖는다(ko·en·es·ja·zh, 그 밖은 en).
// AI 쪽 메뉴 이름이 바뀌면 여기 한 곳만 고친다. 확인한 날: 2026-12-12(설계 문서 2단계 검증).
import 'package:flutter/widgets.dart';

/// 연결 설명서가 있는 AI.
enum AgentClient {
  claude('Claude'),
  chatgpt('ChatGPT'),
  gemini('Gemini'),
  muse('Muse');

  const AgentClient(this.label);

  /// 화면에 보이는 이름 — 고유명사라 번역하지 않는다.
  final String label;

  static AgentClient? byName(String? name) {
    for (final c in values) {
      if (c.name == name) return c;
    }
    return null;
  }
}

/// 설명서 한 단계 — [copy]가 있으면 본문 아래에 복사 칸을 붙인다.
class AgentGuideStep {
  const AgentGuideStep(this.title, this.body, {this.copy});
  final String title;
  final String body;
  final String? copy;
}

/// 설명서 묶음 — 예: "Claude 웹·데스크톱 앱", "Claude Code (터미널)".
class AgentGuideSection {
  const AgentGuideSection(this.title, this.steps);
  final String title;
  final List<AgentGuideStep> steps;
}

/// AI 하나의 설명서.
class AgentClientGuide {
  const AgentClientGuide({
    required this.client,
    required this.subtitle,
    required this.sections,
    required this.tips,
  });
  final AgentClient client;

  /// 고르는 화면의 한 줄 — 어디서 쓰는지.
  final String subtitle;
  final List<AgentGuideSection> sections;

  /// 이 AI만의 주의점(공통 주의점은 [AgentGuideText.tips]).
  final List<String> tips;
}

/// 설명서 화면의 공통 문구와 AI별 설명서.
class AgentGuideText {
  const AgentGuideText._({
    required this.howTo,
    required this.pickTitle,
    required this.pickIntro,
    required this.later,
    required this.approveFallback,
    required this.tips,
    required this.guide,
  });

  /// 예: "AI에 연결하는 방법"
  final String howTo;

  /// 예: "어떤 AI에 연결할까요?"
  final String pickTitle;
  final String pickIntro;

  /// 고르는 화면을 닫는 버튼 — 예: "나중에 할게요"
  final String later;

  /// 앱이 승인 버튼 이름을 안 줬을 때 — 예: "연결 승인"
  final String approveFallback;

  /// 모든 AI에 공통인 주의점.
  final List<String> tips;

  /// [approve]: 이 앱의 승인 버튼 이름. [name]·[url]: 커넥터.
  final AgentClientGuide Function(
    AgentClient client, {
    required String approve,
    required String name,
    required String url,
  })
  guide;

  /// 기기 언어에 맞는 문구 — ko·en·es·ja·zh, 그 밖은 en.
  static AgentGuideText of(BuildContext context) =>
      forLanguage(Localizations.maybeLocaleOf(context)?.languageCode ?? 'en');

  static AgentGuideText forLanguage(String languageCode) =>
      switch (languageCode) {
        'ko' => _ko,
        'es' => _es,
        'ja' => _ja,
        'zh' => _zh,
        _ => _en,
      };
}

String claudeCodeCommand(String name, String url) =>
    'claude mcp add --transport http $name $url';

String geminiCliCommand(String name, String url) =>
    'gemini mcp add -s user --transport http $name $url';

/// Muse는 설정에 추가 버튼이 없어서 채팅으로 요청한다 — 영어 문장이 가장 잘 통했다(2026-12-12).
String musePrompt(String name, String url) =>
    'Use your built-in connector feature to create a custom connector for a remote MCP server, then connect to it.\n'
    'Name: $name\n'
    'Transport: remote streamable HTTP\n'
    'URL: $url\n'
    'Auth: OAuth';

// ─── 한국어 ───────────────────────────────────────────────

final _ko = AgentGuideText._(
  howTo: 'AI에 연결하는 방법',
  pickTitle: '어떤 AI에 연결할까요?',
  pickIntro:
      '쓰고 있는 AI를 고르면 그 AI에 맞는 연결 방법을 알려 드려요. 키를 만들 필요 없이 커넥터 주소를 넣고 이 앱에서 승인하면 돼요.',
  later: '나중에 할게요',
  approveFallback: '연결 승인',
  tips: const [
    '승인 코드는 10분 뒤 만료돼요. 만료되면 AI 쪽에서 연결을 다시 시작하세요',
    '코드는 꼭 이 앱에 입력하세요. 다른 앱에 넣으면 코드가 없다고 나와요',
    '연결된 AI는 AI 연결 화면 목록에 보이고, 해지하면 바로 끊겨요',
  ],
  guide: (c, {required approve, required name, required url}) {
    final ok = AgentGuideStep(
      '이 앱에서 승인',
      "이 화면의 '$approve'에 코드를 입력하고, AI 이름과 돌아갈 주소를 확인한 뒤 승인해요.",
    );
    return switch (c) {
      AgentClient.claude => AgentClientGuide(
        client: c,
        subtitle: '웹·데스크톱·모바일 앱, Claude Code',
        sections: [
          AgentGuideSection('Claude 웹·데스크톱 앱', [
            const AgentGuideStep(
              '커넥터 추가',
              "claude.ai나 Claude 데스크톱 앱에서 설정 → 커넥터 → '커스텀 커넥터 추가'를 누르고 위 커넥터 주소를 붙여 넣어요. 고급 설정은 비워 두세요.",
            ),
            const AgentGuideStep(
              "'연결' 누르기",
              "추가한 커넥터의 '연결'을 누르면 승인 페이지에 8자리 코드가 떠요.",
            ),
            ok,
            const AgentGuideStep(
              '물어보기',
              'Claude에게 "내 기록 보여줘"처럼 물어보세요. 휴대폰 Claude 앱에서도 바로 쓸 수 있어요.',
            ),
          ]),
          AgentGuideSection('Claude Code (터미널)', [
            AgentGuideStep(
              '명령 실행',
              '아래 명령을 복사해 터미널에서 실행해요.',
              copy: claudeCodeCommand(name, url),
            ),
            AgentGuideStep(
              '인증',
              "Claude Code에서 /mcp를 입력하고 이 커넥터를 골라 인증을 눌러요. 브라우저에 뜬 코드를 이 화면의 '$approve'에 입력해요.",
            ),
          ]),
        ],
        tips: const ['Claude 무료 플랜은 커스텀 커넥터를 1개만 쓸 수 있어요'],
      ),
      AgentClient.chatgpt => AgentClientGuide(
        client: c,
        subtitle: '웹에서 추가하면 모바일 앱에서도 사용',
        sections: [
          AgentGuideSection('ChatGPT 웹', [
            const AgentGuideStep(
              '플러그인 화면 열기',
              '컴퓨터 브라우저에서 chatgpt.com/plugins를 열어요. 커스텀 서버는 웹에서만 추가할 수 있어요.',
            ),
            const AgentGuideStep(
              '서버 추가',
              "+ → 'Add custom MCP server'를 누르고 Server URL에 위 커넥터 주소를 붙여 넣어요. 인증은 OAuth를 골라요.",
            ),
            const AgentGuideStep('설치', '만든 플러그인을 설치하면 승인 페이지에 8자리 코드가 떠요.'),
            ok,
            const AgentGuideStep(
              '물어보기',
              '채팅에서 @로 이 앱을 고르고 물어보세요. 기록을 남길 때는 ChatGPT가 먼저 확인을 물어요.',
            ),
          ]),
        ],
        tips: const ['메뉴 이름은 ChatGPT 업데이트에 따라 조금 다를 수 있어요'],
      ),
      AgentClient.gemini => AgentClientGuide(
        client: c,
        subtitle: 'Gemini CLI · 웹은 일부 지역만',
        sections: [
          AgentGuideSection('Gemini 웹', [
            const AgentGuideStep(
              '커스텀 앱 추가',
              "gemini.google.com → 설정 → Connected Apps → Custom apps → 'Add a custom app'에 위 커넥터 주소를 넣어요. 지금은 미국의 개인 계정에만 보이는 메뉴예요.",
            ),
            ok,
          ]),
          AgentGuideSection('Gemini CLI (터미널)', [
            AgentGuideStep(
              '명령 실행',
              'Gemini CLI를 설치한 뒤 아래 명령을 터미널에서 실행해요.',
              copy: geminiCliCommand(name, url),
            ),
            AgentGuideStep(
              '인증',
              "gemini를 실행하고 /mcp auth $name 을 입력하면 승인 페이지가 열려요. 코드를 이 화면의 '$approve'에 입력해요.",
            ),
            const AgentGuideStep('물어보기', 'Gemini에게 "내 기록 보여줘"처럼 물어보세요.'),
          ]),
        ],
        tips: const ['Gemini CLI 연결은 그 컴퓨터에만 저장돼요. 웹·모바일 Gemini는 따로 연결해야 해요'],
      ),
      AgentClient.muse => AgentClientGuide(
        client: c,
        subtitle: '채팅으로 커넥터 추가',
        sections: [
          AgentGuideSection('Muse', [
            const AgentGuideStep(
              '새 채팅 열기',
              'Muse에서 새 채팅을 열어요. 설정의 커넥터 화면에는 추가 버튼이 없어서 채팅으로 요청해요.',
            ),
            AgentGuideStep(
              '요청 보내기',
              '아래 문장을 복사해 채팅에 그대로 보내요.',
              copy: musePrompt(name, url),
            ),
            const AgentGuideStep(
              '로그인 링크 열기',
              'Muse가 보여 주는 링크를 열면 승인 페이지에 8자리 코드가 떠요.',
            ),
            ok,
            const AgentGuideStep(
              '물어보기',
              'Muse가 도구 목록을 보여 주면 연결된 거예요. "내 기록 보여줘"처럼 물어보세요.',
            ),
          ]),
        ],
        tips: const [],
      ),
    };
  },
);

// ─── English ──────────────────────────────────────────────

final _en = AgentGuideText._(
  howTo: 'How to connect an AI',
  pickTitle: 'Which AI do you want to connect?',
  pickIntro:
      "Pick the AI you use and we'll show the steps for it. No key needed: add the connector URL there, then approve it in this app.",
  later: 'Maybe later',
  approveFallback: 'Approve connection',
  tips: const [
    'Approval codes expire after 10 minutes. If one expires, start connecting again from the AI',
    'Enter the code in this app. In another app it shows as not found',
    'Connected AIs appear in the list on the AI connection screen. Revoking one cuts it off right away',
  ],
  guide: (c, {required approve, required name, required url}) {
    final ok = AgentGuideStep(
      'Approve in this app',
      "Tap '$approve' on this screen, enter the code, check the AI name and return address, then approve.",
    );
    return switch (c) {
      AgentClient.claude => AgentClientGuide(
        client: c,
        subtitle: 'Web, desktop and mobile apps, Claude Code',
        sections: [
          AgentGuideSection('Claude web and desktop app', [
            const AgentGuideStep(
              'Add the connector',
              "In claude.ai or the Claude desktop app, go to Settings → Connectors → 'Add custom connector' and paste the connector URL above. Leave the advanced settings empty.",
            ),
            const AgentGuideStep(
              "Tap 'Connect'",
              "Tap 'Connect' on the new connector. An approval page opens with an 8-character code.",
            ),
            ok,
            const AgentGuideStep(
              'Ask away',
              'Ask Claude something like "show my records". It works in the Claude mobile app too.',
            ),
          ]),
          AgentGuideSection('Claude Code (terminal)', [
            AgentGuideStep(
              'Run the command',
              'Copy the command below and run it in your terminal.',
              copy: claudeCodeCommand(name, url),
            ),
            AgentGuideStep(
              'Authenticate',
              "In Claude Code, type /mcp, pick this connector and choose authenticate. Enter the code from your browser in '$approve' on this screen.",
            ),
          ]),
        ],
        tips: const ['The Claude Free plan allows one custom connector'],
      ),
      AgentClient.chatgpt => AgentClientGuide(
        client: c,
        subtitle: 'Add it on the web, use it in the mobile app too',
        sections: [
          AgentGuideSection('ChatGPT on the web', [
            const AgentGuideStep(
              'Open plugins',
              'In a computer browser, open chatgpt.com/plugins. Custom servers can only be added on the web.',
            ),
            const AgentGuideStep(
              'Add the server',
              "Choose + → 'Add custom MCP server', paste the connector URL above as the Server URL and pick OAuth for authentication.",
            ),
            const AgentGuideStep(
              'Install',
              'Install the new plugin. An approval page opens with an 8-character code.',
            ),
            ok,
            const AgentGuideStep(
              'Ask away',
              'In a chat, pick this app with @ and ask. ChatGPT asks you first before it saves anything.',
            ),
          ]),
        ],
        tips: const ['Menu names may differ slightly as ChatGPT updates'],
      ),
      AgentClient.gemini => AgentClientGuide(
        client: c,
        subtitle: 'Gemini CLI; web in some regions only',
        sections: [
          AgentGuideSection('Gemini on the web', [
            const AgentGuideStep(
              'Add a custom app',
              "Go to gemini.google.com → Settings → Connected Apps → Custom apps → 'Add a custom app' and enter the connector URL above. For now this menu only appears for personal accounts in the US.",
            ),
            ok,
          ]),
          AgentGuideSection('Gemini CLI (terminal)', [
            AgentGuideStep(
              'Run the command',
              'Install Gemini CLI, then run the command below in your terminal.',
              copy: geminiCliCommand(name, url),
            ),
            AgentGuideStep(
              'Authenticate',
              "Start gemini and type /mcp auth $name to open the approval page. Enter the code in '$approve' on this screen.",
            ),
            const AgentGuideStep(
              'Ask away',
              'Ask Gemini something like "show my records".',
            ),
          ]),
        ],
        tips: const [
          'A Gemini CLI connection is saved on that computer only. Connect web and mobile Gemini separately',
        ],
      ),
      AgentClient.muse => AgentClientGuide(
        client: c,
        subtitle: 'Add the connector from a chat',
        sections: [
          AgentGuideSection('Muse', [
            const AgentGuideStep(
              'Start a new chat',
              "Open a new chat in Muse. The connectors screen in settings has no add button, so you ask in a chat.",
            ),
            AgentGuideStep(
              'Send the request',
              'Copy the text below and send it as is.',
              copy: musePrompt(name, url),
            ),
            const AgentGuideStep(
              'Open the sign-in link',
              'Open the link Muse shows. The approval page shows an 8-character code.',
            ),
            ok,
            const AgentGuideStep(
              'Ask away',
              'When Muse lists the tools, you are connected. Ask something like "show my records".',
            ),
          ]),
        ],
        tips: const [],
      ),
    };
  },
);

// ─── Español ──────────────────────────────────────────────

final _es = AgentGuideText._(
  howTo: 'Cómo conectar una IA',
  pickTitle: '¿Qué IA quieres conectar?',
  pickIntro:
      'Elige la IA que usas y te mostramos los pasos para ella. No hace falta una clave: añade allí la dirección del conector y apruébalo en esta app.',
  later: 'Más tarde',
  approveFallback: 'Aprobar conexión',
  tips: const [
    'Los códigos de aprobación caducan a los 10 minutos. Si caduca, vuelve a empezar la conexión desde la IA',
    'Introduce el código en esta app. En otra app aparecerá como no encontrado',
    'Las IA conectadas aparecen en la lista de la pantalla de conexión con IA. Si revocas una, se desconecta al instante',
  ],
  guide: (c, {required approve, required name, required url}) {
    final ok = AgentGuideStep(
      'Aprobar en esta app',
      "Toca '$approve' en esta pantalla, introduce el código, revisa el nombre de la IA y la dirección de retorno y aprueba.",
    );
    return switch (c) {
      AgentClient.claude => AgentClientGuide(
        client: c,
        subtitle: 'Web, app de escritorio y móvil, Claude Code',
        sections: [
          AgentGuideSection('Claude web y app de escritorio', [
            const AgentGuideStep(
              'Añadir el conector',
              "En claude.ai o la app de escritorio de Claude, ve a Ajustes → Conectores → 'Añadir conector personalizado' y pega la dirección del conector de arriba. Deja vacía la configuración avanzada.",
            ),
            const AgentGuideStep(
              "Tocar 'Conectar'",
              "Toca 'Conectar' en el nuevo conector. Se abre una página de aprobación con un código de 8 caracteres.",
            ),
            ok,
            const AgentGuideStep(
              'Pregunta',
              'Pídele a Claude algo como "muéstrame mis registros". También funciona en la app móvil de Claude.',
            ),
          ]),
          AgentGuideSection('Claude Code (terminal)', [
            AgentGuideStep(
              'Ejecutar el comando',
              'Copia el comando de abajo y ejecútalo en tu terminal.',
              copy: claudeCodeCommand(name, url),
            ),
            AgentGuideStep(
              'Autenticar',
              "En Claude Code escribe /mcp, elige este conector y autentica. Introduce el código del navegador en '$approve' de esta pantalla.",
            ),
          ]),
        ],
        tips: const [
          'El plan gratuito de Claude permite un conector personalizado',
        ],
      ),
      AgentClient.chatgpt => AgentClientGuide(
        client: c,
        subtitle: 'Se añade en la web y sirve también en la app móvil',
        sections: [
          AgentGuideSection('ChatGPT en la web', [
            const AgentGuideStep(
              'Abrir plugins',
              'En el navegador de un ordenador, abre chatgpt.com/plugins. Los servidores personalizados solo se añaden en la web.',
            ),
            const AgentGuideStep(
              'Añadir el servidor',
              "Elige + → 'Add custom MCP server', pega la dirección del conector de arriba como Server URL y elige OAuth como autenticación.",
            ),
            const AgentGuideStep(
              'Instalar',
              'Instala el nuevo plugin. Se abre una página de aprobación con un código de 8 caracteres.',
            ),
            ok,
            const AgentGuideStep(
              'Pregunta',
              'En un chat, elige esta app con @ y pregunta. ChatGPT te pide confirmación antes de guardar nada.',
            ),
          ]),
        ],
        tips: const [
          'Los nombres de los menús pueden variar un poco con las actualizaciones de ChatGPT',
        ],
      ),
      AgentClient.gemini => AgentClientGuide(
        client: c,
        subtitle: 'Gemini CLI; la web solo en algunas regiones',
        sections: [
          AgentGuideSection('Gemini en la web', [
            const AgentGuideStep(
              'Añadir una app personalizada',
              "Ve a gemini.google.com → Ajustes → Connected Apps → Custom apps → 'Add a custom app' e introduce la dirección del conector de arriba. Por ahora este menú solo aparece en cuentas personales de EE. UU.",
            ),
            ok,
          ]),
          AgentGuideSection('Gemini CLI (terminal)', [
            AgentGuideStep(
              'Ejecutar el comando',
              'Instala Gemini CLI y ejecuta el comando de abajo en tu terminal.',
              copy: geminiCliCommand(name, url),
            ),
            AgentGuideStep(
              'Autenticar',
              "Inicia gemini y escribe /mcp auth $name para abrir la página de aprobación. Introduce el código en '$approve' de esta pantalla.",
            ),
            const AgentGuideStep(
              'Pregunta',
              'Pídele a Gemini algo como "muéstrame mis registros".',
            ),
          ]),
        ],
        tips: const [
          'La conexión de Gemini CLI se guarda solo en ese ordenador. Gemini web y móvil se conectan aparte',
        ],
      ),
      AgentClient.muse => AgentClientGuide(
        client: c,
        subtitle: 'El conector se añade desde un chat',
        sections: [
          AgentGuideSection('Muse', [
            const AgentGuideStep(
              'Abrir un chat nuevo',
              'Abre un chat nuevo en Muse. La pantalla de conectores de ajustes no tiene botón para añadir, así que se pide en un chat.',
            ),
            AgentGuideStep(
              'Enviar la petición',
              'Copia el texto de abajo y envíalo tal cual.',
              copy: musePrompt(name, url),
            ),
            const AgentGuideStep(
              'Abrir el enlace de inicio de sesión',
              'Abre el enlace que muestra Muse. La página de aprobación muestra un código de 8 caracteres.',
            ),
            ok,
            const AgentGuideStep(
              'Pregunta',
              'Cuando Muse muestre la lista de herramientas, ya está conectado. Pregunta algo como "muéstrame mis registros".',
            ),
          ]),
        ],
        tips: const [],
      ),
    };
  },
);

// ─── 日本語 ───────────────────────────────────────────────

final _ja = AgentGuideText._(
  howTo: 'AIに接続する方法',
  pickTitle: 'どのAIに接続しますか？',
  pickIntro:
      '使っているAIを選ぶと、そのAI向けの接続方法を案内します。キーは不要で、コネクタのURLを追加してこのアプリで承認するだけです。',
  later: 'あとで',
  approveFallback: '接続を承認',
  tips: const [
    '承認コードは10分で期限切れになります。切れたらAI側から接続をやり直してください',
    'コードは必ずこのアプリに入力してください。別のアプリでは「見つからない」と表示されます',
    '接続したAIはAI連携画面の一覧に表示され、解除するとすぐに切断されます',
  ],
  guide: (c, {required approve, required name, required url}) {
    final ok = AgentGuideStep(
      'このアプリで承認',
      'この画面の「$approve」にコードを入力し、AIの名前と戻り先を確認して承認します。',
    );
    return switch (c) {
      AgentClient.claude => AgentClientGuide(
        client: c,
        subtitle: 'Web・デスクトップ・モバイルアプリ、Claude Code',
        sections: [
          AgentGuideSection('Claude Web・デスクトップアプリ', [
            const AgentGuideStep(
              'コネクタを追加',
              'claude.aiまたはClaudeデスクトップアプリで 設定 → コネクタ → 「カスタムコネクタを追加」を選び、上のコネクタURLを貼り付けます。詳細設定は空のままにします。',
            ),
            const AgentGuideStep(
              '「接続」を押す',
              '追加したコネクタの「接続」を押すと、承認ページに8文字のコードが表示されます。',
            ),
            ok,
            const AgentGuideStep(
              '話しかける',
              'Claudeに「記録を見せて」のように聞いてみましょう。スマホのClaudeアプリでもすぐ使えます。',
            ),
          ]),
          AgentGuideSection('Claude Code（ターミナル）', [
            AgentGuideStep(
              'コマンドを実行',
              '下のコマンドをコピーしてターミナルで実行します。',
              copy: claudeCodeCommand(name, url),
            ),
            AgentGuideStep(
              '認証',
              'Claude Codeで /mcp と入力し、このコネクタを選んで認証します。ブラウザに表示されたコードをこの画面の「$approve」に入力します。',
            ),
          ]),
        ],
        tips: const ['Claudeの無料プランではカスタムコネクタは1つまでです'],
      ),
      AgentClient.chatgpt => AgentClientGuide(
        client: c,
        subtitle: 'Webで追加すればモバイルアプリでも使えます',
        sections: [
          AgentGuideSection('ChatGPT（Web）', [
            const AgentGuideStep(
              'プラグイン画面を開く',
              'パソコンのブラウザで chatgpt.com/plugins を開きます。カスタムサーバーはWebでのみ追加できます。',
            ),
            const AgentGuideStep(
              'サーバーを追加',
              '+ → 「Add custom MCP server」を選び、Server URLに上のコネクタURLを貼り付けて、認証はOAuthを選びます。',
            ),
            const AgentGuideStep(
              'インストール',
              '作成したプラグインをインストールすると、承認ページに8文字のコードが表示されます。',
            ),
            ok,
            const AgentGuideStep(
              '話しかける',
              'チャットで @ からこのアプリを選んで質問します。記録を保存する前にはChatGPTが確認します。',
            ),
          ]),
        ],
        tips: const ['メニュー名はChatGPTのアップデートで少し変わることがあります'],
      ),
      AgentClient.gemini => AgentClientGuide(
        client: c,
        subtitle: 'Gemini CLI・Webは一部の地域のみ',
        sections: [
          AgentGuideSection('Gemini（Web）', [
            const AgentGuideStep(
              'カスタムアプリを追加',
              'gemini.google.com → 設定 → Connected Apps → Custom apps → 「Add a custom app」に上のコネクタURLを入力します。現在このメニューは米国の個人アカウントにのみ表示されます。',
            ),
            ok,
          ]),
          AgentGuideSection('Gemini CLI（ターミナル）', [
            AgentGuideStep(
              'コマンドを実行',
              'Gemini CLIをインストールしてから、下のコマンドをターミナルで実行します。',
              copy: geminiCliCommand(name, url),
            ),
            AgentGuideStep(
              '認証',
              'gemini を起動して /mcp auth $name と入力すると承認ページが開きます。コードをこの画面の「$approve」に入力します。',
            ),
            const AgentGuideStep('話しかける', 'Geminiに「記録を見せて」のように聞いてみましょう。'),
          ]),
        ],
        tips: const ['Gemini CLIの接続はそのパソコンにだけ保存されます。Web・モバイルのGeminiは別に接続します'],
      ),
      AgentClient.muse => AgentClientGuide(
        client: c,
        subtitle: 'チャットからコネクタを追加',
        sections: [
          AgentGuideSection('Muse', [
            const AgentGuideStep(
              '新しいチャットを開く',
              'Museで新しいチャットを開きます。設定のコネクタ画面には追加ボタンがないため、チャットで依頼します。',
            ),
            AgentGuideStep(
              '依頼を送る',
              '下の文をコピーしてそのまま送ります。',
              copy: musePrompt(name, url),
            ),
            const AgentGuideStep(
              'ログインリンクを開く',
              'Museが表示するリンクを開くと、承認ページに8文字のコードが表示されます。',
            ),
            ok,
            const AgentGuideStep(
              '話しかける',
              'Museがツール一覧を表示したら接続完了です。「記録を見せて」のように聞いてみましょう。',
            ),
          ]),
        ],
        tips: const [],
      ),
    };
  },
);

// ─── 中文 ─────────────────────────────────────────────────

final _zh = AgentGuideText._(
  howTo: '如何连接 AI',
  pickTitle: '要连接哪个 AI？',
  pickIntro: '选择你使用的 AI，我们会显示对应的连接步骤。无需密钥：在那里添加连接器地址，然后在本应用中批准即可。',
  later: '以后再说',
  approveFallback: '批准连接',
  tips: const [
    '批准码 10 分钟后失效。失效后请在 AI 那边重新开始连接',
    '请务必在本应用中输入批准码。在其他应用中输入会显示找不到',
    '已连接的 AI 会显示在 AI 连接页面的列表中，撤销后会立即断开',
  ],
  guide: (c, {required approve, required name, required url}) {
    final ok = AgentGuideStep(
      '在本应用中批准',
      '在本页面的「$approve」中输入批准码，确认 AI 名称和返回地址后批准。',
    );
    return switch (c) {
      AgentClient.claude => AgentClientGuide(
        client: c,
        subtitle: '网页、桌面和手机应用，Claude Code',
        sections: [
          AgentGuideSection('Claude 网页版和桌面应用', [
            const AgentGuideStep(
              '添加连接器',
              '在 claude.ai 或 Claude 桌面应用中进入 设置 → 连接器 →「添加自定义连接器」，粘贴上方的连接器地址。高级设置留空。',
            ),
            const AgentGuideStep('点击「连接」', '点击新连接器的「连接」，批准页面会显示 8 位批准码。'),
            ok,
            const AgentGuideStep(
              '开始提问',
              '对 Claude 说“显示我的记录”之类的话。手机上的 Claude 应用也能直接使用。',
            ),
          ]),
          AgentGuideSection('Claude Code（终端）', [
            AgentGuideStep(
              '运行命令',
              '复制下方命令并在终端中运行。',
              copy: claudeCodeCommand(name, url),
            ),
            AgentGuideStep(
              '认证',
              '在 Claude Code 中输入 /mcp，选择此连接器并认证。把浏览器中显示的批准码输入本页面的「$approve」。',
            ),
          ]),
        ],
        tips: const ['Claude 免费版只能使用 1 个自定义连接器'],
      ),
      AgentClient.chatgpt => AgentClientGuide(
        client: c,
        subtitle: '在网页上添加，手机应用也能使用',
        sections: [
          AgentGuideSection('ChatGPT 网页版', [
            const AgentGuideStep(
              '打开插件页面',
              '在电脑浏览器中打开 chatgpt.com/plugins。自定义服务器只能在网页上添加。',
            ),
            const AgentGuideStep(
              '添加服务器',
              '选择 + →「Add custom MCP server」，在 Server URL 中粘贴上方的连接器地址，认证方式选 OAuth。',
            ),
            const AgentGuideStep('安装', '安装新建的插件后，批准页面会显示 8 位批准码。'),
            ok,
            const AgentGuideStep(
              '开始提问',
              '在聊天中用 @ 选择本应用后提问。保存记录前 ChatGPT 会先请你确认。',
            ),
          ]),
        ],
        tips: const ['菜单名称可能随 ChatGPT 更新略有不同'],
      ),
      AgentClient.gemini => AgentClientGuide(
        client: c,
        subtitle: 'Gemini CLI；网页版仅限部分地区',
        sections: [
          AgentGuideSection('Gemini 网页版', [
            const AgentGuideStep(
              '添加自定义应用',
              '进入 gemini.google.com → 设置 → Connected Apps → Custom apps →「Add a custom app」，输入上方的连接器地址。目前此菜单仅对美国的个人账号显示。',
            ),
            ok,
          ]),
          AgentGuideSection('Gemini CLI（终端）', [
            AgentGuideStep(
              '运行命令',
              '安装 Gemini CLI 后，在终端中运行下方命令。',
              copy: geminiCliCommand(name, url),
            ),
            AgentGuideStep(
              '认证',
              '启动 gemini 并输入 /mcp auth $name，会打开批准页面。把批准码输入本页面的「$approve」。',
            ),
            const AgentGuideStep('开始提问', '对 Gemini 说“显示我的记录”之类的话。'),
          ]),
        ],
        tips: const ['Gemini CLI 的连接只保存在那台电脑上。网页版和手机版 Gemini 需要另外连接'],
      ),
      AgentClient.muse => AgentClientGuide(
        client: c,
        subtitle: '通过聊天添加连接器',
        sections: [
          AgentGuideSection('Muse', [
            const AgentGuideStep(
              '打开新聊天',
              '在 Muse 中打开新聊天。设置里的连接器页面没有添加按钮，所以要在聊天中请求。',
            ),
            AgentGuideStep('发送请求', '复制下方文字并原样发送。', copy: musePrompt(name, url)),
            const AgentGuideStep('打开登录链接', '打开 Muse 显示的链接，批准页面会显示 8 位批准码。'),
            ok,
            const AgentGuideStep('开始提问', 'Muse 列出工具后就表示已连接。可以说“显示我的记录”之类的话。'),
          ]),
        ],
        tips: const [],
      ),
    };
  },
);

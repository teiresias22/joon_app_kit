/// AI 연결(agent-api v1) — 사용자별 API 키 목록·만들기·해지 화면.
///
/// 서버 = joon_app_kit/deno/agent_api_keys.sql(테이블 agent_api_keys, RPC create_agent_key·revoke_agent_key).
/// 앱이 할 일: [AgentKeysBackend]를 자기 백엔드(Supabase·Neon Data API)로 구현하고, 문구([AgentKeysStrings])와
/// 함수 주소를 넘긴다. v1.4.0부터 [AgentConnector]·[AgentConnectorStrings]를 넘기면 원격 MCP 커넥터 주소와
/// Claude Code·Claude 데스크톱 앱 연결 안내, 키가 들어간 설정 복사 버튼을 보여 준다.
/// v1.5.0부터 [AgentApprovalBackend]·[AgentApprovalStrings]를 넘기면 "연결 승인" — AI(OAuth) 승인 페이지의 코드를
/// 앱에서 입력해 연결을 허락한다(서버 = deno/agent_oauth.sql). 목록의 kind 'oauth' 행이 그렇게 만든 연결이다.
/// v1.6.0부터 OAuth 연결(주소만 넣고 앱에서 승인)이 기본 안내이고, 처음 들어오면 연결 안내 화면([AgentConnectorGuidePage])을
/// 한 번 띄운다(앱바 도움말 버튼으로 다시 열 수 있음). 키 방식은 "고급" 아래로 접었다.
/// v1.7.0부터 연결 안내가 AI별(Claude·ChatGPT·Gemini·Muse) — 처음 들어오면 어떤 AI에 연결할지 묻고 그 설명서로
/// 안내한다. 설명서 문장은 패키지 내장([AgentGuideText], ko·en·es·ja·zh)이라 앱은 번역하지 않는다.
/// 키 원문은 만든 직후 한 번만 보여 주고 어디에도 저장하지 않는다.
library;

export 'src/agent_approval.dart';
export 'src/agent_clients.dart';
export 'src/agent_connector.dart';
export 'src/agent_key.dart';
export 'src/agent_keys_screen.dart';

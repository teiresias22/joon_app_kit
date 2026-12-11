/// AI 연결(agent-api v1) — 사용자별 API 키 목록·만들기·해지 화면.
///
/// 서버 = joon_app_kit/deno/agent_api_keys.sql(테이블 agent_api_keys, RPC create_agent_key·revoke_agent_key).
/// 앱이 할 일: [AgentKeysBackend]를 자기 백엔드(Supabase·Neon Data API)로 구현하고, 문구([AgentKeysStrings])와
/// 함수 주소를 넘긴다. 키 원문은 만든 직후 한 번만 보여 주고 어디에도 저장하지 않는다.
library;

export 'src/agent_key.dart';
export 'src/agent_keys_screen.dart';

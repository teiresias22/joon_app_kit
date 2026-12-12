/// 키 메타데이터 — 원문·해시는 없다(앱 역할은 key_hash를 못 읽는다).
class AgentKey {
  const AgentKey({
    required this.id,
    required this.name,
    required this.scopes,
    required this.createdAt,
    this.lastUsedAt,
    this.revokedAt,
    this.kind = 'manual',
  });

  /// `agent_api_keys` 행(select id,name,scopes,last_used_at,revoked_at,created_at[,kind]).
  factory AgentKey.fromJson(Map<String, dynamic> j) => AgentKey(
    id: j['id'] as String,
    name: j['name'] as String,
    scopes: (j['scopes'] as List).cast<String>(),
    createdAt: DateTime.parse(j['created_at'] as String),
    lastUsedAt: _dt(j['last_used_at']),
    revokedAt: _dt(j['revoked_at']),
    kind: (j['kind'] as String?) ?? 'manual',
  );

  final String id;
  final String name;
  final List<String> scopes;
  final DateTime createdAt;
  final DateTime? lastUsedAt;
  final DateTime? revokedAt;

  /// 'manual'(앱에서 만든 키) 또는 'oauth'(AI 승인 페이지로 연결 — 이름 = AI 이름).
  final String kind;

  bool get active => revokedAt == null;
  bool get canWrite => scopes.contains('write');
  bool get oauth => kind == 'oauth';
}

DateTime? _dt(Object? v) => v == null ? null : DateTime.parse(v as String);

/// 만든 키 — [key]는 이 응답에서만 받을 수 있다.
typedef CreatedAgentKey = ({String id, String key});

/// 사람당 살아 있는 키가 10개라 더 못 만들 때(서버 hint 'limit').
class AgentKeyLimitException implements Exception {
  const AgentKeyLimitException();
}

/// 앱 백엔드 연결. 실패는 예외로 — 화면이 안내한다.
abstract class AgentKeysBackend {
  /// 내 키 전부(해지한 것 포함), 최근 것부터.
  Future<List<AgentKey>> list();

  /// [scopes]는 'read' 또는 'read'+'write'. 한도면 [AgentKeyLimitException].
  Future<CreatedAgentKey> create(String name, List<String> scopes);

  Future<void> revoke(String id);
}

/// RPC create_agent_key 응답(행 하나짜리 배열 또는 객체) → [CreatedAgentKey].
CreatedAgentKey parseCreatedKey(Object? data) {
  final row = Map<String, dynamic>.from(
    (data is List ? data.first : data) as Map,
  );
  return (id: row['id'] as String, key: row['key'] as String);
}

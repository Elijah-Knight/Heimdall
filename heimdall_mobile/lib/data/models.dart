typedef Json = Map<String, dynamic>;

DateTime? timestamp(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toUtc() : null;
List<Json> objects(Object? value) => (value as List? ?? [])
    .map((e) => Map<String, dynamic>.from(e as Map))
    .toList();

enum Availability { online, starting, offline, unknown }

class Health {
  final String backend, database, monitor;
  Health.fromJson(Json json)
    : backend = json['backend'] as String,
      database = json['database'] as String,
      monitor = json['monitor'] as String;
}

class ServerStatus {
  final String serverName, worldName;
  final Availability availability;
  final int? reportedPlayers;
  final int maxPlayers;
  final bool evidenceFresh;
  final DateTime? lastEvidence;
  ServerStatus.fromJson(Json json)
    : serverName = json['server_name'] as String,
      worldName = json['world_name'] as String,
      availability = Availability.values.firstWhere(
        (v) => v.name == json['availability'],
        orElse: () => Availability.unknown,
      ),
      reportedPlayers = json['reported_player_count'] as int?,
      maxPlayers = json['max_players'] as int,
      evidenceFresh = json['evidence_fresh'] as bool? ?? false,
      lastEvidence = timestamp(json['last_evidence_at']);
}

class CharacterObservation {
  final String name, confidence;
  final int? sessionId;
  CharacterObservation.fromJson(Json json)
    : name = json['name'] as String,
      confidence = json['identity_confidence'] as String,
      sessionId = json['session_id'] as int?;
}

class SessionRef {
  final int id;
  final String state, confidence;
  final DateTime? connectedAt;
  SessionRef.fromJson(Json json)
    : id = json['id'] as int,
      state = json['state'] as String,
      confidence = json['identity_confidence'] as String,
      connectedAt = timestamp(json['connected_at']);
}

class Player {
  final int id;
  final String presence;
  final SessionRef? session;
  final List<CharacterObservation> characters;
  Player.fromJson(Json json)
    : id = json['id'] as int,
      presence = json['presence'] as String,
      session = json['session'] == null
          ? null
          : SessionRef.fromJson(json['session'] as Json),
      characters = objects(json['character_observations'])
          .map(CharacterObservation.fromJson)
          .toList();

  CharacterObservation? characterFor(int? sessionId) {
    final matches = characters.where(
      (c) => c.sessionId == sessionId && sessionId != null,
    );
    return matches.isEmpty ? null : matches.last;
  }
}

class Session {
  final int id;
  final int? playerId;
  final String state, identityConfidence;
  final String? endKind, endReason;
  final DateTime? connectedAt, disconnectedAt;
  final double? durationSeconds;
  final List<CharacterObservation> characters;
  Session.fromJson(Json json)
    : id = json['id'] as int,
      playerId = json['player_id'] as int?,
      state = json['state'] as String,
      identityConfidence = json['identity_confidence'] as String,
      endKind = json['end_kind'] as String?,
      endReason = json['end_reason'] as String?,
      connectedAt = timestamp(json['connected_at']),
      disconnectedAt = timestamp(json['disconnected_at']),
      durationSeconds = (json['duration_seconds'] as num?)?.toDouble(),
      characters = objects(json['character_observations'])
          .map(CharacterObservation.fromJson)
          .toList();

  String get statusLabel => state == 'uncertain'
      ? 'Uncertain presence'
      : state == 'open'
      ? 'Active · observed'
      : endKind == 'confirmed'
      ? 'Completed'
      : endKind == 'inferred'
      ? 'Ended · inferred'
      : 'Ending unknown';
}

class ActivityDetails {
  final String? name, confidence, status, reason;
  final int? count;
  final List<int> candidateSessionIds;
  ActivityDetails.fromJson(Json json)
    : name = json['name'] as String?,
      confidence = json['identity_confidence'] as String?,
      status = json['status'] as String?,
      reason = json['reason'] as String?,
      count = json['count'] as int?,
      candidateSessionIds = (json['candidate_session_ids'] as List? ?? [])
          .cast<int>();
}

class Activity {
  final int id;
  final String kind, timestampSource;
  final DateTime? occurredAt, observedAt;
  final ActivityDetails details;
  Activity.fromJson(Json json)
    : id = json['id'] as int,
      kind = json['kind'] as String,
      timestampSource = json['timestamp_source'] as String,
      occurredAt = timestamp(json['occurred_at']),
      observedAt = timestamp(json['observed_at']),
      details = ActivityDetails.fromJson(json['details'] as Json);

  String get label => switch (kind) {
    'connect' => 'A traveler connected',
    'join_count' => 'A traveler joined the realm',
    'disconnect_count' => 'A connection was lost',
    'disconnect_id' => 'A traveler disconnected',
    'character' => '${details.name ?? 'A traveler'} was observed',
    'restart' => 'The realm is awakening',
    'shutdown' => 'Server shutdown observed',
    'log_boundary' => 'Log continuity changed',
    'process_state' => 'Server process ${details.status ?? 'changed'}',
    'active' => 'The realm is active',
    _ => 'Server activity',
  };
}

class PageResult<T> {
  final List<T> items;
  final int limit, offset;
  const PageResult(this.items, this.limit, this.offset);
  bool get hasMore => items.length == limit;
}

class RealmSnapshot {
  final Health health;
  final ServerStatus status;
  final List<Player> players, online;
  final PageResult<Session> sessions;
  final PageResult<Activity> activity;
  const RealmSnapshot(
    this.health,
    this.status,
    this.players,
    this.online,
    this.sessions,
    this.activity,
  );
}

import 'fsm_backend.dart';

/// MilesWeb data API client used while migrating screens away from direct
/// Firestore reads and writes. Authentication remains Firebase-backed until
/// a separately planned account migration is completed.
class PrimaryDataStore {
  const PrimaryDataStore();

  Future<Map<String, dynamic>> getDocument(String path) async {
    final result = await callFsmBackend('primaryGetDocument', {'path': path});
    final document = result['document'];
    if (document is! Map)
      throw const FormatException('Invalid record response.');
    return Map<String, dynamic>.from(document);
  }

  Future<List<Map<String, dynamic>>> query({
    required String collectionPath,
    List<Map<String, dynamic>> filters = const [],
    String? orderBy,
    bool descending = false,
    int limit = 100,
    int offset = 0,
  }) async {
    final result = await callFsmBackend('primaryQuery', {
      'collectionPath': collectionPath,
      'filters': filters,
      if (orderBy != null) 'orderBy': orderBy,
      'descending': descending,
      'limit': limit,
      'offset': offset,
    });
    final rows = result['documents'];
    if (rows is! List) throw const FormatException('Invalid records response.');
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> submitEvent({
    required String eventId,
    required String type,
    required DateTime occurredAt,
    required Map<String, dynamic> payload,
  }) => callFsmBackend('primarySyncEvent', {
    'event': {
      'eventId': eventId,
      'type': type,
      'occurredAt': occurredAt.toUtc().toIso8601String(),
      'payload': payload,
    },
  });

  Future<List<Map<String, dynamic>>> commitAdminChanges(
    List<Map<String, dynamic>> mutations,
  ) async {
    if (mutations.isEmpty || mutations.length > 200) {
      throw ArgumentError.value(
        mutations.length,
        'mutations',
        'Use 1 to 200 changes.',
      );
    }
    final result = await callFsmBackend('primaryCommitDocuments', {
      'mutations': mutations,
    });
    final rows = result['results'];
    if (rows is! List) throw const FormatException('Invalid update response.');
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }
}

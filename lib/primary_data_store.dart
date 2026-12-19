import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'fsm_backend.dart';

/// MilesWeb data API client used while migrating screens away from direct
/// Firestore reads and writes. Authentication remains Firebase-backed until
/// a separately planned account migration is completed.
class PrimaryDataStore {
  const PrimaryDataStore();

  static dynamic _decodeValue(dynamic value) {
    if (value is List) return value.map(_decodeValue).toList(growable: false);
    if (value is Map) {
      final map = Map<String, dynamic>.from(value);
      switch (map['__fsmFirestoreType']) {
        case 'timestamp':
          final date = DateTime.tryParse(map['value']?.toString() ?? '');
          if (date != null && map.length == 2) return Timestamp.fromDate(date);
          break;
        case 'geoPoint':
          final latitude = (map['latitude'] as num?)?.toDouble();
          final longitude = (map['longitude'] as num?)?.toDouble();
          if (latitude != null && longitude != null && map.length == 3) {
            return GeoPoint(latitude, longitude);
          }
          break;
        case 'reference':
          final path = map['path'];
          if (path is String && map.length == 2) {
            return FirebaseFirestore.instance.doc(path);
          }
          break;
        case 'bytes':
          final encoded = map['base64'];
          if (encoded is String && map.length == 2) {
            try {
              return Uint8List.fromList(base64Decode(encoded));
            } on FormatException {
              break;
            }
          }
          break;
      }
      return map.map((key, item) => MapEntry(key, _decodeValue(item)));
    }
    return value;
  }

  static dynamic _encodeValue(dynamic value) {
    if (value is Timestamp) {
      return {
        '__fsmFirestoreType': 'timestamp',
        'value': value.toDate().toUtc().toIso8601String(),
      };
    }
    if (value is GeoPoint) {
      return {
        '__fsmFirestoreType': 'geoPoint',
        'latitude': value.latitude,
        'longitude': value.longitude,
      };
    }
    if (value is DocumentReference) {
      return {'__fsmFirestoreType': 'reference', 'path': value.path};
    }
    if (value is Uint8List) {
      return {'__fsmFirestoreType': 'bytes', 'base64': base64Encode(value)};
    }
    if (value is DateTime) {
      return {
        '__fsmFirestoreType': 'timestamp',
        'value': value.toUtc().toIso8601String(),
      };
    }
    if (value is List) return value.map(_encodeValue).toList(growable: false);
    if (value is Map) {
      return value.map(
        (key, item) => MapEntry(key.toString(), _encodeValue(item)),
      );
    }
    return value;
  }

  Future<Map<String, dynamic>> getDocument(String path) async {
    final result = await callFsmBackend('primaryGetDocument', {'path': path});
    final document = result['document'];
    if (document is! Map)
      throw const FormatException('Invalid record response.');
    return Map<String, dynamic>.from(_decodeValue(document) as Map);
  }

  Future<Map<String, dynamic>> getOwnProfile() async {
    try {
      final result = await callFsmBackend(
        'primaryGetOwnProfile',
        const {},
      ).timeout(const Duration(seconds: 12));
      final document = result['document'];
      if (document is! Map) {
        throw const FormatException('Invalid account response.');
      }
      return Map<String, dynamic>.from(_decodeValue(document) as Map);
    } catch (primaryError, primaryStackTrace) {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) {
        Error.throwWithStackTrace(primaryError, primaryStackTrace);
      }
      try {
        // Keep sign-in available if the MySQL profile mirror is temporarily
        // unavailable. Firestore rules permit an account to read only its own
        // active profile; the rest of the portal remains MySQL-backed.
        final snapshot = await FirebaseFirestore.instance
            .collection('users')
            .doc(uid)
            .get()
            .timeout(const Duration(seconds: 12));
        final profile = snapshot.data();
        if (!snapshot.exists || profile == null) {
          Error.throwWithStackTrace(primaryError, primaryStackTrace);
        }
        return {'id': uid, 'data': profile};
      } catch (_) {
        Error.throwWithStackTrace(primaryError, primaryStackTrace);
      }
    }
  }

  Stream<Map<String, dynamic>?> watchDocument({
    required String path,
    Duration refreshInterval = const Duration(seconds: 15),
  }) async* {
    while (true) {
      try {
        yield await getDocument(path);
      } catch (error, stackTrace) {
        yield* Stream<Map<String, dynamic>?>.error(error, stackTrace);
      }
      await Future<void>.delayed(refreshInterval);
    }
  }

  Stream<Map<String, dynamic>?> watchOwnProfile({
    Duration refreshInterval = const Duration(seconds: 15),
  }) async* {
    while (true) {
      try {
        yield await getOwnProfile();
      } catch (error, stackTrace) {
        yield* Stream<Map<String, dynamic>?>.error(error, stackTrace);
      }
      await Future<void>.delayed(refreshInterval);
    }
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
      'filters': _encodeValue(filters),
      if (orderBy != null) 'orderBy': orderBy,
      'descending': descending,
      'limit': limit,
      'offset': offset,
    });
    final rows = result['documents'];
    if (rows is! List) throw const FormatException('Invalid records response.');
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(_decodeValue(row) as Map))
        .toList(growable: false);
  }

  Stream<List<Map<String, dynamic>>> watchQuery({
    required String collectionPath,
    List<Map<String, dynamic>> filters = const [],
    String? orderBy,
    bool descending = false,
    int limit = 100,
    Duration refreshInterval = const Duration(seconds: 15),
  }) async* {
    while (true) {
      try {
        yield await query(
          collectionPath: collectionPath,
          filters: filters,
          orderBy: orderBy,
          descending: descending,
          limit: limit,
        );
      } catch (error, stackTrace) {
        yield* Stream<List<Map<String, dynamic>>>.error(error, stackTrace);
      }
      await Future<void>.delayed(refreshInterval);
    }
  }

  Future<Map<String, dynamic>> submitEvent({
    required String eventId,
    required String type,
    required DateTime occurredAt,
    required Map<String, dynamic> payload,
  }) => callFsmBackend('primarySyncEvent', {
    'event': _encodeValue({
      'eventId': eventId,
      'type': type,
      'occurredAt': occurredAt.toUtc().toIso8601String(),
      'payload': payload,
    }),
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
      'mutations': _encodeValue(mutations),
    });
    final rows = result['results'];
    if (rows is! List) throw const FormatException('Invalid update response.');
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(_decodeValue(row) as Map))
        .toList(growable: false);
  }
}

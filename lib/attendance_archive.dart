import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

/// Save the original punch in the audit before changing its daily slot.
/// The caller removes or replaces the slot in the same transaction.
Future<void> archiveAttendancePunch(
  Transaction transaction,
  DocumentSnapshot<Map<String, dynamic>> punch, {
  required String actorUid,
  required String clearRequestId,
}) async {
  final original = punch.data();
  if (original == null) throw StateError('This punch could not be found.');
  final archiveRef = punch.reference.firestore
      .collection('attendanceArchives')
      .doc(punch.id);
  final archive = await transaction.get(archiveRef);
  writeAttendanceArchive(
    transaction,
    punch,
    archive,
    actorUid: actorUid,
    clearRequestId: clearRequestId,
  );
}

void writeAttendanceArchive(
  Transaction transaction,
  DocumentSnapshot<Map<String, dynamic>> punch,
  DocumentSnapshot<Map<String, dynamic>> existing, {
  required String actorUid,
  required String clearRequestId,
}) {
  final original = punch.data()!;
  final archiveRef = existing.reference;
  final archive = existing.data();
  transaction.set(archiveRef, {
    'userId': original['userId'],
    'workDate': original['workDate'],
    'eventType': original['eventType'],
    'latest': {
      'punch': original,
      'archivedAt': FieldValue.serverTimestamp(),
      'archivedByUid': actorUid,
      'clearRequestId': clearRequestId,
    },
    'history': [
      if (archive != null) ...[
        ...archive['history'] as List,
        archive['latest'],
      ],
    ],
  });
}

Future<bool> recordEmployeeAttendance(
  DocumentReference<Map<String, dynamic>> reference,
  Map<String, dynamic> values,
) async {
  try {
    if (values['networkStatus'] != 'offline') {
      return await reference.firestore.runTransaction((transaction) async {
        final previous = await transaction.get(reference);
        if (previous.exists) {
          if (previous.data()?['voided'] != true) return false;
          await archiveAttendancePunch(
            transaction,
            previous,
            actorUid: values['userId'] as String,
            clearRequestId:
                previous.data()?['voidRequestId'] as String? ?? 'legacy_clear',
          );
        }
        transaction.set(reference, values);
        return true;
      });
    }
    final pendingWrite = reference.set(values);
    unawaited(
      pendingWrite.then<void>((_) {}, onError: (Object _, StackTrace __) {}),
    );
    try {
      await pendingWrite.timeout(const Duration(seconds: 2));
      return true;
    } on TimeoutException {
      // Firestore's persistent Android cache accepts the write locally and
      // queues it for idempotent server synchronization after reconnect.
      final cached = await reference
          .get(const GetOptions(source: Source.cache))
          .catchError(
            (_) => throw TimeoutException(
              'Local attendance write was not available.',
            ),
          );
      final data = cached.data();
      if (data != null &&
          data['userId'] == values['userId'] &&
          data['workDate'] == values['workDate'] &&
          data['eventType'] == values['eventType'] &&
          data['voided'] != true) {
        return true;
      }
      rethrow;
    }
  } on FirebaseException catch (error) {
    if (error.code != 'permission-denied') rethrow;
    // A prior attempt may have succeeded, or an older admin build may have
    // cleared the slot by marking it voided. Keep any existing punch intact.
    try {
      return await reference.firestore.runTransaction((transaction) async {
        final existing = await transaction.get(reference);
        final data = existing.data();
        if (data == null ||
            data['userId'] != values['userId'] ||
            data['workDate'] != values['workDate'] ||
            data['eventType'] != values['eventType']) {
          throw error;
        }
        if (data['voided'] != true) return false;
        await archiveAttendancePunch(
          transaction,
          existing,
          actorUid: values['userId'] as String,
          clearRequestId: data['voidRequestId'] as String? ?? 'legacy_clear',
        );
        transaction.set(reference, values);
        return true;
      });
    } on FirebaseException {
      throw error;
    }
  }
}

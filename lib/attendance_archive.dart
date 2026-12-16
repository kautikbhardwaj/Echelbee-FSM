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

enum AttendanceWriteResult { recorded, alreadyRecorded, queuedOffline }

Future<AttendanceWriteResult> recordEmployeeAttendance(
  DocumentReference<Map<String, dynamic>> reference,
  Map<String, dynamic> values,
) async {
  final expectedCapture = values['capturedAt'];

  bool isSamePunch(Map<String, dynamic>? data) =>
      data != null &&
      data['userId'] == values['userId'] &&
      data['workDate'] == values['workDate'] &&
      data['eventType'] == values['eventType'] &&
      data['voided'] != true &&
      data['capturedAt'] == expectedCapture;

  Future<AttendanceWriteResult> queueOffline() async {
    final cached = await reference
        .get(const GetOptions(source: Source.cache))
        .catchError(
          (Object _) => throw StateError(
            'Attendance could not be checked on this device. Reconnect and try again.',
          ),
        );
    final existing = cached.data();
    if (existing != null) {
      if (isSamePunch(existing)) {
        return cached.metadata.hasPendingWrites
            ? AttendanceWriteResult.queuedOffline
            : AttendanceWriteResult.recorded;
      }
      if (existing['voided'] != true) {
        return AttendanceWriteResult.alreadyRecorded;
      }
      throw StateError(
        'This attendance entry was cleared by Admin. Reconnect before recording it again.',
      );
    }

    final capturedAt = values['capturedAt'];
    if (capturedAt is! Timestamp) {
      throw StateError('The punch time could not be saved. Please try again.');
    }
    final offlineValues = <String, dynamic>{
      ...values,
      'networkStatus': 'offline',
      // Firestore rules accept a device timestamp only for a queued offline
      // punch. Server timestamps are still used for createdAt on sync.
      'eventAt': capturedAt,
    };
    final pendingWrite = reference.set(offlineValues);
    unawaited(
      pendingWrite.then<void>((_) {}, onError: (Object _, StackTrace __) {}),
    );
    try {
      await pendingWrite.timeout(const Duration(seconds: 4));
      return AttendanceWriteResult.queuedOffline;
    } on TimeoutException {
      final local = await reference
          .get(const GetOptions(source: Source.cache))
          .catchError(
            (Object _) => throw StateError(
              'The punch is queued on this device but could not be confirmed. Keep the app installed and reconnect.',
            ),
          );
      if (isSamePunch(local.data())) {
        return local.metadata.hasPendingWrites
            ? AttendanceWriteResult.queuedOffline
            : AttendanceWriteResult.recorded;
      }
      rethrow;
    }
  }

  try {
    if (values['networkStatus'] == 'offline') return await queueOffline();
    try {
      return await reference.firestore
          .runTransaction((transaction) async {
            final previous = await transaction.get(reference);
            if (previous.exists) {
              if (previous.data()?['voided'] != true) {
                return AttendanceWriteResult.alreadyRecorded;
              }
              await archiveAttendancePunch(
                transaction,
                previous,
                actorUid: values['userId'] as String,
                clearRequestId:
                    previous.data()?['voidRequestId'] as String? ??
                    'legacy_clear',
              );
            }
            transaction.set(reference, values);
            return AttendanceWriteResult.recorded;
          })
          .timeout(const Duration(seconds: 15));
    } on FirebaseException catch (error) {
      if (!{
        'unavailable',
        'deadline-exceeded',
        'network-request-failed',
      }.contains(error.code))
        rethrow;
      return await queueOffline();
    } on TimeoutException {
      // A transaction timeout can occur while the phone is switching
      // networks. The deterministic punch slot makes this queued retry
      // idempotent; its captured time remains the original tap time.
      return await queueOffline();
    }
  } on FirebaseException catch (error) {
    if (error.code != 'permission-denied') rethrow;
    // A prior attempt may have succeeded, or an older admin build may have
    // cleared the slot by marking it voided. Keep any existing punch intact.
    try {
      return await reference.firestore.runTransaction<AttendanceWriteResult>((
        transaction,
      ) async {
        final existing = await transaction.get(reference);
        final data = existing.data();
        if (data == null ||
            data['userId'] != values['userId'] ||
            data['workDate'] != values['workDate'] ||
            data['eventType'] != values['eventType']) {
          throw error;
        }
        if (data['voided'] != true) {
          return AttendanceWriteResult.alreadyRecorded;
        }
        await archiveAttendancePunch(
          transaction,
          existing,
          actorUid: values['userId'] as String,
          clearRequestId: data['voidRequestId'] as String? ?? 'legacy_clear',
        );
        transaction.set(reference, values);
        return AttendanceWriteResult.recorded;
      });
    } on FirebaseException {
      throw error;
    }
  }
}

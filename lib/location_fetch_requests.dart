import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

class LocationFetchReceipt {
  const LocationFetchReceipt({
    required this.attempt,
    required this.requestId,
    required this.failureThreshold,
    required this.responseWindow,
  });
  final int attempt;
  final String requestId;
  final int failureThreshold;
  final Duration responseWindow;
}

/// Creates one auditable manual location request for an employee.
/// The daily count is informational. Failure alerts use the consecutive
/// failure counter, which resets only after a successful fix.
Future<LocationFetchReceipt> requestEmployeeLocationFix({
  required FirebaseFirestore firestore,
  required String employeeUid,
  required String administratorUid,
}) async {
  final reference = firestore.collection('locationRequests').doc(employeeUid);
  final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
  var date =
      '${now.year.toString().padLeft(4, '0')}-'
      '${now.month.toString().padLeft(2, '0')}-'
      '${now.day.toString().padLeft(2, '0')}';
  final overrideSnapshot = await firestore
      .collection('locationOverrides')
      .doc(employeeUid)
      .get()
      .timeout(const Duration(seconds: 12));
  final overrideValues = overrideSnapshot.data() ?? const <String, dynamic>{};
  final enabled = overrideValues['enabledAt'];
  final expires = overrideValues['expiresAt'];
  final overrideDay = overrideValues['workDate'];
  if (overrideValues['status'] == 'active' &&
      enabled is Timestamp &&
      expires is Timestamp &&
      expires.compareTo(Timestamp.now()) > 0 &&
      expires.toDate().difference(enabled.toDate()) <=
          const Duration(hours: 24) &&
      overrideDay is String &&
      RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(overrideDay)) {
    date = overrideDay;
  }
  final attendance = await firestore
      .collection('attendance')
      .where('userId', isEqualTo: employeeUid)
      .where('workDate', isEqualTo: date)
      .get()
      .timeout(const Duration(seconds: 12));
  final activeCheckIn = attendance.docs.any(
    (doc) =>
        doc.data()['eventType'] == 'checkIn' && doc.data()['voided'] != true,
  );
  final checkedOut = attendance.docs.any(
    (doc) =>
        doc.data()['eventType'] == 'checkOut' && doc.data()['voided'] != true,
  );
  var allowedWindow = activeCheckIn && !checkedOut;
  if (activeCheckIn && checkedOut) {
    final values = overrideValues;
    final enabledAt = values['enabledAt'];
    final expiresAt = values['expiresAt'];
    final checkOutAt = attendance.docs
        .where((doc) => doc.data()['eventType'] == 'checkOut')
        .map((doc) => doc.data()['eventAt'])
        .whereType<Timestamp>()
        .firstOrNull;
    allowedWindow =
        values['status'] == 'active' &&
        values['workDate'] == date &&
        values['attendanceSessionId'] == '${employeeUid}_$date' &&
        enabledAt is Timestamp &&
        expiresAt is Timestamp &&
        checkOutAt != null &&
        enabledAt.compareTo(checkOutAt) < 0 &&
        expiresAt.compareTo(Timestamp.now()) > 0 &&
        expiresAt.compareTo(
              Timestamp.fromDate(
                enabledAt.toDate().add(const Duration(hours: 24)),
              ),
            ) <=
            0;
  }
  if (!allowedWindow) {
    throw StateError('Location can only be fetched during an active shift.');
  }
  final random = Random.secure();
  final requestId = List<int>.generate(
    16,
    (_) => random.nextInt(256),
  ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  final settingsReference = firestore
      .collection('appSettings')
      .doc('organization');

  final result = await firestore
      .runTransaction<(int, int, Duration)>((transaction) async {
        final snapshot = await transaction.get(reference);
        final settingsSnapshot = await transaction.get(settingsReference);
        final data = snapshot.data() ?? const <String, dynamic>{};
        final settings = settingsSnapshot.data() ?? const <String, dynamic>{};
        final failureThreshold =
            ((settings['locationFailureThreshold'] as num?)?.toInt() ?? 3)
                .clamp(1, 10)
                .toInt();
        final responseSeconds =
            ((settings['locationRequestTimeoutSeconds'] as num?)?.toInt() ?? 45)
                .clamp(5, 300)
                .toInt();
        final previousDate = data['attemptDate'] as String?;
        if (data['status'] == 'pending') {
          throw StateError(
            'A location request is already waiting for this employee’s phone.',
          );
        }
        final previousCount = data['attemptCount'] as int? ?? 0;
        final attempt = previousDate == date ? previousCount + 1 : 1;
        final failureCount = data['consecutiveFailureCount'] as int? ?? 0;

        final history = firestore
            .collection('locationRequestEvents')
            .doc(requestId);

        transaction.set(reference, {
          'userId': employeeUid,
          'requestId': requestId,
          'status': 'pending',
          'requestedByUid': administratorUid,
          'requestedAt': FieldValue.serverTimestamp(),
          'attemptCount': attempt,
          'attemptDate': date,
          'timeoutSeconds': responseSeconds,
          'consecutiveFailureCount': failureCount.clamp(0, 10),
          'failureThreshold': failureThreshold,
          'failureSequence':
              failureCount > 0 && data['failureSequence'] is String
              ? data['failureSequence']
              : '${date}_$requestId',
        });
        transaction.set(history, {
          'userId': employeeUid,
          'requestId': requestId,
          'requestedByUid': administratorUid,
          'attemptNumber': attempt,
          'attemptDate': date,
          'timeoutSeconds': responseSeconds,
          'status': 'pending',
          'requestedAt': FieldValue.serverTimestamp(),
          'createdAt': FieldValue.serverTimestamp(),
        });
        return (attempt, failureThreshold, Duration(seconds: responseSeconds));
      })
      .timeout(const Duration(seconds: 15));
  return LocationFetchReceipt(
    attempt: result.$1,
    requestId: requestId,
    failureThreshold: result.$2,
    responseWindow: result.$3,
  );
}

String _indiaDateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// Retries delivery for an existing location incident. The stable alert ID is
/// retained so the server can deduplicate successful deliveries safely.
Future<bool> retryLocationFailureEmail({
  required String alertId,
  required Map<String, dynamic> alertData,
}) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null ||
      !const {
        'location_not_updated',
        'mobile_data_off',
        'location_services_off',
        'location_permission_denied',
        'calls_permission_denied',
      }.contains(alertData['alertType'])) {
    return false;
  }
  final employeeUid = alertData['userId'];
  if (employeeUid is! String || employeeUid.isEmpty) return false;
  final count = (alertData['denialCount'] as num?)?.toInt() ?? 0;
  final threshold = (alertData['failureThreshold'] as num?)?.toInt() ?? 3;
  final rawAttempts = alertData['failedAttempts'];
  final attempts = rawAttempts is List
      ? rawAttempts
            .whereType<Map>()
            .map((entry) => Map<String, Object?>.from(entry))
            .toList()
      : <Map<String, Object?>>[];
  final indiaNow = DateTime.now().toUtc().add(
    const Duration(hours: 5, minutes: 30),
  );
  return _sendLocationFailureEmail(
    type: alertData['alertType'] as String,
    uid: employeeUid,
    alertId: alertId,
    employeeName: alertData['employeeName'] as String? ?? 'Employee',
    employeeId: alertData['employeeId'] as String? ?? '',
    count: count,
    failureThreshold: threshold,
    failedAttempts: attempts,
    now: indiaNow,
  );
}

Future<bool> _sendLocationFailureEmail({
  required String type,
  required String uid,
  required String alertId,
  required String employeeName,
  required String employeeId,
  required int count,
  required int failureThreshold,
  required List<Map<String, Object?>> failedAttempts,
  required DateTime now,
}) async {
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) return false;
  final token = await user.getIdToken();
  if (token == null || token.isEmpty) return false;
  final timestamp =
      '${_indiaDateKey(now)} '
      '${now.hour.toString().padLeft(2, '0')}:'
      '${now.minute.toString().padLeft(2, '0')}:'
      '${now.second.toString().padLeft(2, '0')} IST';
  final response = await http
      .post(
        Uri.https('echelbee.in', '/fsm-portal/api/support-alert.php'),
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({
          'idToken': token,
          'uid': uid,
          'actorUid': user.uid,
          'alertId': alertId,
          'employeeName': employeeName,
          'employeeId': employeeId,
          'alertType': type,
          'message':
              'Employee monitoring incident: $type. Recorded failure count: $count.',
          'denialCount': count,
          'failureThreshold': failureThreshold,
          'failedAttempts': failedAttempts,
          'occurredAt': timestamp,
        }),
      )
      .timeout(const Duration(seconds: 25));
  // The Firestore support alert remains visible to Admin if email delivery
  // fails; a later retry can use the same deduplicated alert ID.
  if (response.statusCode < 200 || response.statusCode >= 300) return false;
  try {
    return (jsonDecode(response.body) as Map<String, dynamic>)['sent'] == true;
  } on FormatException {
    return false;
  } on TypeError {
    return false;
  }
}

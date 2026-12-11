import 'package:cloud_firestore/cloud_firestore.dart';

import 'attendance_policy.dart';

/// Creates one immutable, idempotent approval request for each complete block
/// of eligible late arrivals in the employee's current India-time month.
/// The request itself never changes leave balances; only an administrator's
/// atomic approval transaction creates a penalty ledger record.
Future<void> proposeLateArrivalPenalty({
  required FirebaseFirestore firestore,
  required String userId,
  required String employeeName,
  required String employeeId,
  required DateTime punchIn,
}) async {
  final indiaPunch = indiaBusinessTime(punchIn);
  if (indiaPunch.weekday == DateTime.sunday) return;
  final period =
      '${indiaPunch.year.toString().padLeft(4, '0')}-'
      '${indiaPunch.month.toString().padLeft(2, '0')}';
  final monthStart = '$period-01';
  final monthEnd =
      '${period}-${DateTime(indiaPunch.year, indiaPunch.month + 1, 0).day.toString().padLeft(2, '0')}';

  final results = await Future.wait([
    firestore.collection('appSettings').doc('organization').get(),
    firestore
        .collection('attendance')
        .where('userId', isEqualTo: userId)
        .where('workDate', isGreaterThanOrEqualTo: monthStart)
        .where('workDate', isLessThanOrEqualTo: monthEnd)
        .get(),
    firestore
        .collection('holidays')
        .where('date', isGreaterThanOrEqualTo: monthStart)
        .where('date', isLessThanOrEqualTo: monthEnd)
        .where('isDeleted', isEqualTo: false)
        .get(),
    firestore
        .collection('leaveRequests')
        .where('userId', isEqualTo: userId)
        .where('status', isEqualTo: 'approved')
        .get(),
  ]);
  final settings =
      (results[0] as DocumentSnapshot<Map<String, dynamic>>).data() ??
      const <String, dynamic>{};
  final startMinute =
      settings['workStartMinute'] as int? ?? standardWorkStartMinute;
  final graceMinutes =
      ((settings['lateArrivalGraceMinutes'] as num?)?.toInt() ?? 0)
          .clamp(0, 180)
          .toInt();
  final every = ((settings['latePenaltyEvery'] as num?)?.toInt() ?? 3)
      .clamp(1, 30)
      .toInt();
  final holidays = (results[2] as QuerySnapshot<Map<String, dynamic>>).docs
      .map((doc) => doc.data()['date'])
      .whereType<String>()
      .toSet();
  final approvedLeave = (results[3] as QuerySnapshot<Map<String, dynamic>>).docs
      .map((doc) => doc.data())
      .toList();
  final punches =
      (results[1] as QuerySnapshot<Map<String, dynamic>>).docs
          .where((doc) => doc.data()['eventType'] == 'checkIn')
          .where(
            (doc) =>
                doc.data()['voided'] != true &&
                (doc.data()['networkStatus'] != 'offline' ||
                    doc.data()['clockApprovedBy'] != null),
          )
          .where((doc) => !_hasApprovedExemption(doc.data()))
          .where((doc) {
            final day = doc.data()['workDate'] as String?;
            if (day == null || holidays.contains(day)) return false;
            final date = DateTime.tryParse(day);
            if (date == null || date.weekday == DateTime.sunday) return false;
            if (_hasApprovedLeaveForDate(approvedLeave, day)) return false;
            final timestamp = doc.data()['eventAt'];
            return timestamp is Timestamp &&
                isLateArrival(
                  timestamp.toDate(),
                  graceMinutes: graceMinutes,
                  startMinute: startMinute,
                );
          })
          .toList()
        ..sort(
          (a, b) => (a.data()['workDate'] as String).compareTo(
            b.data()['workDate'] as String,
          ),
        );

  final completeGroups = lateArrivalPenaltyGroup(punches.length, every: every);
  for (var group = 1; group <= completeGroups; group++) {
    final from = (group - 1) * every;
    final linkedPunches = punches.skip(from).take(every).toList();
    if (linkedPunches.length != every) continue;
    final dates = linkedPunches
        .map((doc) => doc.data()['workDate'] as String)
        .toList();
    final requestId = '${userId}_${period}_late_$group';
    final reference = firestore
        .collection('lateArrivalPenaltyRequests')
        .doc(requestId);
    await firestore.runTransaction((transaction) async {
      final current = await transaction.get(reference);
      if (current.exists) return; // Includes rejected requests: never recreate.
      transaction.set(reference, {
        'userId': userId,
        'employeeName': employeeName,
        'employeeId': employeeId,
        'period': period,
        'groupNumber': group,
        'penaltyDays': 1,
        'leaveType': 'Casual Leave',
        'lateDates': dates,
        'lateAttendanceIds': linkedPunches.map((doc) => doc.id).toList(),
        'graceMinutes': graceMinutes,
        'startMinute': startMinute,
        'status': 'pending',
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }
}

bool _hasApprovedExemption(Map<String, dynamic> row) =>
    row['latePenaltyExempt'] == true ||
    row['officialDutyExempt'] == true ||
    row['attendanceRegularized'] == true ||
    row['adminApprovedException'] == true ||
    row['source'] == 'admin_approved_request' ||
    row['source'] == 'admin_standard_day';

bool _hasApprovedLeaveForDate(List<Map<String, dynamic>> leaves, String date) {
  for (final leave in leaves) {
    if (leave['status'] != 'approved') continue;
    final start = leave['startDate'] as String?;
    final end = leave['endDate'] as String?;
    if (start != null &&
        end != null &&
        start.compareTo(date) <= 0 &&
        end.compareTo(date) >= 0) {
      return true;
    }
  }
  return false;
}

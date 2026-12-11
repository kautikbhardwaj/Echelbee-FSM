import 'package:cloud_firestore/cloud_firestore.dart';

import 'attendance_policy.dart';

DateTime? employeeDate(dynamic value) {
  if (value is Timestamp) {
    final date = value.toDate().toLocal();
    return DateTime(date.year, date.month, date.day);
  }
  if (value is DateTime) return DateTime(value.year, value.month, value.day);
  if (value is String) {
    final date = DateTime.tryParse(value);
    if (date != null) return DateTime(date.year, date.month, date.day);
  }
  return null;
}

String employeeDateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

DateTime? employeeJoiningDate(Map<String, dynamic> profile) =>
    employeeDate(profile['dateOfJoining']) ??
    employeeDate(profile['employmentStartDate']) ??
    employeeDate(profile['createdAt']);

bool employeeAttendanceDateAllowed(DateTime workDate, DateTime? joiningDate) {
  if (joiningDate == null) return true;
  final workDay = DateTime(workDate.year, workDate.month, workDate.day);
  final joiningDay = DateTime(
    joiningDate.year,
    joiningDate.month,
    joiningDate.day,
  );
  return !workDay.isBefore(joiningDay);
}

DateTime? employeeExitDate(Map<String, dynamic> profile) =>
    employeeDate(profile['exitDate']) ??
    employeeDate(profile['employmentEndDate']);

DateTime? employeeExitAccessUntil(Map<String, dynamic> profile) {
  final exitDate = employeeExitDate(profile);
  if (exitDate == null) return null;
  final deadline = employeeExitAccessBoundary(exitDate).toDate();
  final stored = profile['exitAccessUntil'];
  if (stored is Timestamp && stored.toDate().isBefore(deadline)) {
    return stored.toDate();
  }
  return deadline;
}

Timestamp employeeExitDateBoundary(DateTime exitDate) => Timestamp.fromDate(
  DateTime.utc(
    exitDate.year,
    exitDate.month,
    exitDate.day,
  ).subtract(const Duration(hours: 5, minutes: 30)),
);

Timestamp employeeExitAccessBoundary(DateTime exitDate) => Timestamp.fromDate(
  DateTime.utc(
    exitDate.year,
    exitDate.month,
    exitDate.day + 4,
  ).subtract(const Duration(hours: 5, minutes: 30)),
);

bool employeeHasExited(Map<String, dynamic> profile, DateTime now) {
  final exitDate = employeeExitDate(profile);
  if (exitDate == null) return false;
  return indiaBusinessDateKey(now).compareTo(employeeDateKey(exitDate)) >= 0;
}

bool currentEmployee(Map<String, dynamic> profile) =>
    profile['role'] == 'employee' &&
    profile['isDeleted'] != true &&
    !employeeHasExited(profile, DateTime.now());

bool employeeExitGraceIsActive(Map<String, dynamic> profile, DateTime now) {
  if (profile['accountStatus'] == 'disabled' ||
      !employeeHasExited(profile, now)) {
    return false;
  }
  final deadline = employeeExitAccessUntil(profile);
  return deadline != null && now.isBefore(deadline);
}

bool employeeAccessHasExpired(Map<String, dynamic> profile, DateTime now) {
  if (profile['accountStatus'] == 'disabled') return true;
  if (!employeeHasExited(profile, now)) return false;
  final deadline = employeeExitAccessUntil(profile);
  return deadline == null || !now.isBefore(deadline);
}

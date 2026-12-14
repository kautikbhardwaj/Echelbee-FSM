/// Business-time helpers shared by attendance administration and reports.
///
/// This classification is intentionally not shown in the employee interface.
/// Punch timestamps are stored as server timestamps and interpreted in India
/// Standard Time (UTC+05:30), independent of the phone's configured timezone.
const Duration indiaStandardOffset = Duration(hours: 5, minutes: 30);
const int standardWorkStartMinute = 9 * 60 + 30;
const int weekdayWorkEndMinute = 17 * 60 + 45;
const int saturdayFullDayCutoffMinute = 14 * 60 + 30;

DateTime indiaBusinessTime(DateTime timestamp) =>
    timestamp.toUtc().add(indiaStandardOffset);

String indiaBusinessDateKey(DateTime timestamp) {
  final date = indiaBusinessTime(timestamp);
  return '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}

String formatWorkMinute(int minute) =>
    '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';

enum AttendanceClassification {
  inProgress,
  incomplete,
  present,
  fullDay,
  halfDay,
  weeklyOff,
  reviewRequired,
}

/// Mirrors the backend attendance decision for Admin display when a server
/// summary is not available. This is only a read-only fallback; it never
/// writes or replaces the Admin-only Firestore summary.
AttendanceClassification classifyAttendanceForAdmin({
  required DateTime? checkIn,
  required DateTime? checkOut,
  required String expectedWorkDate,
  required DateTime now,
}) {
  final actual = checkOut ?? checkIn;
  if (actual == null) return AttendanceClassification.incomplete;

  final business = indiaBusinessTime(actual);
  final actualDate = _indiaDateKey(business);
  if (actualDate != expectedWorkDate) {
    return AttendanceClassification.reviewRequired;
  }
  if (business.weekday == DateTime.sunday) {
    return AttendanceClassification.weeklyOff;
  }
  if (checkIn == null) return AttendanceClassification.reviewRequired;
  if (checkOut == null) {
    final current = indiaBusinessTime(now);
    return _indiaDateKey(current) == expectedWorkDate &&
            current.hour * 60 + current.minute < weekdayWorkEndMinute
        ? AttendanceClassification.inProgress
        : AttendanceClassification.incomplete;
  }
  if (business.weekday == DateTime.saturday) {
    return classifySaturdayPunchOut(checkOut)!;
  }
  return AttendanceClassification.present;
}

String _indiaDateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// Returns a classification only for Saturday records with a punch-out.
/// A punch-out at or after 2:30 PM IST is a full day.
AttendanceClassification? classifySaturdayPunchOut(DateTime? punchOut) {
  if (punchOut == null) return null;
  final india = indiaBusinessTime(punchOut);
  if (india.weekday != DateTime.saturday) return null;

  final minutesAfterMidnight = india.hour * 60 + india.minute;
  return minutesAfterMidnight >= saturdayFullDayCutoffMinute
      ? AttendanceClassification.fullDay
      : AttendanceClassification.halfDay;
}

bool isLateWeekdayPunchIn(DateTime? punchIn) {
  return isLateArrival(punchIn);
}

/// Classifies a punch using India Standard Time and an administrator-set
/// grace period. Sunday is not treated as a scheduled workday.
bool isLateArrival(
  DateTime? punchIn, {
  int graceMinutes = 0,
  int startMinute = standardWorkStartMinute,
}) {
  if (punchIn == null) return false;
  final india = indiaBusinessTime(punchIn);
  final weekday =
      india.weekday >= DateTime.monday && india.weekday <= DateTime.saturday;
  final safeGrace = graceMinutes.clamp(0, 180);
  return weekday &&
      india.hour * 60 + india.minute + india.second / 60 >
          startMinute + safeGrace;
}

/// Each complete block of eligible late arrivals proposes one leave day.
/// A zero result means no deduction request should be generated.
int lateArrivalPenaltyGroup(int eligibleLateArrivalCount, {int every = 3}) {
  if (eligibleLateArrivalCount < 1 || every < 1) return 0;
  return eligibleLateArrivalCount ~/ every;
}

bool isEarlyWeekdayPunchOut(DateTime? punchOut) {
  if (punchOut == null) return false;
  final india = indiaBusinessTime(punchOut);
  final weekday =
      india.weekday >= DateTime.monday && india.weekday <= DateTime.friday;
  return weekday && india.hour * 60 + india.minute < weekdayWorkEndMinute;
}

import 'package:flutter_test/flutter_test.dart';
import 'package:fsm/attendance_policy.dart';

void main() {
  group('Saturday attendance classification in Asia/Kolkata', () {
    test('2:29 PM is half day', () {
      expect(
        classifySaturdayPunchOut(DateTime.utc(2026, 11, 14, 8, 59)),
        AttendanceClassification.halfDay,
      );
    });

    test('exactly 2:30 PM is full day', () {
      expect(
        classifySaturdayPunchOut(DateTime.utc(2026, 11, 14, 9, 0)),
        AttendanceClassification.fullDay,
      );
    });

    test('2:31 PM is full day', () {
      expect(
        classifySaturdayPunchOut(DateTime.utc(2026, 11, 14, 9, 1)),
        AttendanceClassification.fullDay,
      );
    });

    test('does not classify weekdays or missing punch-outs', () {
      expect(classifySaturdayPunchOut(null), isNull);
      expect(
        classifySaturdayPunchOut(DateTime.utc(2026, 11, 16, 9, 1)),
        isNull,
      );
    });
  });

  group('Admin display fallback classification', () {
    test('classifies weekday completed punches as present', () {
      expect(
        classifyAttendanceForAdmin(
          checkIn: DateTime.utc(2026, 11, 16, 3, 30),
          checkOut: DateTime.utc(2026, 11, 16, 12, 30),
          expectedWorkDate: '2026-11-16',
          now: DateTime.utc(2026, 11, 16, 13),
        ),
        AttendanceClassification.present,
      );
    });

    test('classifies Saturday full day at or after 2:30 PM IST', () {
      expect(
        classifyAttendanceForAdmin(
          checkIn: DateTime.utc(2026, 11, 14, 3, 30),
          checkOut: DateTime.utc(2026, 11, 14, 9),
          expectedWorkDate: '2026-11-14',
          now: DateTime.utc(2026, 11, 14, 12),
        ),
        AttendanceClassification.fullDay,
      );
      expect(
        classifyAttendanceForAdmin(
          checkIn: DateTime.utc(2026, 11, 14, 3, 30),
          checkOut: DateTime.utc(2026, 11, 14, 9, 1),
          expectedWorkDate: '2026-11-14',
          now: DateTime.utc(2026, 11, 14, 12),
        ),
        AttendanceClassification.fullDay,
      );
    });

    test('handles in-progress, incomplete, Sunday, and date mismatch', () {
      expect(
        classifyAttendanceForAdmin(
          checkIn: DateTime.utc(2026, 11, 16, 3, 30),
          checkOut: null,
          expectedWorkDate: '2026-11-16',
          now: DateTime.utc(2026, 11, 16, 12),
        ),
        AttendanceClassification.inProgress,
      );
      expect(
        classifyAttendanceForAdmin(
          checkIn: DateTime.utc(2026, 11, 16, 3, 30),
          checkOut: null,
          expectedWorkDate: '2026-11-16',
          now: DateTime.utc(2026, 11, 16, 12, 30),
        ),
        AttendanceClassification.incomplete,
      );
      expect(
        classifyAttendanceForAdmin(
          checkIn: DateTime.utc(2026, 11, 15, 3, 30),
          checkOut: DateTime.utc(2026, 11, 15, 12, 30),
          expectedWorkDate: '2026-11-15',
          now: DateTime.utc(2026, 11, 15, 13),
        ),
        AttendanceClassification.weeklyOff,
      );
      expect(
        classifyAttendanceForAdmin(
          checkIn: DateTime.utc(2026, 11, 16, 3, 30),
          checkOut: DateTime.utc(2026, 11, 16, 12, 30),
          expectedWorkDate: '2026-11-17',
          now: DateTime.utc(2026, 11, 16, 13),
        ),
        AttendanceClassification.reviewRequired,
      );
    });
  });

  test('business date uses India time rather than the device timezone', () {
    expect(
      indiaBusinessDateKey(DateTime.utc(2026, 11, 15, 20, 0)),
      '2026-11-16',
    );
    // 11:41 PM IST: late-night punches remain assigned to the current
    // business date instead of being filtered under the UTC date.
    expect(
      indiaBusinessDateKey(DateTime.utc(2026, 12, 17, 18, 11)),
      '2026-12-17',
    );
    // Midnight IST rolls over at 18:30 UTC.
    expect(
      indiaBusinessDateKey(DateTime.utc(2026, 12, 17, 18, 30)),
      '2026-12-18',
    );
  });

  test(
    'weekday late and early checks use exact 9:30 AM and 5:45 PM boundaries',
    () {
      expect(isLateWeekdayPunchIn(DateTime.utc(2026, 11, 16, 4, 0)), isFalse);
      expect(isLateWeekdayPunchIn(DateTime.utc(2026, 11, 16, 4, 1)), isTrue);
      expect(
        isEarlyWeekdayPunchOut(DateTime.utc(2026, 11, 16, 12, 15)),
        isFalse,
      );
      expect(
        isEarlyWeekdayPunchOut(DateTime.utc(2026, 11, 16, 12, 14)),
        isTrue,
      );
    },
  );

  test('late arrival penalties are proposed only for complete groups', () {
    expect(lateArrivalPenaltyGroup(0), 0);
    expect(lateArrivalPenaltyGroup(2), 0);
    expect(lateArrivalPenaltyGroup(3), 1);
    expect(lateArrivalPenaltyGroup(8), 2);
    expect(lateArrivalPenaltyGroup(4, every: 2), 2);
  });
}

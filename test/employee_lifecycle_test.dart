import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fsm/employee_lifecycle.dart';

void main() {
  group('employee date handling', () {
    test('joining date prefers date of joining, then legacy fields', () {
      expect(
        employeeJoiningDate({
          'dateOfJoining': '2022-03-04',
          'employmentStartDate': '2021-01-01',
          'createdAt': Timestamp.fromDate(DateTime(2020, 1, 1)),
        }),
        DateTime(2022, 3, 4),
      );
      expect(
        employeeJoiningDate({'employmentStartDate': '2021-01-01'}),
        DateTime(2021, 1, 1),
      );
      expect(
        employeeJoiningDate({
          'createdAt': Timestamp.fromDate(DateTime(2020, 1, 1)),
        }),
        DateTime(2020, 1, 1),
      );
    });

    test('formats date keys with leading zeroes', () {
      expect(employeeDateKey(DateTime(2026, 2, 3)), '2026-02-03');
    });

    test('attendance date cannot be before the joining date', () {
      final joiningDate = DateTime(2026, 11, 20);
      expect(
        employeeAttendanceDateAllowed(DateTime(2026, 11, 19), joiningDate),
        isFalse,
      );
      expect(
        employeeAttendanceDateAllowed(DateTime(2026, 11, 20, 23), joiningDate),
        isTrue,
      );
      expect(
        employeeAttendanceDateAllowed(DateTime(2026, 11, 19), null),
        isTrue,
      );
    });
  });

  group('exit access boundaries in India time', () {
    final profile = <String, dynamic>{
      'accountStatus': 'active',
      'exitDate': '2026-11-20',
    };

    test('converts exit date midnight IST to UTC exactly', () {
      expect(
        employeeExitDateBoundary(DateTime(2026, 11, 20))
            .toDate()
            .millisecondsSinceEpoch,
        DateTime.utc(2026, 11, 19, 18, 30).millisecondsSinceEpoch,
      );
    });

    test(
      'grants four days of post-exit access and ends it at midnight IST',
      () {
        final deadline = employeeExitAccessBoundary(DateTime(2026, 11, 20))
            .toDate();
        expect(
          deadline.millisecondsSinceEpoch,
          DateTime.utc(2026, 11, 23, 18, 30).millisecondsSinceEpoch,
        );
        expect(
          employeeExitGraceIsActive(profile, DateTime.utc(2026, 11, 21)),
          isTrue,
        );
        expect(employeeExitGraceIsActive(profile, deadline), isFalse);
        expect(employeeAccessHasExpired(profile, deadline), isTrue);
      },
    );

    test('disabled accounts never receive exit grace', () {
      expect(
        employeeExitGraceIsActive({
          ...profile,
          'accountStatus': 'disabled',
        }, DateTime.utc(2026, 11, 21)),
        isFalse,
      );
    });
  });
}

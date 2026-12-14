import 'dart:io';

import 'package:fsm/payroll_payslip.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('finalized ledger payslips never recalculate or prorate the saved amounts twice', () {
    final rows = buildOptionAPayslipRows({
      'finalized': true,
      'username': 'test_employee',
      'employeeName': 'Synthetic Employee',
      'employeeId': 'TEST-61',
      'period': '2026-10',
      'baseMonthlySalary': 27000,
      'monthlyGrossEarnings': 27000,
      'monthlyDeductions': 0,
      'monthBasisDays': 27,
      'activeDays': 27,
      'paidBasisDays': 23,
      'unpaidLeaveDays': 4,
      'grossPay': 27000,
      'deductionPay': 4000,
      'netPay': 23000,
      'earningsBreakdown': [
        {'label': 'Basic', 'amount': 27000},
      ],
      'deductionsBreakdown': [
        {'label': 'Approved unpaid leave', 'amount': 4000},
      ],
    });
    expect(
      rows.any(
        (row) => row.contains('USERNAME') && row.contains('test_employee'),
      ),
      isTrue,
    );
    expect(
      rows.firstWhere((row) => row.first == 'Gross Earnings'),
      containsAll(['27,000.00', '4,000.00']),
    );
    expect(
      rows.firstWhere((row) => row.first == 'NET SALARY PAYABLE').last,
      'INR 23,000.00',
    );
  });

  group('payroll calculation', () {
    test('full-month employee receives the configured gross amount', () {
      final result = calculatePayrollProration(
        monthlyGross: 31000,
        monthlyDeductions: 0,
        basisDays: 27,
        activeDays: 27,
        unpaidLeaveDays: 0,
      );

      expect(result.paidDays, 27);
      expect(result.grossPay, 31000);
      expect(result.deductionPay, 0);
      expect(result.netPay, 31000);
    });

    test('four unpaid workdays reduce a ₹31,000 gross across 27 days', () {
      final result = calculatePayrollProration(
        monthlyGross: 31000,
        monthlyDeductions: 0,
        basisDays: 27,
        activeDays: 27,
        unpaidLeaveDays: 4,
      );

      expect(result.paidDays, 23);
      expect(result.grossPay, 26407.41);
      expect(result.netPay, 26407.41);
    });

    test('gross and deductions are both prorated by paid basis days', () {
      final result = calculatePayrollProration(
        monthlyGross: 31000,
        monthlyDeductions: 1000,
        basisDays: 27,
        activeDays: 27,
        unpaidLeaveDays: 4,
      );

      expect(result.grossPay, 26407.41);
      expect(result.deductionPay, 851.85);
      expect(result.netPay, 25555.56);
    });
  });

  test('leave snapshot separates paid leave and approved unpaid leave', () {
    final rows = buildLeaveBalanceSnapshot(
      joiningDate: DateTime(2026, 5, 1),
      periodStart: DateTime(2026, 10, 1),
      periodEnd: DateTime(2026, 10, 31),
      monthlyAccrual: const {'Casual Leave': 1.08, 'Sick Leave': 0.58},
      annualEntitlements: const {'Annual Leave': 7},
      approvedLeaves: const [
        {
          'status': 'approved',
          'leaveType': 'Casual Leave',
          'startDate': '2026-10-05',
          'endDate': '2026-10-08',
        },
        {
          'status': 'approved',
          'leaveType': 'Unpaid Leave',
          'startDate': '2026-10-12',
          'endDate': '2026-10-15',
        },
      ],
      holidays: const {},
    );

    final casual = rows.firstWhere((row) => row.name == 'Casual Leave');
    final unpaid = rows.firstWhere((row) => row.name == 'Unpaid Leave');
    expect(casual.opening, 4.32);
    expect(casual.due, 1.08);
    expect(casual.taken, 4);
    expect(casual.closing, 1.4);
    expect(unpaid.unpaid, 4);
  });

  test(
    'approved late penalties carry forward and preserve negative balances',
    () {
      final rows = buildLeaveBalanceSnapshot(
        joiningDate: DateTime(2026, 9, 1),
        periodStart: DateTime(2026, 10, 1),
        periodEnd: DateTime(2026, 10, 31),
        monthlyAccrual: const {'Casual Leave': 1.08, 'Sick Leave': 0.58},
        annualEntitlements: const {},
        approvedLeaves: const [],
        holidays: const {},
        approvedLatePenalties: const [
          {'period': '2026-10', 'penaltyDays': 2},
        ],
      );
      final casual = rows.firstWhere((row) => row.name == 'Casual Leave');
      expect(casual.due, 1.08);
      expect(casual.latePenaltyDays, 2);
      expect(casual.closing, -0.92);
      expect(casual.unpaid, 0.92);
      expect(casual.latePenaltyUnpaidDays, 0.92);

      final nextMonth = buildLeaveBalanceSnapshot(
        joiningDate: DateTime(2026, 9, 1),
        periodStart: DateTime(2026, 11, 1),
        periodEnd: DateTime(2026, 11, 30),
        monthlyAccrual: const {'Casual Leave': 1.08, 'Sick Leave': 0.58},
        annualEntitlements: const {},
        approvedLeaves: const [],
        holidays: const {},
        approvedLatePenalties: const [
          {'period': '2026-10', 'penaltyDays': 2},
        ],
      );
      final nextCasual = nextMonth.firstWhere(
        (row) => row.name == 'Casual Leave',
      );
      expect(nextCasual.opening, -0.92);
      expect(nextCasual.closing, 0.16);
      expect(nextCasual.latePenaltyDays, 0);
    },
  );

  test('late penalty excess follows the admin payroll policy', () {
    expect(
      payrollUnpaidDayCount(
        totalUnpaidLeaveDays: 4.92,
        latePenaltyUnpaidDays: 0.92,
        latePenaltyPolicy: 'automatic_lop',
      ),
      4.92,
    );
    expect(
      payrollUnpaidDayCount(
        totalUnpaidLeaveDays: 4.92,
        latePenaltyUnpaidDays: 0.92,
        latePenaltyPolicy: 'manual_review',
      ),
      4,
    );
  });

  test('amount in words uses Indian numbering and paise', () {
    expect(
      amountInIndianRupeesWords(60340),
      'Rupees Sixty Thousand Three Hundred Forty Only',
    );
    expect(
      amountInIndianRupeesWords(26407.41),
      'Rupees Twenty Six Thousand Four Hundred Seven and Forty One Paise Only',
    );
  });

  test(
    'Option A export includes itemized salary, leave table, and net words',
    () {
      final rows = buildOptionAPayslipRows(_syntheticPayslip());
      final cells = rows.expand((row) => row).join(' | ');

      expect(cells, contains('SALARY SLIP'));
      expect(cells, contains('Basic'));
      expect(cells, contains('House Rent Allowance'));
      expect(cells, contains('Provident Fund'));
      expect(cells, contains('Gross Earnings'));
      expect(cells, contains('Total Deductions'));
      expect(cells, contains('NET SALARY PAYABLE'));
      expect(cells, contains('Rupees Twenty Six Thousand Four Hundred Seven'));
      expect(cells, contains('Casual Leave'));
      expect(cells, contains('Unpaid Leave'));
    },
  );

  test('Option A PDF is generated and can be saved as QA evidence', () async {
    final bytes = await buildOptionAPayslipPdf(_syntheticPayslip());
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(bytes.length, greaterThan(5000));

    final output = Platform.environment['FSM_PAYSLIP_QA_OUTPUT'];
    if (output != null && output.isNotEmpty) {
      final directory = Directory(output)..createSync(recursive: true);
      await File('${directory.path}/synthetic_option_a_payslip.pdf')
          .writeAsBytes(bytes);
    }
  });
}

Map<String, Object?> _syntheticPayslip() => {
  'period': '2026-10',
  'employeeName': 'QA Synthetic Employee',
  'employeeId': 'QA-EMP-001',
  'baseMonthlySalary': 31000,
  'monthlyGross': 31000,
  'monthlyGrossEarnings': 31000,
  'monthlyDeductions': 0,
  'salaryBasis': 'scheduled_workdays',
  'monthBasisDays': 27,
  'activeDays': 27,
  'unpaidLeaveDays': 4,
  'netPay': 26407.41,
  'status': 'processed',
  'earningsBreakdown': const [
    {'label': 'Basic', 'amount': 15000, 'kind': 'earning'},
    {'label': 'House Rent Allowance', 'amount': 9000, 'kind': 'earning'},
    {'label': 'Special Allowance', 'amount': 3000, 'kind': 'earning'},
    {'label': 'Uniform Allowance', 'amount': 1000, 'kind': 'earning'},
    {'label': 'Medical Allowance', 'amount': 1000, 'kind': 'earning'},
    {'label': 'Conveyance Allowance', 'amount': 1000, 'kind': 'earning'},
    {'label': 'Communication Allowance', 'amount': 1000, 'kind': 'earning'},
    {'label': 'Incentive', 'amount': 0, 'kind': 'earning'},
    {'label': 'Value Addition Recognition', 'amount': 0, 'kind': 'earning'},
    {'label': 'Others', 'amount': 0, 'kind': 'earning'},
  ],
  'deductionsBreakdown': const [
    {'label': 'Provident Fund', 'amount': 0, 'kind': 'deduction'},
    {'label': 'ESIC', 'amount': 0, 'kind': 'deduction'},
    {'label': 'Imprest Adjustment', 'amount': 0, 'kind': 'deduction'},
    {'label': 'Social Security', 'amount': 0, 'kind': 'deduction'},
    {'label': 'Others', 'amount': 0, 'kind': 'deduction'},
  ],
  'leaveBalanceSnapshot': const [
    {
      'name': 'Casual Leave',
      'opening': 4.32,
      'due': 1.08,
      'taken': 4,
      'adjustment': 0,
      'unpaid': 0,
      'closing': 1.4,
    },
    {
      'name': 'Unpaid Leave',
      'opening': 0,
      'due': 0,
      'taken': 0,
      'adjustment': 0,
      'unpaid': 4,
      'closing': 0,
    },
  ],
};

import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

class PayrollProration {
  const PayrollProration({
    required this.basisDays,
    required this.paidDays,
    required this.grossPay,
    required this.deductionPay,
    required this.netPay,
  });

  final int basisDays;
  final num paidDays;
  final double grossPay;
  final double deductionPay;
  final double netPay;
}

double payrollUnpaidDayCount({
  required double totalUnpaidLeaveDays,
  required double latePenaltyUnpaidDays,
  required String latePenaltyPolicy,
}) {
  final excludedPenaltyDays = latePenaltyPolicy == 'manual_review'
      ? latePenaltyUnpaidDays
      : 0.0;
  return (totalUnpaidLeaveDays - excludedPenaltyDays)
      .clamp(0, double.infinity)
      .toDouble();
}

PayrollProration calculatePayrollProration({
  required double monthlyGross,
  required double monthlyDeductions,
  required int basisDays,
  required int activeDays,
  required num unpaidLeaveDays,
  double adjustment = 0,
}) {
  final safeBasis = basisDays < 0 ? 0 : basisDays;
  final paidDays = (activeDays - unpaidLeaveDays).clamp(0, safeBasis);
  final factor = safeBasis == 0 ? 0.0 : paidDays / safeBasis;
  final grossPay = _roundMoney(monthlyGross * factor);
  final deductionPay = _roundMoney(monthlyDeductions * factor);
  return PayrollProration(
    basisDays: safeBasis,
    paidDays: paidDays,
    grossPay: grossPay,
    deductionPay: deductionPay,
    netPay: _roundMoney(
      (grossPay - deductionPay + adjustment).clamp(0, double.infinity),
    ),
  );
}

class LeaveBalanceLine {
  const LeaveBalanceLine({
    required this.name,
    required this.opening,
    required this.due,
    required this.taken,
    required this.adjustment,
    required this.latePenaltyDays,
    required this.latePenaltyUnpaidDays,
    required this.unpaid,
    required this.closing,
  });

  final String name;
  final double opening;
  final double due;
  final double taken;
  final double adjustment;
  final double latePenaltyDays;
  final double latePenaltyUnpaidDays;
  final double unpaid;
  final double closing;

  Map<String, Object> toMap() => {
    'name': name,
    'opening': opening,
    'due': due,
    'taken': taken,
    'adjustment': adjustment,
    'latePenaltyDays': latePenaltyDays,
    'latePenaltyUnpaidDays': latePenaltyUnpaidDays,
    'unpaid': unpaid,
    'closing': closing,
  };
}

List<LeaveBalanceLine> buildLeaveBalanceSnapshot({
  required DateTime joiningDate,
  required DateTime periodStart,
  required DateTime periodEnd,
  DateTime? exitDate,
  required Map<String, double> monthlyAccrual,
  required Map<String, double> annualEntitlements,
  required List<Map<String, Object?>> approvedLeaves,
  required Set<String> holidays,
  Map<String, double> carryForwardCaps = const {},
  double approvedLatePenaltyDays = 0,
  List<Map<String, Object?>> approvedLatePenalties = const [],
}) {
  final joined = _dateOnly(joiningDate);
  final start = _dateOnly(periodStart);
  final selectedEnd = _dateOnly(periodEnd);
  final activeEnd = exitDate == null || _dateOnly(exitDate).isAfter(selectedEnd)
      ? selectedEnd
      : _dateOnly(exitDate);
  final priorEnd = start.subtract(const Duration(days: 1));
  final currentPeriod = _dateKey(start).substring(0, 7);
  final monthlyTypes = const ['Casual Leave', 'Sick Leave'];
  final annualTypes = annualEntitlements.entries
      .where((entry) => entry.value > 0)
      .map((entry) => entry.key)
      .toList();
  final observedTypes = approvedLeaves
      .map((row) => row['leaveType']?.toString() ?? '')
      .where((type) => type.isNotEmpty)
      .toSet();
  final balanceTypes = <String>{
    ...monthlyTypes,
    ...annualTypes.where((type) => !monthlyTypes.contains(type)),
    if (observedTypes.contains('Special Paid Leave')) 'Special Paid Leave',
    if (observedTypes.contains('Annual Leave')) 'Annual Leave',
  };
  final lines = <LeaveBalanceLine>[];

  for (final type in balanceTypes) {
    final rate = monthlyAccrual[type] ?? 0;
    final annual = annualEntitlements[type] ?? 0;
    final penaltiesByPeriod = <String, double>{};
    if (type == 'Casual Leave') {
      for (final penalty in approvedLatePenalties) {
        final period = penalty['period']?.toString() ?? '';
        final amount = (penalty['penaltyDays'] as num?)?.toDouble() ?? 0;
        if (RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(period) && amount > 0) {
          penaltiesByPeriod.update(
            period,
            (current) => current + amount,
            ifAbsent: () => amount,
          );
        }
      }
      if (approvedLatePenaltyDays > 0) {
        penaltiesByPeriod.update(
          currentPeriod,
          (current) => current + approvedLatePenaltyDays,
          ifAbsent: () => approvedLatePenaltyDays,
        );
      }
    }
    double earnedAt(DateTime date) {
      if (date.isBefore(joined)) return 0;
      final months = _completedMonths(joined, date);
      if (annual > 0) return annual * months / 12;
      return rate * months;
    }

    final openingEarned = earnedAt(priorEnd);
    final closingEarned = activeEnd.isBefore(start)
        ? openingEarned
        : earnedAt(activeEnd);
    final takenInPeriod = activeEnd.isBefore(start)
        ? 0
        : _approvedLeaveDays(approvedLeaves, type, start, activeEnd, holidays);
    double balanceThrough(DateTime through) {
      if (through.isBefore(joined)) return 0;
      var balance = 0.0;
      for (var year = joined.year; year <= through.year; year++) {
        if (year > joined.year) {
          final cap = carryForwardCaps[type];
          if (cap != null && balance > cap) balance = cap;
        }
        final yearStart = year == joined.year ? joined : DateTime(year, 1, 1);
        final yearEnd = through.isBefore(DateTime(year, 12, 31))
            ? through
            : DateTime(year, 12, 31);
        if (yearEnd.isBefore(yearStart)) continue;
        final monthsBefore = yearStart.isAfter(joined)
            ? _completedMonths(
                joined,
                yearStart.subtract(const Duration(days: 1)),
              )
            : 0;
        final monthsAfter = _completedMonths(joined, yearEnd);
        final earnedThisYear = annual > 0
            ? annual * (monthsAfter - monthsBefore).clamp(0, 12) / 12
            : rate * (monthsAfter - monthsBefore).clamp(0, 1200);
        balance += earnedThisYear;
        balance -= _approvedLeaveDays(
          approvedLeaves,
          type,
          yearStart,
          yearEnd,
          holidays,
        );
        if (type == 'Casual Leave') {
          final throughPeriod =
              '${yearEnd.year.toString().padLeft(4, '0')}-'
              '${yearEnd.month.toString().padLeft(2, '0')}';
          for (final entry in penaltiesByPeriod.entries) {
            if (entry.key.startsWith('$year-') &&
                entry.key.compareTo(throughPeriod) <= 0) {
              balance -= entry.value;
            }
          }
        }
      }
      return balance;
    }

    final opening = balanceThrough(priorEnd);
    final due = (closingEarned - openingEarned).clamp(0, double.infinity);
    final latePenalty = type == 'Casual Leave'
        ? penaltiesByPeriod[currentPeriod] ?? 0.0
        : 0.0;
    final closing = activeEnd.isBefore(start)
        ? opening
        : balanceThrough(activeEnd);
    final capAdjustment =
        closing - (opening + due - takenInPeriod - latePenalty);
    final availableBeforeUse = opening + due + capAdjustment;
    final unpaidDays = type == 'Special Paid Leave'
        ? 0.0
        : (takenInPeriod +
                  latePenalty -
                  availableBeforeUse.clamp(0, double.infinity))
              .clamp(0, double.infinity)
              .toDouble();
    final latePenaltyUnpaidDays = type == 'Special Paid Leave'
        ? 0.0
        : (latePenalty -
                  (availableBeforeUse - takenInPeriod).clamp(
                    0,
                    double.infinity,
                  ))
              .clamp(0, double.infinity)
              .toDouble();
    lines.add(
      LeaveBalanceLine(
        name: type,
        opening: _roundMoney(opening),
        due: _roundMoney(due.toDouble()),
        taken: takenInPeriod.toDouble() + latePenalty,
        adjustment: _roundMoney(capAdjustment),
        latePenaltyDays: latePenalty,
        latePenaltyUnpaidDays: _roundMoney(latePenaltyUnpaidDays),
        unpaid: _roundMoney(unpaidDays),
        closing: _roundMoney(closing),
      ),
    );
  }

  final unpaid = activeEnd.isBefore(start)
      ? 0
      : _approvedLeaveDays(
          approvedLeaves,
          'Unpaid Leave',
          start,
          activeEnd,
          holidays,
        );
  lines.add(
    LeaveBalanceLine(
      name: 'Unpaid Leave',
      opening: 0,
      due: 0,
      taken: 0,
      adjustment: 0,
      latePenaltyDays: 0,
      latePenaltyUnpaidDays: 0,
      unpaid: unpaid.toDouble(),
      closing: 0,
    ),
  );
  return lines;
}

double _approvedLeaveDays(
  List<Map<String, Object?>> leaves,
  String type,
  DateTime from,
  DateTime through,
  Set<String> holidays,
) {
  if (through.isBefore(from)) return 0;
  final portionsByDay = <String, Set<String>>{};
  for (final leave in leaves) {
    if (leave['status'] != 'approved' || leave['leaveType'] != type) continue;
    final leaveStart = _parseDay(leave['startDate']);
    final leaveEnd = _parseDay(leave['endDate']);
    if (leaveStart == null || leaveEnd == null) continue;
    final first = leaveStart.isBefore(from) ? from : leaveStart;
    final last = leaveEnd.isAfter(through) ? through : leaveEnd;
    if (last.isBefore(first)) continue;
    for (
      var day = first;
      !day.isAfter(last);
      day = day.add(const Duration(days: 1))
    ) {
      if (day.weekday <= DateTime.saturday && !_isHoliday(day, holidays)) {
        final portions = portionsByDay.putIfAbsent(_dateKey(day), () => {});
        final portion = leave['leavePortion'];
        if (portion == 'first_half' || portion == 'second_half') {
          portions.add(portion as String);
        } else {
          portions.addAll(['first_half', 'second_half']);
        }
      }
    }
  }
  return portionsByDay.values.fold<double>(
    0,
    (total, portions) => total + portions.length / 2,
  );
}

int _completedMonths(DateTime joined, DateTime through) {
  if (through.isBefore(joined)) return 0;
  var months = (through.year - joined.year) * 12 + through.month - joined.month;
  if (through.day < joined.day) months--;
  return months.clamp(0, 1200);
}

DateTime? _parseDay(Object? value) {
  if (value is DateTime) return _dateOnly(value);
  if (value is String) {
    final parsed = DateTime.tryParse(value);
    if (parsed != null) return _dateOnly(parsed);
  }
  return null;
}

DateTime _dateOnly(DateTime value) =>
    DateTime(value.year, value.month, value.day);

bool _isHoliday(DateTime date, Set<String> holidays) =>
    holidays.contains(_dateKey(date));

String _dateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

class _PayslipRow {
  const _PayslipRow(this.label, this.value);
  final String label;
  final double value;
}

class _PayslipData {
  _PayslipData(Map<String, Object?> data)
    : finalized =
          data['finalized'] == true ||
          (const ['processed', 'paid'].contains(data['status']) &&
              data['grossPay'] is num &&
              data['netPay'] is num &&
              data['deductionPay'] is num),
      ledgerGross = _asDouble(data['grossPay']),
      ledgerDeduction = _asDouble(data['deductionPay']),
      ledgerNet = _asDouble(data['netPay']),
      ledgerPaidDays = _asDouble(data['paidBasisDays']),
      username = data['username']?.toString() ?? '',
      designation = data['designation']?.toString() ?? '',
      reference = data['payrollReference']?.toString() ?? '',
      finalizedAt = data['finalizedAt']?.toString() ?? '',
      period = data['period']?.toString() ?? 'Payroll period',
      employee = data['employeeName']?.toString() ?? 'Employee',
      employeeId = data['employeeId']?.toString() ?? '',
      salaryBasis = data['salaryBasis']?.toString() ?? 'scheduled_workdays',
      basisDays = _asInt(data['monthBasisDays']),
      activeDays = _asInt(data['activeDays']),
      presentDays = _asInt(data['presentDays']),
      latePenaltyDays = _asDouble(data['approvedLatePenaltyDays']),
      potentialLatePenaltyLopDays = _asDouble(
        data['potentialLatePenaltyLopDays'],
      ),
      latePenaltyExcessPolicy =
          data['latePenaltyExcessPayrollPolicy']?.toString() ?? 'automatic_lop',
      latePenaltyDates = (data['approvedLatePenaltyDates'] as List? ?? const [])
          .whereType<String>()
          .toList(),
      unpaidLeaveDays = _asDouble(data['unpaidLeaveDays']),
      adjustment = _asDouble(data['payrollAdjustment']),
      remarks = data['payrollRemarks']?.toString() ?? '',
      baseMonthly = _asDouble(data['baseMonthlySalary']),
      savedGross = _asDouble(data['monthlyGrossEarnings']),
      savedDeductions = _asDouble(data['monthlyDeductions']),
      legacyMonthlyGross = _asDouble(data['monthlyGross']),
      hasSavedGross = data.containsKey('monthlyGrossEarnings'),
      hasSavedDeductions = data.containsKey('monthlyDeductions'),
      hasLegacyGross = data.containsKey('monthlyGross'),
      rawSlabs = (data['salarySlabs'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, Object?>.from(row))
          .toList(),
      rawEarnings = (data['earningsBreakdown'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, Object?>.from(row))
          .toList(),
      rawDeductions = (data['deductionsBreakdown'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, Object?>.from(row))
          .toList(),
      leaveRows = (data['leaveBalanceSnapshot'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, Object?>.from(row))
          .toList();

  final bool finalized;
  final double ledgerGross, ledgerDeduction, ledgerNet, ledgerPaidDays;
  final String username, designation, reference, finalizedAt;
  final String period;
  final String employee;
  final String employeeId;
  final String salaryBasis;
  final int basisDays;
  final int activeDays;
  final int presentDays;
  final double latePenaltyDays;
  final double potentialLatePenaltyLopDays;
  final String latePenaltyExcessPolicy;
  final List<String> latePenaltyDates;
  final double unpaidLeaveDays;
  final double adjustment;
  final String remarks;
  final double baseMonthly;
  final double savedGross;
  final double savedDeductions;
  final double legacyMonthlyGross;
  final bool hasSavedGross;
  final bool hasSavedDeductions;
  final bool hasLegacyGross;
  final List<Map<String, Object?>> rawSlabs;
  final List<Map<String, Object?>> rawEarnings;
  final List<Map<String, Object?>> rawDeductions;
  final List<Map<String, Object?>> leaveRows;

  List<_PayslipRow> get earnings {
    if (rawEarnings.isNotEmpty) {
      return rawEarnings
          .map(
            (row) => _PayslipRow(
              row['label']?.toString() ?? 'Earning',
              _asDouble(row['amount']),
            ),
          )
          .toList();
    }
    final rows = <_PayslipRow>[_PayslipRow('Basic', baseMonthly)];
    for (final slab in rawSlabs) {
      if (slab['kind'] == 'deduction') continue;
      final label = (slab['label']?.toString().trim().isNotEmpty ?? false)
          ? slab['label'].toString()
          : 'Addition';
      rows.add(_PayslipRow(label, _asDouble(slab['amount'])));
    }
    return rows;
  }

  List<_PayslipRow> get deductions {
    if (rawDeductions.isNotEmpty) {
      return rawDeductions
          .map(
            (row) => _PayslipRow(
              row['label']?.toString() ?? 'Deduction',
              _asDouble(row['amount']),
            ),
          )
          .toList();
    }
    final rows = <_PayslipRow>[];
    var slabTotal = 0.0;
    for (final slab in rawSlabs) {
      if (slab['kind'] != 'deduction') continue;
      final amount = _asDouble(slab['amount']);
      slabTotal += amount;
      final label = (slab['label']?.toString().trim().isNotEmpty ?? false)
          ? slab['label'].toString()
          : 'Deduction';
      rows.add(_PayslipRow(label, amount));
    }
    final deductionTotal = hasSavedDeductions
        ? savedDeductions
        : _inferLegacyDeductions(slabTotal);
    final other = deductionTotal - slabTotal;
    if (other > 0.005) rows.add(_PayslipRow('Other deductions', other));
    if (rows.isEmpty) rows.add(const _PayslipRow('No deductions', 0));
    return rows;
  }

  double get grossMonthly {
    final components = earnings.fold<double>(0, (sum, row) => sum + row.value);
    return hasSavedGross ? savedGross : components;
  }

  double _inferLegacyDeductions(double slabTotal) {
    if (!hasLegacyGross) return slabTotal;
    final componentGross = earnings.fold<double>(
      0,
      (sum, row) => sum + row.value,
    );
    // Old entries stored gross-after-deduction in `monthlyGross` and do not
    // contain a separate deduction total. Infer the difference from the saved
    // base/slab snapshot while preserving any explicitly itemized deductions.
    final inferred = componentGross - legacyMonthlyGross;
    return inferred > slabTotal ? inferred : slabTotal;
  }

  PayrollProration get proration {
    if (finalized)
      return PayrollProration(
        basisDays: basisDays,
        paidDays: ledgerPaidDays,
        grossPay: ledgerGross,
        deductionPay: ledgerDeduction,
        netPay: ledgerNet,
      );
    final monthlyDeductions = hasSavedDeductions
        ? savedDeductions
        : deductions.fold<double>(0, (sum, row) => sum + row.value);
    return calculatePayrollProration(
      monthlyGross: grossMonthly,
      monthlyDeductions: monthlyDeductions,
      basisDays: basisDays,
      activeDays: activeDays,
      unpaidLeaveDays: unpaidLeaveDays,
      adjustment: adjustment,
    );
  }
}

List<List<String>> buildOptionAPayslipRows(Map<String, Object?> data) {
  final slip = _PayslipData(data);
  final proration = slip.proration;
  final factor = slip.finalized
      ? 1.0
      : slip.basisDays <= 0
      ? 0.0
      : proration.paidDays / slip.basisDays;
  final earnings = slip.earnings
      .map((row) => _PayslipRow(row.label, _roundMoney(row.value * factor)))
      .toList();
  final deductions = slip.deductions
      .where((row) => row.label != 'No deductions')
      .map((row) => _PayslipRow(row.label, _roundMoney(row.value * factor)))
      .toList();
  final rows = <List<String>>[
    ['Ech El Bee Pixel 2 Paper', ''],
    ['SALARY SLIP', 'for the month of ${_periodLabel(slip.period)}'],
    ['EMPLOYEE', slip.employee],
    if (slip.username.isNotEmpty) ['USERNAME', slip.username],
    ['ECN NO.', slip.employeeId.isEmpty ? '-' : slip.employeeId],
    if (slip.designation.isNotEmpty) ['DESIGNATION', slip.designation],
    if (slip.reference.isNotEmpty) ['PAYROLL REFERENCE', slip.reference],
    ['LOSS OF PAY DAYS', '${slip.unpaidLeaveDays}'],
    ['DAYS', '${slip.basisDays}'],
    ['PRESENT DAYS', '${slip.presentDays}'],
    ['PAID DAYS', '${proration.paidDays}'],
    ['', ''],
    ['EARNINGS', 'AMOUNT (INR)', 'DEDUCTIONS', 'AMOUNT (INR)'],
  ];
  final rowCount = earnings.length > deductions.length
      ? earnings.length
      : deductions.length;
  for (var index = 0; index < rowCount; index++) {
    final earning = index < earnings.length ? earnings[index] : null;
    final deduction = index < deductions.length ? deductions[index] : null;
    rows.add([
      earning?.label ?? '',
      earning == null ? '' : _money(earning.value),
      deduction?.label ?? '',
      deduction == null ? '' : _money(deduction.value),
    ]);
  }
  rows.add([
    'Gross Earnings',
    _money(proration.grossPay),
    'Total Deductions',
    _money(proration.deductionPay),
  ]);
  if (slip.adjustment != 0)
    rows.add(['Payroll adjustment', _money(slip.adjustment)]);
  if (slip.remarks.isNotEmpty) rows.add(['Admin remarks', slip.remarks]);
  rows.add(['NET SALARY PAYABLE', 'INR ${_money(proration.netPay)}']);
  rows.add(['Amount in words', amountInIndianRupeesWords(proration.netPay)]);
  if (slip.latePenaltyDays > 0) {
    rows.add([
      'Approved late-arrival leave deduction',
      '${_money(slip.latePenaltyDays)} day(s)',
    ]);
    rows.add(['Linked late-arrival dates', slip.latePenaltyDates.join(', ')]);
  }
  if (slip.potentialLatePenaltyLopDays > 0) {
    rows.add([
      slip.latePenaltyExcessPolicy == 'manual_review'
          ? 'Potential Loss of Pay · admin review required'
          : 'Late-penalty excess processed as Loss of Pay',
      '${_money(slip.potentialLatePenaltyLopDays)} day(s)',
    ]);
  }
  rows.add(['Leave Balance', '']);
  rows.add([
    'LEAVE TYPE',
    'OPENING',
    'DUE',
    'TAKEN',
    'LATE PEN.',
    'ADJ.',
    'UNPAID',
    'CLOSING',
  ]);
  if (slip.leaveRows.isEmpty) {
    rows.add(['No leave balance snapshot was recorded for this period.']);
  } else {
    for (final row in slip.leaveRows) {
      rows.add([
        row['name']?.toString() ?? 'Leave',
        _money(row['opening']),
        _money(row['due']),
        _money(row['taken']),
        _money(row['latePenaltyDays']),
        _money(row['adjustment']),
        _money(row['unpaid']),
        _money(row['closing']),
      ]);
    }
  }
  rows.add([
    'This is a system-generated payslip and does not require a signature.',
  ]);
  return rows;
}

Future<Uint8List> buildOptionAPayslipPdf(
  Map<String, Object?> data, {
  Uint8List? companyLogo,
}) async {
  final logo = companyLogo == null ? null : pw.MemoryImage(companyLogo);
  final slip = _PayslipData(data);
  final proration = slip.proration;
  final ratio = slip.finalized
      ? 1.0
      : slip.basisDays <= 0
      ? 0.0
      : proration.paidDays / slip.basisDays;
  final earnings = slip.earnings
      .map((row) => _PayslipRow(row.label, _roundMoney(row.value * ratio)))
      .toList();
  final deductions = slip.deductions
      .where((row) => row.label != 'No deductions')
      .map((row) => _PayslipRow(row.label, _roundMoney(row.value * ratio)))
      .toList();
  final rowCount = earnings.length > deductions.length
      ? earnings.length
      : deductions.length;
  final tableRows = <List<String>>[
    ['Earnings', 'Amount (INR)', 'Deductions', 'Amount (INR)'],
    for (var index = 0; index < rowCount; index++)
      [
        index < earnings.length ? earnings[index].label : '',
        index < earnings.length ? _money(earnings[index].value) : '',
        index < deductions.length ? deductions[index].label : '',
        index < deductions.length ? _money(deductions[index].value) : '',
      ],
    [
      'Gross Earnings',
      _money(proration.grossPay),
      'Total Deductions',
      _money(proration.deductionPay),
    ],
  ];

  final document = pw.Document();
  document.addPage(
    pw.MultiPage(
      pageTheme: pw.PageTheme(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(34, 30, 34, 32),
        buildBackground: logo == null
            ? null
            : (_) => pw.FullPage(
                ignoreMargins: true,
                child: pw.Center(
                  child: pw.Opacity(
                    opacity: 0.10,
                    child: pw.Image(logo, width: 420, height: 420),
                  ),
                ),
              ),
      ),
      maxPages: 6,
      header: (context) => context.pageNumber == 1
          ? pw.SizedBox.shrink()
          : pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 10),
              child: pw.Text(
                'ECH EL BEE PIXEL 2 PAPER - SALARY SLIP - ${_periodLabel(slip.period)}',
                style: pw.TextStyle(
                  color: const PdfColor.fromInt(0xFF28283C),
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
      footer: (context) => pw.Align(
        alignment: pw.Alignment.center,
        child: pw.Padding(
          padding: const pw.EdgeInsets.only(top: 8),
          child: pw.Text(
            'System generated - ${context.pageNumber} / ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
          ),
        ),
      ),
      build: (context) => [
        _pdfHeader(logo),
        pw.SizedBox(height: 8),
        pw.Center(
          child: pw.Text(
            '299 (Basement) Mahaveer Nagar 1st, Near Jain Mandir, Durgapura, Jaipur - 302018',
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              fontSize: 7.5,
              fontStyle: pw.FontStyle.italic,
              color: const PdfColor.fromInt(0xFF77788D),
            ),
          ),
        ),
        pw.SizedBox(height: 8),
        _doubleRule(),
        pw.SizedBox(height: 10),
        pw.Center(
          child: pw.Column(
            children: [
              pw.Text(
                'SALARY SLIP',
                style: pw.TextStyle(
                  fontSize: 20,
                  fontWeight: pw.FontWeight.bold,
                  color: const PdfColor.fromInt(0xFF28283C),
                ),
              ),
              pw.SizedBox(height: 4),
              pw.Text(
                'for the month of ${_periodLabel(slip.period)}',
                style: pw.TextStyle(
                  fontSize: 11,
                  fontStyle: pw.FontStyle.italic,
                  color: const PdfColor.fromInt(0xFF77788D),
                ),
              ),
            ],
          ),
        ),
        pw.SizedBox(height: 16),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            _summaryCell('EMPLOYEE', slip.employee, flex: 3),
            _summaryCell(
              'ECN NO.',
              slip.employeeId.isEmpty ? '-' : slip.employeeId,
              flex: 2,
            ),
            _summaryCell('DAYS', '${slip.basisDays}', flex: 1),
            _summaryCell('PAID DAYS', '${proration.paidDays}', flex: 1),
          ],
        ),
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 5, bottom: 8),
          child: pw.Text(
            'PRESENT DAYS  ${slip.presentDays}',
            style: pw.TextStyle(
              fontSize: 9,
              fontWeight: pw.FontWeight.bold,
              color: const PdfColor.fromInt(0xFF28283C),
            ),
          ),
        ),
        if (slip.username.isNotEmpty)
          pw.Text(
            'USERNAME  ${slip.username}',
            style: const pw.TextStyle(fontSize: 9),
          ),
        if (slip.designation.isNotEmpty)
          pw.Text(
            'DESIGNATION  ${slip.designation}',
            style: const pw.TextStyle(fontSize: 9),
          ),
        if (slip.reference.isNotEmpty)
          pw.Text(
            'PAYROLL REFERENCE  ${slip.reference}',
            style: const pw.TextStyle(fontSize: 9),
          ),
        pw.Text(
          'LOSS OF PAY DAYS  ${slip.unpaidLeaveDays}',
          style: const pw.TextStyle(fontSize: 9),
        ),
        pw.SizedBox(height: 14),
        _optionATable(tableRows),
        if (slip.adjustment != 0)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 8),
            child: pw.Text(
              'Payroll adjustment: INR ${_money(slip.adjustment)}',
            ),
          ),
        if (slip.remarks.isNotEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 6),
            child: pw.Text('Admin remarks: ${slip.remarks}'),
          ),
        pw.SizedBox(height: 16),
        pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.symmetric(vertical: 12),
          decoration: const pw.BoxDecoration(
            border: pw.Border(
              top: pw.BorderSide(
                color: PdfColor.fromInt(0xFF28283C),
                width: 1.2,
              ),
              bottom: pw.BorderSide(
                color: PdfColor.fromInt(0xFF28283C),
                width: 1.2,
              ),
            ),
          ),
          child: pw.Column(
            children: [
              pw.Text(
                'NET SALARY PAYABLE',
                style: pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
              ),
              pw.SizedBox(height: 3),
              pw.Text(
                'INR ${_money(proration.netPay)}',
                style: pw.TextStyle(
                  fontSize: 22,
                  fontWeight: pw.FontWeight.bold,
                  color: const PdfColor.fromInt(0xFF28283C),
                ),
              ),
              pw.SizedBox(height: 3),
              pw.Text(
                amountInIndianRupeesWords(proration.netPay),
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  fontSize: 9,
                  fontStyle: pw.FontStyle.italic,
                  color: const PdfColor.fromInt(0xFF77788D),
                ),
              ),
            ],
          ),
        ),
        pw.SizedBox(height: 16),
        pw.Text(
          'Leave Balance',
          style: pw.TextStyle(
            fontSize: 13,
            fontWeight: pw.FontWeight.bold,
            color: const PdfColor.fromInt(0xFF28283C),
          ),
        ),
        pw.SizedBox(height: 6),
        _leaveTable(slip.leaveRows),
        if (slip.latePenaltyDays > 0)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 6),
            child: pw.Text(
              'Approved late-arrival leave deduction: ${_money(slip.latePenaltyDays)} day(s) · Dates: ${slip.latePenaltyDates.join(', ')}',
              style: const pw.TextStyle(fontSize: 8),
            ),
          ),
        pw.SizedBox(height: 20),
        pw.Center(
          child: pw.Text(
            'This is a system-generated payslip and does not require a signature.',
            style: pw.TextStyle(
              fontSize: 8,
              fontStyle: pw.FontStyle.italic,
              color: PdfColors.grey600,
            ),
          ),
        ),
      ],
    ),
  );
  return Uint8List.fromList(await document.save());
}

pw.Widget _pdfHeader(pw.MemoryImage? logo) => pw.Center(
  child: pw.Column(
    children: [
      if (logo != null) pw.Image(logo, width: 100, height: 100),
      pw.Text(
        'Ech El Bee Pixel 2 Paper',
        style: pw.TextStyle(
          fontSize: 16,
          fontWeight: pw.FontWeight.bold,
          color: const PdfColor.fromInt(0xFF28283C),
        ),
      ),
    ],
  ),
);

pw.Widget _doubleRule() => pw.Column(
  children: [
    pw.Divider(color: const PdfColor.fromInt(0xFF28283C), thickness: 1),
    pw.SizedBox(height: 2),
    pw.Divider(color: const PdfColor.fromInt(0xFF28283C), thickness: 0.7),
  ],
);

pw.Widget _summaryCell(String label, String value, {required int flex}) =>
    pw.Expanded(
      flex: flex,
      child: pw.Column(
        children: [
          pw.Text(
            label,
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 3),
          pw.Text(
            value,
            maxLines: 2,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
        ],
      ),
    );

pw.Widget _optionATable(
  List<List<String>> rows,
) => pw.TableHelper.fromTextArray(
  data: rows,
  headerCount: 1,
  columnWidths: const {
    0: pw.FlexColumnWidth(3.4),
    1: pw.FlexColumnWidth(1.2),
    2: pw.FlexColumnWidth(3.4),
    3: pw.FlexColumnWidth(1.2),
  },
  headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
  headerDecoration: const pw.BoxDecoration(
    border: pw.Border(
      bottom: pw.BorderSide(color: PdfColor.fromInt(0xFF28283C), width: 0.8),
    ),
  ),
  cellStyle: const pw.TextStyle(fontSize: 8.5),
  cellPadding: const pw.EdgeInsets.symmetric(vertical: 4, horizontal: 3),
  border: const pw.TableBorder(
    horizontalInside: pw.BorderSide(
      color: PdfColor.fromInt(0xFFE0E2E8),
      width: 0.35,
    ),
  ),
  cellAlignments: {1: pw.Alignment.centerRight, 3: pw.Alignment.centerRight},
);

pw.Widget _leaveTable(List<Map<String, Object?>> rows) {
  final tableRows = <List<String>>[
    [
      'Leave Type',
      'Opening',
      'Due',
      'Taken',
      'Penalty',
      'Adj.',
      'Unpaid',
      'Closing',
    ],
    if (rows.isEmpty)
      [
        'No leave balance snapshot was recorded for this period.',
        '',
        '',
        '',
        '',
        '',
        '',
        '',
      ]
    else
      for (final row in rows)
        [
          row['name']?.toString() ?? 'Leave',
          _money(row['opening']),
          _money(row['due']),
          _money(row['taken']),
          _money(row['latePenaltyDays']),
          _money(row['adjustment']),
          _money(row['unpaid']),
          _money(row['closing']),
        ],
  ];
  return pw.TableHelper.fromTextArray(
    data: tableRows,
    headerCount: 1,
    columnWidths: const {
      0: pw.FlexColumnWidth(2.4),
      1: pw.FlexColumnWidth(1),
      2: pw.FlexColumnWidth(1),
      3: pw.FlexColumnWidth(1),
      4: pw.FlexColumnWidth(0.8),
      5: pw.FlexColumnWidth(1),
      6: pw.FlexColumnWidth(1),
      7: pw.FlexColumnWidth(1),
    },
    headerStyle: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold),
    cellStyle: const pw.TextStyle(fontSize: 7.5),
    headerDecoration: const pw.BoxDecoration(
      border: pw.Border(
        bottom: pw.BorderSide(color: PdfColor.fromInt(0xFFD8DCE4), width: 0.6),
      ),
    ),
    cellPadding: const pw.EdgeInsets.symmetric(vertical: 4, horizontal: 2),
    border: const pw.TableBorder(
      horizontalInside: pw.BorderSide(
        color: PdfColor.fromInt(0xFFE8E9ED),
        width: 0.3,
      ),
    ),
  );
}

String amountInIndianRupeesWords(num amount) {
  final paiseTotal = (amount.abs() * 100).round();
  final rupees = paiseTotal ~/ 100;
  final paise = paiseTotal % 100;
  final rupeeWords = _indianNumberWords(rupees);
  final paiseWords = paise == 0
      ? ''
      : ' and ${_underThousandWords(paise)} Paise';
  return 'Rupees $rupeeWords$paiseWords Only';
}

String _indianNumberWords(int value) {
  if (value == 0) return 'Zero';
  var remaining = value;
  final parts = <String>[];
  for (final group in [
    (10000000, 'Crore'),
    (100000, 'Lakh'),
    (1000, 'Thousand'),
  ]) {
    final count = remaining ~/ group.$1;
    if (count > 0) {
      parts.add('${_underThousandWords(count)} ${group.$2}');
      remaining %= group.$1;
    }
  }
  if (remaining > 0) parts.add(_underThousandWords(remaining));
  return parts.join(' ');
}

String _underThousandWords(int value) {
  const ones = [
    'Zero',
    'One',
    'Two',
    'Three',
    'Four',
    'Five',
    'Six',
    'Seven',
    'Eight',
    'Nine',
    'Ten',
    'Eleven',
    'Twelve',
    'Thirteen',
    'Fourteen',
    'Fifteen',
    'Sixteen',
    'Seventeen',
    'Eighteen',
    'Nineteen',
  ];
  const tens = [
    '',
    '',
    'Twenty',
    'Thirty',
    'Forty',
    'Fifty',
    'Sixty',
    'Seventy',
    'Eighty',
    'Ninety',
  ];
  final parts = <String>[];
  var remaining = value;
  if (remaining >= 100) {
    parts.add('${ones[remaining ~/ 100]} Hundred');
    remaining %= 100;
  }
  if (remaining >= 20) {
    final ten = remaining ~/ 10;
    final unit = remaining % 10;
    parts.add(unit == 0 ? tens[ten] : '${tens[ten]} ${ones[unit]}');
  } else if (remaining > 0) {
    parts.add(ones[remaining]);
  }
  return parts.join(' ');
}

String _periodLabel(String period) {
  final parsed = DateTime.tryParse(period.length == 7 ? '$period-01' : period);
  if (parsed == null) return period;
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  return '${months[parsed.month - 1]} ${parsed.year}';
}

double _roundMoney(double value) => (value * 100).roundToDouble() / 100;

double _asDouble(Object? value) => value is num ? value.toDouble() : 0;

int _asInt(Object? value) => value is num ? value.toInt() : 0;

String _money(Object? value) {
  final amount = _asDouble(value);
  final fixed = amount.abs().toStringAsFixed(2);
  final parts = fixed.split('.');
  final digits = parts[0];
  final tail = digits.length <= 3
      ? digits
      : '${digits.substring(0, digits.length - 3).replaceAllMapped(RegExp(r'\B(?=(\d{2})+(?!\d))'), (match) => ',')},${digits.substring(digits.length - 3)}';
  return '${amount < 0 ? '-' : ''}$tail.${parts[1]}';
}

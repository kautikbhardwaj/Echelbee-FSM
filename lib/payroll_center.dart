import 'fsm_backend.dart';
import 'workflow_portal.dart';
import 'pdf_download.dart';

import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:excel/excel.dart' show Excel, TextCellValue;
import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'employee_lifecycle.dart';
import 'android_app_updates.dart';
import 'attendance_policy.dart';
import 'firestore_error_messages.dart';
import 'payroll_payslip.dart';

final _firestore = FirebaseFirestore.instance;

class AdminSettingsPage extends StatefulWidget {
  const AdminSettingsPage({super.key, required this.administratorUid});
  final String administratorUid;

  @override
  State<AdminSettingsPage> createState() => _AdminSettingsPageState();
}

class _AdminSettingsPageState extends State<AdminSettingsPage> {
  final _interval = TextEditingController(text: '7');
  final _casual = TextEditingController(text: '0');
  final _sick = TextEditingController(text: '0');
  final _annual = TextEditingController(text: '0');
  final _casualMonthly = TextEditingController(text: '1.0833');
  final _sickMonthly = TextEditingController(text: '0.5833');
  final _lateGrace = TextEditingController(text: '0');
  final _earlyGrace = TextEditingController(text: '0');
  final _lateEvery = TextEditingController(text: '3');
  bool _independentGrace = false;
  String _salaryBasis = 'working_days';
  DateTime _policyEffective = DateTime.now();
  final _casualCarry = TextEditingController();
  final _sickCarry = TextEditingController();
  final _annualCarry = TextEditingController();
  int _startMinute = standardWorkStartMinute;
  int _endMinute = weekdayWorkEndMinute;
  int _saturdayMinute = saturdayFullDayCutoffMinute;
  bool _specialLeaveEnabled = true;
  String _latePenaltyExcessPolicy = 'manual_review';
  bool _loading = true;
  bool _saving = false;
  bool _uploading = false;
  String? _templateName;

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _loadTemplateName();
  }

  @override
  void dispose() {
    _interval.dispose();
    _casual.dispose();
    _sick.dispose();
    _annual.dispose();
    _casualMonthly.dispose();
    _sickMonthly.dispose();
    _lateGrace.dispose();
    _earlyGrace.dispose();
    _lateEvery.dispose();
    _casualCarry.dispose();
    _sickCarry.dispose();
    _annualCarry.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    try {
      final snapshot = await _firestore
          .collection('appSettings')
          .doc('organization')
          .get();
      final data = snapshot.data() ?? const <String, dynamic>{};
      final leaves = data['annualLeaveEntitlements'];
      final accrual = data['monthlyLeaveAccrual'];
      final carry = data['leaveCarryForwardCaps'];
      if (!mounted) return;
      setState(() {
        _startMinute =
            (data['workStartMinute'] as int?) ?? standardWorkStartMinute;
        _endMinute = (data['workEndMinute'] as int?) ?? weekdayWorkEndMinute;
        _saturdayMinute =
            (data['saturdayEndMinute'] as int?) ?? saturdayFullDayCutoffMinute;
        _interval.text = '${data['locationFetchIntervalMinutes'] ?? 7}';
        _lateGrace.text = '${data['lateArrivalGraceMinutes'] ?? 0}';
        _earlyGrace.text = '${data['earlyDepartureGraceMinutes'] ?? 0}';
        _lateEvery.text = '${data['latePenaltyEvery'] ?? 3}';
        _independentGrace = data['independentDepartureGrace'] == true;
        _salaryBasis =
            [
              'working_days',
              'calendar_days',
              'fixed_days',
            ].contains(data['salaryBasis'])
            ? data['salaryBasis'] as String
            : 'working_days';
        if (leaves is Map) {
          _casual.text = '${leaves['Casual Leave'] ?? 0}';
          _sick.text = '${leaves['Sick Leave'] ?? 0}';
          _annual.text = '${leaves['Annual Leave'] ?? 0}';
        }
        if (accrual is Map) {
          _casualMonthly.text = '${accrual['Casual Leave'] ?? 13 / 12}';
          _sickMonthly.text = '${accrual['Sick Leave'] ?? 7 / 12}';
        }
        if (carry is Map) {
          _casualCarry.text = '${carry['Casual Leave'] ?? ''}';
          _sickCarry.text = '${carry['Sick Leave'] ?? ''}';
          _annualCarry.text = '${carry['Annual Leave'] ?? ''}';
        }
        _specialLeaveEnabled = data['specialLeaveEnabled'] != false;
        _latePenaltyExcessPolicy = 'manual_review';
      });
    } on FirebaseException {
      // Continue with the defaults when organization settings are unavailable.
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadTemplateName() async {
    try {
      final snapshot = await _firestore
          .collection('payslipTemplates')
          .doc('current')
          .get();
      if (mounted) {
        setState(() => _templateName = snapshot.data()?['fileName'] as String?);
      }
    } on FirebaseException {
      if (mounted) setState(() => _templateName = null);
    }
  }

  Future<void> _saveSettings() async {
    final interval = int.tryParse(_interval.text.trim());
    final casual = int.tryParse(_casual.text.trim());
    final sick = int.tryParse(_sick.text.trim());
    final annual = int.tryParse(_annual.text.trim());
    final casualMonthly = double.tryParse(_casualMonthly.text.trim());
    final sickMonthly = double.tryParse(_sickMonthly.text.trim());
    final grace = int.tryParse(_lateGrace.text.trim());
    final casualCarry = _optionalCarryCap(_casualCarry.text);
    final sickCarry = _optionalCarryCap(_sickCarry.text);
    final annualCarry = _optionalCarryCap(_annualCarry.text);
    if (_startMinute >= _endMinute || _startMinute >= _saturdayMinute) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Both closing times must be after the start time.'),
        ),
      );
      return;
    }
    if (interval == null ||
        interval < 1 ||
        interval > 1440 ||
        casual == null ||
        casual < 0 ||
        casual > 365 ||
        sick == null ||
        sick < 0 ||
        sick > 365 ||
        annual == null ||
        annual < 0 ||
        annual > 365 ||
        casualMonthly == null ||
        casualMonthly < 0 ||
        casualMonthly > 31 ||
        sickMonthly == null ||
        sickMonthly < 0 ||
        sickMonthly > 31 ||
        grace == null ||
        grace < 0 ||
        grace > 180 ||
        !_isValidCarryCap(_casualCarry.text) ||
        !_isValidCarryCap(_sickCarry.text) ||
        !_isValidCarryCap(_annualCarry.text)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Check the interval and leave-day values.'),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await callFsmBackend('saveAttendancePolicy', {
        'reason': 'Organization policy updated from settings',
        'policy': {
          'workStartMinute': _startMinute,
          'workEndMinute': _endMinute,
          'saturdayEndMinute': _saturdayMinute,
          'locationFetchIntervalMinutes': interval,
          'lateArrivalGraceMinutes': grace,
          'earlyDepartureGraceMinutes': int.tryParse(_earlyGrace.text) ?? grace,
          'independentDepartureGrace': _independentGrace,
          'effectiveDate':
              '${_policyEffective.year}-${_policyEffective.month.toString().padLeft(2, '0')}-${_policyEffective.day.toString().padLeft(2, '0')}',
          'latePenaltyEvery': int.tryParse(_lateEvery.text) ?? 3,
          'latePenaltyLeaveType': 'Casual Leave',
          'latePenaltyApprovalRequired': true,
          'latePenaltyExcessPayrollPolicy': _latePenaltyExcessPolicy,
          'leaveCarryForwardCaps': {
            if (casualCarry != null) 'Casual Leave': casualCarry,
            if (sickCarry != null) 'Sick Leave': sickCarry,
            if (annualCarry != null) 'Annual Leave': annualCarry,
          },
          'annualLeaveEntitlements': {
            'Casual Leave': casual,
            'Sick Leave': sick,
            'Annual Leave': annual,
          },
          'monthlyLeaveAccrual': {
            'Casual Leave': casualMonthly,
            'Sick Leave': sickMonthly,
          },
          'specialLeaveEnabled': _specialLeaveEnabled,
          'specialLeavePaidOnApproval': true,
          'salaryBasis': _salaryBasis,
          'updatedByUid': widget.administratorUid,
        },
      });
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Settings saved.')));
      }
    } on FirebaseException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(firestoreActionError(error, 'Saving the settings')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _uploadPayslipTemplate() async {
    setState(() => _uploading = true);
    try {
      final selection = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['doc', 'docx', 'pdf', 'xls', 'xlsx'],
      );
      if (selection.isEmpty) return;
      final file = selection.single;
      final fileSize = await file.length();
      if (fileSize == null || fileSize == 0) {
        throw StateError('Could not read the selected template file.');
      }
      if (fileSize > 600 * 1024) {
        throw StateError('The template must be 600 KB or smaller.');
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        throw StateError('Could not read the selected template file.');
      }
      final extension = (file.extension ?? '').toLowerCase();
      if (!const {'doc', 'docx', 'pdf', 'xls', 'xlsx'}.contains(extension)) {
        throw StateError('Choose a Word, PDF, or Excel template.');
      }
      await _firestore.collection('payslipTemplates').doc('current').set({
        'fileName': file.name,
        'fileExtension': extension,
        'contentBase64': base64Encode(bytes),
        'sizeBytes': bytes.length,
        'uploadedByUid': widget.administratorUid,
        'uploadedAt': FieldValue.serverTimestamp(),
      });
      if (mounted) setState(() => _templateName = file.name);
      _showMessage('Payslip template uploaded.');
    } on FirebaseException catch (error) {
      _showMessage(firestoreActionError(error, 'Saving the payslip template'));
    } catch (error) {
      _showMessage(error.toString().replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _downloadTemplate() async {
    try {
      final snapshot = await _firestore
          .collection('payslipTemplates')
          .doc('current')
          .get();
      final data = snapshot.data();
      final encoded = data?['contentBase64'] as String?;
      if (encoded == null) return;
      final name = data?['fileName'] as String? ?? 'payslip-template';
      final extension = data?['fileExtension'] as String? ?? 'pdf';
      final baseName = name.replaceAll(RegExp(r'\.[^.]+$'), '');
      final bytes = base64Decode(encoded);
      if (extension.toLowerCase() == 'pdf') {
        if (!mounted) return;
        await saveAndOfferPdf(context, name: baseName, bytes: bytes);
      } else {
        await FileSaver.instance.saveToDownloads(
          name: baseName,
          bytes: bytes,
          fileExtension: extension,
          mimeType: MimeType.custom,
          customMimeType: _templateMime(extension),
          subfolder: 'EchElBeeFSM',
        );
      }
      _showMessage('Template downloaded.');
    } on FirebaseException catch (error) {
      _showMessage(
        firestoreActionError(error, 'Downloading the payslip template'),
      );
    }
  }

  String _templateMime(String extension) => switch (extension) {
    'pdf' => 'application/pdf',
    'doc' => 'application/msword',
    'docx' =>
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls' => 'application/vnd.ms-excel',
    _ => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  };

  void _showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Settings center'),
      actions: [
        TextButton.icon(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => AndroidReleaseAdminPage(
                administratorUid: widget.administratorUid,
              ),
            ),
          ),
          icon: const Icon(Icons.system_update_outlined),
          label: const Text('Android releases'),
        ),
      ],
    ),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              _SettingsIntro(),
              const SizedBox(height: 14),
              _SettingsSection(
                icon: Icons.location_searching,
                title: 'Location updates',
                subtitle:
                    'Choose how often employee devices request a location fix.',
                children: [
                  TextField(
                    controller: _interval,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Automatic fetch interval (minutes)',
                      helperText:
                          'Default: 7 minutes · Enter 1 to 1440 minutes',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Tracking starts at check-in and stops at check-out. Punch locations remain available in attendance history. Android may delay updates because of battery and system limits.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _SettingsSection(
                icon: Icons.fact_check_outlined,
                title: 'Attendance and late arrivals',
                subtitle: 'Late status uses each saved punch time interpreted in India Standard Time.',
                children: [
                  for (final field in [
                    ('Start (IST)', _startMinute),
                    ('Weekday close (IST)', _endMinute),
                    ('Saturday full day (IST)', _saturdayMinute),
                  ])
                    ListTile(
                      title: Text(field.$1),
                      trailing: Text(formatWorkMinute(field.$2)),
                      onTap: () async {
                        final picked = await showTimePicker(
                          context: context,
                          initialTime: TimeOfDay(
                            hour: field.$2 ~/ 60,
                            minute: field.$2 % 60,
                          ),
                        );
                        if (picked == null || !mounted) return;
                        final value = picked.hour * 60 + picked.minute;
                        setState(() {
                          if (field.$1 == 'Start (IST)') {
                            _startMinute = value;
                          } else if (field.$1 == 'Weekday close (IST)') {
                            _endMinute = value;
                          } else {
                            _saturdayMinute = value;
                          }
                        });
                      },
                    ),
                  TextField(
                    controller: _lateGrace,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Late-arrival grace period (minutes)',
                      helperText: '0 means any check-in after the configured start time is late. Maximum 180 minutes.',
                    ),
                  ),
                  const SizedBox(height: 18),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Set a separate departure grace period'),
                    value: _independentGrace,
                    onChanged: (v) => setState(() => _independentGrace = v),
                  ),
                  if (_independentGrace)
                    TextField(
                      controller: _earlyGrace,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Early-departure grace (minutes)',
                      ),
                    ),
                  const SizedBox(height: 18),
                  TextField(
                    controller: _lateEvery,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Qualifying late arrivals per leave proposal',
                      helperText: 'Default 3. Proposals require administrator approval.',
                    ),
                  ),
                  const SizedBox(height: 18),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Policy effective date'),
                    subtitle: Text(
                      '${_policyEffective.year}-${_policyEffective.month.toString().padLeft(2, '0')}-${_policyEffective.day.toString().padLeft(2, '0')}',
                    ),
                    trailing: const Icon(Icons.calendar_month),
                    onTap: () async {
                      final d = await showDatePicker(
                        context: context,
                        initialDate: _policyEffective,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2100),
                      );
                      if (d != null && mounted)
                        setState(() => _policyEffective = d);
                    },
                  ),
                  const SizedBox(height: 18),
                  DropdownButtonFormField<String>(
                    initialValue: _salaryBasis,
                    decoration: const InputDecoration(
                      labelText: 'Salary divisor',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'working_days',
                        child: Text('Working days (six-day week)'),
                      ),
                      DropdownMenuItem(
                        value: 'calendar_days',
                        child: Text('Calendar days'),
                      ),
                      DropdownMenuItem(
                        value: 'fixed_days',
                        child: Text('Fixed 30 days'),
                      ),
                    ],
                    onChanged: (v) =>
                        setState(() => _salaryBasis = v ?? 'working_days'),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Negative leave balances always require an explicit administrator payroll decision. Finalized attendance and payroll remain locked.',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _SettingsSection(
                icon: Icons.event_available_outlined,
                title: 'Annual leave defaults',
                subtitle: 'Set employee allowance for each leave year. Company holidays do not consume leave.',
                children: [
                  TextField(
                    controller: _casualMonthly,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Casual leave credit per month',
                      helperText: 'Default: 13 ÷ 12 = 1.08 days',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _sickMonthly,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Sick leave credit per month',
                      helperText: 'Default: 7 ÷ 12 = 0.58 days',
                    ),
                  ),
                  const SizedBox(height: 8),
                  _LeaveEntitlementField(
                    label: 'Casual Leave',
                    controller: _casual,
                  ),
                  _LeaveEntitlementField(
                    label: 'Sick Leave',
                    controller: _sick,
                  ),
                  _LeaveEntitlementField(
                    label: 'Annual Leave',
                    controller: _annual,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Carry-forward caps (leave blank for no cap)',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  _CarryForwardField(
                    label: 'Casual Leave cap (days)',
                    controller: _casualCarry,
                  ),
                  _CarryForwardField(
                    label: 'Sick Leave cap (days)',
                    controller: _sickCarry,
                  ),
                  _CarryForwardField(
                    label: 'Annual Leave cap (days)',
                    controller: _annualCarry,
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    value: _specialLeaveEnabled,
                    onChanged: (value) =>
                        setState(() => _specialLeaveEnabled = value),
                    title: const Text('Allow special paid leave requests'),
                    subtitle: const Text(
                      'Special leave is paid only after Admin approval.',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _SettingsSection(
                icon: Icons.payments_outlined,
                title: 'Payroll rules and payslip format',
                subtitle:
                    'Set proration and store the preferred payslip template.',
                children: [
                  const Text(
                    'Pay days: Monday to Saturday. Designated holidays are paid.',
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Icon(
                        Icons.description_outlined,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _templateName ?? 'No payslip template uploaded',
                        ),
                      ),
                      IconButton(
                        tooltip: 'Upload template',
                        onPressed: _uploading ? null : _uploadPayslipTemplate,
                        icon: _uploading
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.upload_file_outlined),
                      ),
                      if (_templateName != null)
                        IconButton(
                          tooltip: 'Download uploaded template',
                          onPressed: _downloadTemplate,
                          icon: const Icon(Icons.download_outlined),
                        ),
                    ],
                  ),
                  Text(
                    'Accepted: DOC, DOCX, PDF, XLS, XLSX · 600 KB maximum. The uploaded file is kept for reference; generated payslips use the Ech El Bee Option A layout.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _OpenSupportAlerts(),
              const SizedBox(height: 12),
              SizedBox(
                height: 52,
                child: FilledButton.icon(
                  onPressed: _saving ? null : _saveSettings,
                  icon: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save_outlined),
                  label: Text(_saving ? 'Saving…' : 'Save settings'),
                ),
              ),
            ],
          ),
  );
}

class _SettingsIntro extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final gradient = isDark
        ? [scheme.surfaceContainerHighest, scheme.surface]
        : [scheme.primary, scheme.tertiary];
    final foreground = isDark ? scheme.onSurface : scheme.onPrimary;
    final mutedForeground = foreground.withValues(alpha: .78);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: gradient),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Admin controls',
            style: TextStyle(
              color: mutedForeground,
              fontWeight: FontWeight.w600,
            ),
          ),
          SizedBox(height: 5),
          Text(
            'Set the rules your team uses',
            style: TextStyle(
              color: foreground,
              fontSize: 22,
              fontWeight: FontWeight.w800,
            ),
          ),
          SizedBox(height: 5),
          Text(
            'Location, leave, payroll and support alerts',
            style: TextStyle(color: mutedForeground),
          ),
        ],
      ),
    );
  }
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.children,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    ),
  );
}

class _LeaveEntitlementField extends StatelessWidget {
  const _LeaveEntitlementField({required this.label, required this.controller});
  final String label;
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(labelText: '$label days per year'),
    ),
  );
}

class _CarryForwardField extends StatelessWidget {
  const _CarryForwardField({required this.label, required this.controller});
  final String label;
  final TextEditingController controller;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(labelText: label),
    ),
  );
}

int? _optionalCarryCap(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  return int.tryParse(trimmed);
}

bool _isValidCarryCap(String value) {
  if (value.trim().isEmpty) return true;
  final parsed = int.tryParse(value.trim());
  return parsed != null && parsed >= 0 && parsed <= 365;
}

class _OpenSupportAlerts extends StatelessWidget {
  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: _firestore
        .collection('supportAlerts')
        .where('status', isEqualTo: 'open')
        .snapshots(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const _SettingsSection(
          icon: Icons.support_agent_outlined,
          title: 'Support alerts',
          subtitle: 'Support alerts are not available. Check Firebase rules.',
          children: [],
        );
      }
      final docs = snapshot.data?.docs ?? const [];
      return _SettingsSection(
        icon: Icons.support_agent_outlined,
        title: 'Support alerts · ${docs.length}',
        subtitle: 'Location permission and device-location issues reported by employees.',
        children: docs.isEmpty
            ? [
                Text(
                  'No open alerts.',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ]
            : docs.map((doc) {
                final data = doc.data();
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.warning_amber_rounded,
                    color: Color(0xFFB26B24),
                  ),
                  title: Text(
                    data['employeeName'] as String? ??
                        data['userId'] as String? ??
                        'Employee',
                  ),
                  subtitle: Text(
                    '${data['message'] ?? 'Device needs attention'} · ${_formatTimestamp(data['createdAt'])}',
                  ),
                  trailing: IconButton(
                    tooltip: 'Mark resolved',
                    onPressed: () => doc.reference.update({
                      'status': 'resolved',
                      'resolvedAt': FieldValue.serverTimestamp(),
                    }),
                    icon: const Icon(Icons.check_circle_outline),
                  ),
                );
              }).toList(),
      );
    },
  );
}

class MonthlyPayrollPage extends StatefulWidget {
  const MonthlyPayrollPage({
    super.key,
    required this.administratorUid,
    this.exitedEmployeeUid,
    this.exitMonth,
  });
  final String? exitedEmployeeUid;
  final DateTime? exitMonth;
  final String administratorUid;

  @override
  State<MonthlyPayrollPage> createState() => _MonthlyPayrollPageState();
}

class _MonthlyPayrollPageState extends State<MonthlyPayrollPage> {
  late DateTime _month;
  late Future<_MonthlyPayrollData> _data;
  bool _processing = false;
  String _employeeFilterUid = '__all__';

  String get _period =>
      '${_month.year.toString().padLeft(4, '0')}-${_month.month.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    final now = indiaBusinessTime(DateTime.now());
    _month = widget.exitMonth ?? DateTime(now.year, now.month - 1);
    _data = _load();
  }

  Future<_MonthlyPayrollData> _load() =>
      _calculateMonth(_month, exitedEmployeeUid: widget.exitedEmployeeUid);

  Future<void> _editAdjustment(_EmployeePayroll row) async {
    final amount = TextEditingController(
      text: row.adjustment.toStringAsFixed(2),
    );
    final remarks = TextEditingController(text: row.remarks);
    final form = GlobalKey<FormState>();
    final result = await showDialog<(double, String)>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Payroll adjustment'),
        content: Form(
          key: form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Adjustment (INR)',
                    helperText: 'Use a negative amount for a deduction',
                  ),
                  validator: (value) {
                    final number = double.tryParse(value?.trim() ?? '');
                    return number == null || !number.isFinite
                        ? 'Enter a valid amount.'
                        : null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: remarks,
                  maxLength: 300,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: 'Admin remarks'),
                  validator: (value) => (value ?? '').trim().isEmpty
                      ? 'Enter the reason for the adjustment.'
                      : null,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState?.validate() != true) return;
              Navigator.pop(dialogContext, (
                double.parse(amount.text.trim()),
                remarks.text.trim(),
              ));
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    amount.dispose();
    remarks.dispose();
    if (result == null || !mounted) return;
    try {
      await callFsmBackend('decidePayrollDeduction', {
        'userId': row.employee.id,
        'period': _period,
        'decision': result.$1 < 0 ? 'approve_debit' : 'approve_credit',
        'amount': result.$1.abs(),
        'days': 0,
        'category': 'manual_salary_adjustment',
        'reference': 'salary_adjustment',
        'reason': result.$2.length >= 3
            ? result.$2
            : 'Administrator approved salary adjustment',
      });
      if (mounted) setState(() => _data = _load());
    } on FirebaseException catch (error) {
      _message(firestoreActionError(error, 'Saving the adjustment'));
    } on StateError catch (error) {
      _message(error.message);
    }
  }

  Future<void> _process() async {
    final data = await _data;
    if (!mounted || _processing) return;
    final selected = _employeeFilterUid == '__all__'
        ? data.employees
        : data.employees
              .where((e) => e.employee.id == _employeeFilterUid)
              .toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Finalize approved payroll?'),
        content: Text(
          'Only employees with approved and locked attendance for $_period can be processed. Each employee is checked independently. Payment is recorded separately.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Finalize payroll'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _processing = true);
    final messages = <String>[];
    try {
      for (final item in selected) {
        if (['processed', 'paid'].contains(item.entry?['status'])) continue;
        try {
          await callFsmBackend('finalizeApprovedPayroll', {
            'userId': item.employee.id,
            'period': _period,
          });
          messages.add('${item.employee.data()['fullName']}: finalized');
        } on FirebaseException catch (e) {
          messages.add(
            '${item.employee.data()['fullName']}: ${e.message ?? e.code}',
          );
        }
      }
      if (mounted) {
        setState(() => _data = _load());
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Payroll results'),
            content: SingleChildScrollView(
              child: Text(
                messages.isEmpty
                    ? 'No new payroll was finalized.'
                    : messages.join('\n'),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
              TextButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          const AttendanceWorkflowPage(administrator: true),
                    ),
                  );
                },
                child: const Text('Attendance approval'),
              ),
            ],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  Future<void> _markPaid(_EmployeePayroll item) async {
    if (item.entry?['status'] != 'processed' ||
        !payrollPeriodMayBeIssued(
          _period,
          employeeExitDate(item.employee.data()),
        ))
      return;
    final id =
        item.entry?['_docId'] as String? ?? '${item.employee.id}_$_period';
    try {
      await _firestore.collection('payrollEntries').doc(id).update({
        'status': 'paid',
        'paidByUid': widget.administratorUid,
        'paidAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      if (mounted) setState(() => _data = _load());
    } on FirebaseException catch (error) {
      _message(firestoreActionError(error, 'Saving the payment status'));
    }
  }

  Future<void> _setExitDate(
    QueryDocumentSnapshot<Map<String, dynamic>> employee,
  ) async {
    final previous = employeeExitDate(employee.data());
    final picked = await showDatePicker(
      context: context,
      initialDate: previous ?? DateTime(_month.year, _month.month + 1, 0),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    await employee.reference.update({
      'exitDate': employeeDateKey(picked),
      'employmentEndDate': _dateKey(picked),
      'exitDateAt': employeeExitDateBoundary(picked),
      'exitAccessUntil': employeeExitAccessBoundary(picked),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    if (mounted) setState(() => _data = _load());
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  bool get _canMoveForward {
    final next = DateTime(_month.year, _month.month + 1);
    return payrollPeriodMayBeIssued(payrollPeriodKey(next), widget.exitMonth);
  }

  void _shiftMonth(int amount) => setState(() {
    _month = DateTime(_month.year, _month.month + amount);
    _employeeFilterUid = '__all__';
    _data = _load();
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Monthly payroll')),
    body: FutureBuilder<_MonthlyPayrollData>(
      future: _data,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Payroll data could not be loaded.'));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final data = snapshot.data!;
        final visibleEmployees = _employeeFilterUid == '__all__'
            ? data.employees
            : data.employees
                  .where((item) => item.employee.id == _employeeFilterUid)
                  .toList();
        final total = visibleEmployees.fold<double>(
          0,
          (runningTotal, row) =>
              runningTotal +
              (row.entry?['status'] == 'paid'
                  ? (row.entry?['netPay'] as num? ?? row.netPay)
                  : row.netPay),
        );
        return RefreshIndicator(
          onRefresh: () async => setState(() => _data = _load()),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              _PayrollHero(
                period: _period,
                total: total,
                basis: data.salaryBasis,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  IconButton(
                    onPressed: () => _shiftMonth(-1),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Expanded(
                    child: Center(
                      child: Text(
                        _monthLabel(_month),
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: _canMoveForward ? () => _shiftMonth(1) : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              DropdownButtonFormField<String>(
                initialValue: _employeeFilterUid,
                decoration: const InputDecoration(
                  labelText: 'Employee filter',
                  prefixIcon: Icon(Icons.person_search_outlined),
                ),
                items: [
                  const DropdownMenuItem(
                    value: '__all__',
                    child: Text('All employees'),
                  ),
                  ...data.employees.map(
                    (item) => DropdownMenuItem(
                      value: item.employee.id,
                      child: Text(
                        '${_employeeName(item.employee)} · ${item.employee.data()['employeeId'] ?? item.employee.data()['username'] ?? 'Not recorded'}',
                      ),
                    ),
                  ),
                ],
                onChanged: (value) =>
                    setState(() => _employeeFilterUid = value ?? '__all__'),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _processing ? null : _process,
                icon: _processing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.calculate_outlined),
                label: Text(
                  _processing ? 'Processing…' : 'Approve and process payroll',
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Choose an employee to review or process one account at a time, or keep All employees selected for the monthly batch. Pay days are Monday to Saturday, with designated holidays paid. Approved unpaid leave and payroll adjustments affect the total.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
              if (visibleEmployees.isEmpty) const _PayrollEmpty(),
              ...visibleEmployees.map(
                (item) => _PayrollEmployeeCard(
                  item: item,
                  onAdjust:
                      item.entry?['status'] == 'paid' || item.salary == null
                      ? null
                      : () => _editAdjustment(item),
                  onMarkPaid: item.entry?['status'] != 'processed'
                      ? null
                      : () => _markPaid(item),
                  onSetExit: () => _setExitDate(item.employee),
                  onDownloadPdf:
                      item.entry?['status'] != 'processed' &&
                          item.entry?['status'] != 'paid'
                      ? null
                      : () =>
                            downloadPayslip(context, item.entry!, asPdf: true),
                  onDownloadExcel:
                      item.entry?['status'] != 'processed' &&
                          item.entry?['status'] != 'paid'
                      ? null
                      : () =>
                            downloadPayslip(context, item.entry!, asPdf: false),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class EmployeePayslipsPage extends StatelessWidget {
  const EmployeePayslipsPage({super.key, required this.userId});
  final String userId;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('My payslips')),
    body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _firestore
          .collection('payrollEntries')
          .where('userId', isEqualTo: userId)
          .where('status', whereIn: ['processed', 'paid'])
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Payslips could not be loaded.'));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final entries =
            snapshot.data!.docs.where((doc) {
              final data = doc.data();
              final period = _parseDate('${data['period']}-01');
              final now = indiaBusinessTime(DateTime.now());
              final firstAllowed = DateTime(now.year, now.month - 3, 1);
              return ['processed', 'paid'].contains(data['status']) &&
                  period != null &&
                  !period.isBefore(firstAllowed) &&
                  payrollPeriodMayBeIssued(
                    '${data['period']}',
                    employeeDate(data['exitDate']),
                  );
            }).toList()..sort(
              (a, b) => (b.data()['period'] as String? ?? '').compareTo(
                a.data()['period'] as String? ?? '',
              ),
            );
        if (entries.isEmpty) {
          return const Center(
            child: Text('Finalized payslips will appear here.'),
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: entries.length,
          itemBuilder: (context, index) {
            final data = entries[index].data();
            return Card(
              child: ListTile(
                leading: const CircleAvatar(
                  child: Icon(Icons.receipt_long_outlined),
                ),
                title: Text(
                  _monthLabel(
                    _parseDate('${data['period']}-01') ?? DateTime.now(),
                  ),
                ),
                subtitle: Text(
                  '${data['status']} · ₹${_money(data['netPay'])}',
                ),
                trailing: PopupMenuButton<String>(
                  onSelected: (format) =>
                      downloadPayslip(context, data, asPdf: format == 'pdf'),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'pdf', child: Text('Download PDF')),
                    PopupMenuItem(
                      value: 'excel',
                      child: Text('Download Excel'),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    ),
  );
}

class EmployeeExitPortal extends StatelessWidget {
  const EmployeeExitPortal({
    super.key,
    required this.userId,
    required this.profile,
    required this.onSignOut,
  });
  final String userId;
  final Map<String, dynamic> profile;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final exit = employeeExitDate(profile);
    final deadline = employeeExitAccessUntil(profile);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Employee exit access'),
        actions: [
          IconButton(
            tooltip: 'Sign out',
            onPressed: onSignOut,
            icon: const Icon(Icons.logout_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    profile['fullName'] as String? ?? 'Employee',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'This account is in its four-day exit access period. Download your available documents before access ends.',
                  ),
                  const SizedBox(height: 12),
                  _ExitInfoLine(
                    label: 'Employee ID',
                    value: '${profile['employeeId'] ?? '—'}',
                  ),
                  _ExitInfoLine(
                    label: 'Username',
                    value: '@${profile['username'] ?? '—'}',
                  ),
                  _ExitInfoLine(
                    label: 'Department',
                    value: '${profile['department'] ?? '—'}',
                  ),
                  _ExitInfoLine(
                    label: 'Designation',
                    value: '${profile['designation'] ?? '—'}',
                  ),
                  _ExitInfoLine(
                    label: 'Date of joining',
                    value: employeeJoiningDate(profile) == null
                        ? '—'
                        : employeeDateKey(employeeJoiningDate(profile)!),
                  ),
                  _ExitInfoLine(
                    label: 'Exit date',
                    value: exit == null ? '—' : employeeDateKey(exit),
                  ),
                  _ExitInfoLine(
                    label: 'Access ends',
                    value:
                        deadline?.toLocal().toString().substring(0, 16) ?? '—',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _firestore
                .collection('payrollEntries')
                .where('userId', isEqualTo: userId)
                .where('status', whereIn: ['processed', 'paid'])
                .snapshots(),
            builder: (context, snapshot) {
              if (snapshot.hasError)
                return const Card(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('Available payslips could not be loaded.'),
                  ),
                );
              if (!snapshot.hasData)
                return const Center(child: CircularProgressIndicator());
              final now = indiaBusinessTime(DateTime.now());
              final firstAllowed = DateTime(now.year, now.month - 3, 1);
              final entries =
                  snapshot.data!.docs
                      .where((doc) {
                        final row = doc.data();
                        final period = _parseDate('${row['period']}-01');
                        return ['processed', 'paid'].contains(row['status']) &&
                            period != null &&
                            !period.isBefore(firstAllowed) &&
                            payrollPeriodMayBeIssued('${row['period']}', exit);
                      })
                      .map((doc) => doc.data())
                      .toList()
                    ..sort(
                      (a, b) => '${b['period'] ?? ''}'.compareTo(
                        '${a['period'] ?? ''}',
                      ),
                    );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Payslips · latest 3 months',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (entries.isEmpty)
                    const Card(
                      child: ListTile(
                        title: Text(
                          'No paid payslips are available in the last three months.',
                        ),
                      ),
                    ),
                  ...entries.map(
                    (data) => Card(
                      child: ListTile(
                        leading: const Icon(Icons.receipt_long_outlined),
                        title: Text(
                          _monthLabel(
                            _parseDate('${data['period']}-01') ??
                                DateTime.now(),
                          ),
                        ),
                        subtitle: Text(
                          '${data['status']} · ₹${_money(data['netPay'])}',
                        ),
                        trailing: PopupMenuButton<String>(
                          onSelected: (format) => downloadPayslip(
                            context,
                            data,
                            asPdf: format == 'pdf',
                          ),
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'pdf',
                              child: Text('Download PDF'),
                            ),
                            PopupMenuItem(
                              value: 'excel',
                              child: Text('Download Excel'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => _downloadExitSummary(
                      context,
                      profile,
                      entries,
                      asPdf: true,
                    ),
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: const Text('Download exit information (PDF)'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _downloadExitSummary(
                      context,
                      profile,
                      entries,
                      asPdf: false,
                    ),
                    icon: const Icon(Icons.table_view_outlined),
                    label: const Text('Download exit information (Excel)'),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _ExitInfoLine extends StatelessWidget {
  const _ExitInfoLine({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        SizedBox(
          width: 130,
          child: Text(label, style: Theme.of(context).textTheme.bodySmall),
        ),
        Expanded(child: Text(value)),
      ],
    ),
  );
}

Future<void> _downloadExitSummary(
  BuildContext context,
  Map<String, dynamic> profile,
  List<Map<String, dynamic>> entries, {
  required bool asPdf,
}) async {
  final rows = <List<String>>[
    ['Employee exit information', ''],
    ['Name', '${profile['fullName'] ?? 'Employee'}'],
    ['Username', '${profile['username'] ?? '—'}'],
    ['Employee ID', '${profile['employeeId'] ?? '—'}'],
    ['Email', '${profile['email'] ?? '—'}'],
    ['Mobile', '${profile['mobileNumber'] ?? '—'}'],
    ['Department', '${profile['department'] ?? '—'}'],
    ['Designation', '${profile['designation'] ?? '—'}'],
    [
      'Date of joining',
      employeeJoiningDate(profile) == null
          ? '—'
          : employeeDateKey(employeeJoiningDate(profile)!),
    ],
    [
      'Exit date',
      employeeExitDate(profile) == null
          ? '—'
          : employeeDateKey(employeeExitDate(profile)!),
    ],
    ['Available paid payslips', '${entries.length}'],
    for (final entry in entries)
      [
        '${entry['period'] ?? 'Period'} payslip',
        'Net paid ₹${_money(entry['netPay'])}',
      ],
  ];
  try {
    if (asPdf) {
      final doc = pw.Document();
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          build: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                'ECH EL BEE · EMPLOYEE EXIT INFORMATION',
                style: pw.TextStyle(
                  fontSize: 17,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 16),
              pw.TableHelper.fromTextArray(
                data: rows,
                headerCount: 0,
                cellStyle: const pw.TextStyle(fontSize: 10),
                cellPadding: const pw.EdgeInsets.all(7),
              ),
            ],
          ),
        ),
      );
      final bytes = await doc.save();
      if (!context.mounted) return;
      await saveAndOfferPdf(
        context,
        name: 'employee_exit_${profile['username'] ?? 'employee'}',
        bytes: bytes,
      );
    } else {
      final workbook = Excel.createExcel();
      workbook.rename('Sheet1', 'Exit information');
      final sheet = workbook['Exit information'];
      for (final row in rows) {
        sheet.appendRow(row.map(TextCellValue.new).toList());
      }
      final bytes = workbook.encode();
      if (bytes == null)
        throw StateError('Could not create the exit information file.');
      await FileSaver.instance.saveToDownloads(
        name: 'employee_exit_${profile['username'] ?? 'employee'}',
        bytes: Uint8List.fromList(bytes),
        fileExtension: 'xlsx',
        mimeType: MimeType.custom,
        customMimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        subfolder: 'EchElBeeFSM',
      );
    }
    if (context.mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Exit information downloaded.')),
      );
  } catch (_) {
    if (context.mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Exit information could not be downloaded.'),
        ),
      );
  }
}

Future<void> downloadPayslip(
  BuildContext context,
  Map<String, dynamic> data, {
  required bool asPdf,
}) async {
  final period = data['period'] as String? ?? '';
  if (!payrollPeriodMayBeIssued(period, employeeDate(data['exitDate'])) ||
      !['processed', 'paid'].contains(data['status'])) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('This payslip is not available for issue.')),
    );
    return;
  }
  final employee = (data['employeeName'] as String? ?? 'employee').replaceAll(
    RegExp(r'[^A-Za-z0-9_-]+'),
    '_',
  );
  final rows = buildOptionAPayslipRows(Map<String, Object?>.from(data));
  try {
    if (asPdf) {
      final bytes = await buildOptionAPayslipPdf(
        Map<String, Object?>.from(data),
        companyLogo: (await rootBundle.load('assets/echelbee_company_logo.jpg'))
            .buffer
            .asUint8List(),
      );
      if (!context.mounted) return;
      await saveAndOfferPdf(
        context,
        name: 'payslip_${employee}_$period',
        bytes: bytes,
      );
    } else {
      final workbook = Excel.createExcel();
      workbook.rename('Sheet1', 'Payslip');
      final sheet = workbook['Payslip'];
      for (final row in rows) {
        sheet.appendRow(row.map(TextCellValue.new).toList());
      }
      final bytes = workbook.encode();
      if (bytes == null) {
        throw StateError('Could not create the payslip spreadsheet.');
      }
      await FileSaver.instance.saveToDownloads(
        name: 'payslip_${employee}_$period',
        bytes: Uint8List.fromList(bytes),
        fileExtension: 'xlsx',
        mimeType: MimeType.custom,
        customMimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        subfolder: 'EchElBeeFSM',
      );
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            asPdf
                ? 'Payslip PDF downloaded.'
                : 'Payslip Excel file downloaded.',
          ),
        ),
      );
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Payslip could not be downloaded.')),
      );
    }
  }
}

class _PayrollHero extends StatelessWidget {
  const _PayrollHero({
    required this.period,
    required this.total,
    required this.basis,
  });
  final String period;
  final double total;
  final String basis;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final gradient = isDark
        ? [scheme.surfaceContainerHighest, scheme.surface]
        : [scheme.primary, scheme.tertiary];
    final foreground = isDark ? scheme.onSurface : scheme.onPrimary;
    final mutedForeground = foreground.withValues(alpha: .78);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: gradient),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Payroll overview', style: TextStyle(color: mutedForeground)),
          const SizedBox(height: 7),
          Text(
            '₹${_money(total)}',
            style: TextStyle(
              color: foreground,
              fontSize: 26,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            '$period · ${basis == 'calendar_days' ? 'calendar-day' : 'scheduled-workday'} proration',
            style: TextStyle(color: mutedForeground),
          ),
        ],
      ),
    );
  }
}

class _PayrollEmployeeCard extends StatelessWidget {
  const _PayrollEmployeeCard({
    required this.item,
    required this.onMarkPaid,
    required this.onSetExit,
    required this.onDownloadPdf,
    required this.onDownloadExcel,
    this.onAdjust,
  });
  final _EmployeePayroll item;
  final VoidCallback? onMarkPaid;
  final VoidCallback onSetExit;
  final VoidCallback? onDownloadPdf;
  final VoidCallback? onDownloadExcel;
  final VoidCallback? onAdjust;

  @override
  Widget build(BuildContext context) {
    final status = item.entry?['status'] as String? ?? 'not processed';
    final amount = ['processed', 'paid'].contains(item.entry?['status'])
        ? (item.entry?['netPay'] as num? ?? item.netPay).toDouble()
        : item.netPay;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const CircleAvatar(child: Icon(Icons.person_outline)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _employeeName(item.employee),
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      ),
                      Text(
                        '${item.employee.data()['employeeId'] ?? 'No employee ID'} · Present ${item.entry?['presentDays'] ?? item.presentDays} day(s) · ${status.toUpperCase()}',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  onSelected: (value) {
                    if (value == 'adjust') onAdjust?.call();
                    if (value == 'exit') onSetExit();
                    if (value == 'pdf') onDownloadPdf?.call();
                    if (value == 'excel') onDownloadExcel?.call();
                  },
                  itemBuilder: (_) => [
                    if (onAdjust != null)
                      const PopupMenuItem(
                        value: 'adjust',
                        child: Text('Payroll adjustment'),
                      ),
                    const PopupMenuItem(
                      value: 'exit',
                      child: Text('Set exit date'),
                    ),
                    if (onDownloadPdf != null)
                      const PopupMenuItem(
                        value: 'pdf',
                        child: Text('Download PDF'),
                      ),
                    if (onDownloadExcel != null)
                      const PopupMenuItem(
                        value: 'excel',
                        child: Text('Download Excel'),
                      ),
                  ],
                ),
              ],
            ),
            const Divider(height: 20),
            Row(
              children: [
                Expanded(
                  child: _PayrollMetric(
                    label: 'Monthly gross',
                    value:
                        '₹${_money(item.entry?['monthlyGross'] ?? item.monthlyGross)}',
                  ),
                ),
                Expanded(
                  child: _PayrollMetric(
                    label: 'Unpaid leave',
                    value:
                        '${item.entry?['unpaidLeaveDays'] ?? item.unpaidDays} day(s)',
                  ),
                ),
                Expanded(
                  child: _PayrollMetric(
                    label: 'Net pay',
                    value: '₹${_money(amount)}',
                  ),
                ),
              ],
            ),
            if (item.latePenaltyUnpaidDays > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  item.latePenaltyExcessPolicy == 'manual_review'
                      ? 'Review required: ${item.latePenaltyUnpaidDays.toStringAsFixed(2)} excess late-penalty day(s) are potential Loss of Pay and are excluded from automatic payroll.'
                      : '${item.latePenaltyUnpaidDays.toStringAsFixed(2)} excess late-penalty day(s) are included as Loss of Pay.',
                  style: TextStyle(
                    color: item.latePenaltyExcessPolicy == 'manual_review'
                        ? Theme.of(context).colorScheme.error
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            if (item.salary == null && item.entry == null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  'Set a base salary before processing this employee.',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else if (onMarkPaid != null)
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonalIcon(
                  onPressed: onMarkPaid,
                  icon: const Icon(Icons.payments_outlined),
                  label: const Text('Mark paid'),
                ),
              )
            else if (status == 'paid')
              const Align(
                alignment: Alignment.centerRight,
                child: Chip(
                  avatar: Icon(Icons.check_circle, size: 18),
                  label: Text('Paid'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PayrollMetric extends StatelessWidget {
  const _PayrollMetric({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: TextStyle(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontSize: 11,
        ),
      ),
      Text(
        value,
        style: TextStyle(
          color: Theme.of(context).colorScheme.onSurface,
          fontWeight: FontWeight.w800,
        ),
      ),
    ],
  );
}

class _PayrollEmpty extends StatelessWidget {
  const _PayrollEmpty();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(32),
    child: Column(
      children: [
        Icon(
          Icons.payments_outlined,
          size: 40,
          color: Theme.of(context).colorScheme.primary,
        ),
        SizedBox(height: 8),
        Text(
          'No employees to process.',
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );
}

class _EmployeePayroll {
  const _EmployeePayroll({
    required this.employee,
    required this.entry,
    required this.salary,
    required this.base,
    required this.monthlyGross,
    required this.monthlyDeductions,
    required this.basisDays,
    required this.activeDays,
    required this.unpaidDays,
    this.adjustment = 0,
    this.remarks = '',
    required this.netPay,
    required this.earningsBreakdown,
    required this.deductionsBreakdown,
    required this.leaveBalanceSnapshot,
    this.punchVersions = const {},
    required this.presentDays,
    required this.latePenaltyDays,
    required this.latePenaltyDates,
    required this.latePenaltyUnpaidDays,
    required this.latePenaltyExcessPolicy,
  });
  final QueryDocumentSnapshot<Map<String, dynamic>> employee;
  final Map<String, dynamic>? entry;
  final Map<String, dynamic>? salary;
  final double base;
  final double monthlyGross;
  final double monthlyDeductions;
  final int basisDays;
  final int activeDays;
  final double unpaidDays;
  final double adjustment;
  final String remarks;
  final double netPay;
  final List<Map<String, dynamic>> earningsBreakdown;
  final List<Map<String, dynamic>> deductionsBreakdown;
  final List<Map<String, Object>> leaveBalanceSnapshot;
  final Map<String, String> punchVersions;
  final int presentDays;
  final double latePenaltyDays;
  final List<String> latePenaltyDates;
  final double latePenaltyUnpaidDays;
  final String latePenaltyExcessPolicy;
}

class _MonthlyPayrollData {
  const _MonthlyPayrollData({
    required this.employees,
    required this.holidays,
    required this.salaryBasis,
  });
  final List<_EmployeePayroll> employees;
  final int holidays;
  final String salaryBasis;
}

int _basisDays(
  DateTime start,
  DateTime end,
  Set<String> holidays,
  String basis,
) {
  if (end.isBefore(start)) return 0;
  var count = 0;
  for (
    var date = DateTime(start.year, start.month, start.day);
    !date.isAfter(end);
    date = date.add(const Duration(days: 1))
  ) {
    if (date.weekday <= DateTime.saturday) count++;
  }
  return count;
}

DateTime? _parseDate(dynamic value) {
  if (value is Timestamp) {
    final date = value.toDate();
    return DateTime(date.year, date.month, date.day);
  }
  if (value is String) return DateTime.tryParse(value);
  return null;
}

String _dateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
String _monthLabel(DateTime date) =>
    '${_monthNames[date.month - 1]} ${date.year}';
const _monthNames = [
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
String _employeeName(QueryDocumentSnapshot<Map<String, dynamic>> employee) =>
    employee.data()['fullName'] as String? ?? 'Employee';
String _money(dynamic value) => ((value as num?) ?? 0).toStringAsFixed(2);
String _formatTimestamp(dynamic value) {
  if (value is! Timestamp) return 'Just now';
  final date = indiaBusinessTime(value.toDate());
  return '${_dateKey(date)} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
}

String _punchVersion(Map<String, dynamic> row) => jsonEncode([
  (row['eventAt'] as Timestamp?)?.microsecondsSinceEpoch,
  (row['createdAt'] as Timestamp?)?.microsecondsSinceEpoch,
  row['voided'] == true,
  row['networkStatus'],
  row['clockApprovedBy'],
]);

Future<_MonthlyPayrollData> _calculateMonth(
  DateTime month, {
  String? exitedEmployeeUid,
}) async {
  final period = _dateKey(DateTime(month.year, month.month, 1)).substring(0, 7);
  final start = DateTime(month.year, month.month, 1);
  final end = DateTime(month.year, month.month + 1, 0);
  final values = await Future.wait([
    _firestore.collection('users').where('role', isEqualTo: 'employee').get(),
    _firestore.collection('salaryRecords').get(),
    _firestore.collection('holidays').get(),
    _firestore
        .collection('leaveRequests')
        .where('status', isEqualTo: 'approved')
        .get(),
    _firestore
        .collection('payrollEntries')
        .where('period', isEqualTo: period)
        .get(),
    _firestore
        .collection('attendance')
        .where('workDate', isGreaterThanOrEqualTo: _dateKey(start))
        .where('workDate', isLessThanOrEqualTo: _dateKey(end))
        .get(),
    _firestore.collection('appSettings').doc('organization').get(),
    _firestore
        .collection('payrollAdjustments')
        .where('period', isEqualTo: period)
        .get(),
    _firestore
        .collection('lateArrivalPenaltyLedger')
        .where('period', isLessThanOrEqualTo: period)
        .get(),
  ]);
  final users = (values[0] as QuerySnapshot<Map<String, dynamic>>).docs;
  final salaries = (values[1] as QuerySnapshot<Map<String, dynamic>>).docs;
  final holidays = (values[2] as QuerySnapshot<Map<String, dynamic>>).docs
      .where((doc) => doc.data()['isDeleted'] != true)
      .map((doc) => doc.data()['date'])
      .whereType<String>()
      .toSet();
  final leaves = (values[3] as QuerySnapshot<Map<String, dynamic>>).docs;
  final entries = (values[4] as QuerySnapshot<Map<String, dynamic>>).docs;
  final attendance = (values[5] as QuerySnapshot<Map<String, dynamic>>).docs;
  final settings =
      (values[6] as DocumentSnapshot<Map<String, dynamic>>).data() ??
      const <String, dynamic>{};
  final latePenaltyExcessPolicy =
      settings['latePenaltyExcessPayrollPolicy'] == 'manual_review'
      ? 'manual_review'
      : 'automatic_lop';
  final latestSalary = <String, Map<String, dynamic>>{};
  for (final doc in salaries) {
    final row = doc.data();
    final uid = row['userId'] as String?;
    if (uid == null) continue;
    final effective = row['effectiveFrom'] as String? ?? '';
    if (effective.compareTo(_dateKey(end)) > 0) continue;
    final previous = latestSalary[uid];
    if (previous == null ||
        effective.compareTo(previous['effectiveFrom'] as String? ?? '') > 0) {
      latestSalary[uid] = row;
    }
  }
  final entryByUser = <String, Map<String, dynamic>>{};
  for (final doc in entries) {
    final row = doc.data();
    final uid = row['userId'] as String?;
    if (uid != null) entryByUser[uid] = {...row, '_docId': doc.id};
  }
  final versionsByEmployee = <String, Map<String, String>>{};
  for (final punch in attendance) {
    final uid = punch.data()['userId'];
    if (uid is String)
      (versionsByEmployee[uid] ??= {})[punch.id] = _punchVersion(punch.data());
  }
  final checkIns = <String, Set<String>>{};
  for (final doc in attendance) {
    final row = doc.data();
    if (row['eventType'] != 'checkIn' || row['voided'] == true) continue;
    final uid = row['userId'] as String?;
    final day = row['workDate'] as String?;
    if (uid != null && day != null) (checkIns[uid] ??= <String>{}).add(day);
  }
  final leaveByUser = <String, List<Map<String, dynamic>>>{};
  for (final doc in leaves) {
    final row = doc.data();
    final uid = row['userId'] as String?;
    if (uid != null) (leaveByUser[uid] ??= []).add(row);
  }
  final adjustments = {
    for (final doc in (values[7] as QuerySnapshot<Map<String, dynamic>>).docs)
      doc.data()['userId']: doc.data(),
  };
  const basis = 'scheduled_workdays';
  final monthBasisDays = _basisDays(start, end, holidays, basis);
  final accrualValues = settings['monthlyLeaveAccrual'] is Map
      ? Map<String, dynamic>.from(settings['monthlyLeaveAccrual'] as Map)
      : const <String, dynamic>{};
  final annualValues = settings['annualLeaveEntitlements'] is Map
      ? Map<String, dynamic>.from(settings['annualLeaveEntitlements'] as Map)
      : const <String, dynamic>{};
  final carryValues = settings['leaveCarryForwardCaps'] is Map
      ? Map<String, dynamic>.from(settings['leaveCarryForwardCaps'] as Map)
      : const <String, dynamic>{};
  final leaveAccrual = <String, double>{
    'Casual Leave': 13 / 12,
    'Sick Leave': 7 / 12,
    for (final entry in accrualValues.entries)
      entry.key: (entry.value as num?)?.toDouble() ?? 0,
  };
  final annualEntitlements = <String, double>{
    for (final entry in annualValues.entries)
      entry.key: (entry.value as num?)?.toDouble() ?? 0,
  };
  final carryForwardCaps = <String, double>{
    for (final entry in carryValues.entries)
      if (entry.value is num) entry.key: (entry.value as num).toDouble(),
  };
  final penaltiesByUser = <String, List<Map<String, dynamic>>>{};
  for (final doc in (values[8] as QuerySnapshot<Map<String, dynamic>>).docs) {
    final row = doc.data();
    final uid = row['userId'] as String?;
    if (uid != null) (penaltiesByUser[uid] ??= []).add(row);
  }
  final calculations = <_EmployeePayroll>[];
  for (final employee in users) {
    final profile = employee.data();
    if (profile['isDeleted'] == true ||
        (exitedEmployeeUid != null && employee.id != exitedEmployeeUid) ||
        (exitedEmployeeUid == null && !currentEmployee(profile)))
      continue;
    final adjustment = adjustments[employee.id] ?? const <String, dynamic>{};
    final adjustmentAmount = (adjustment['amount'] as num?)?.toDouble() ?? 0;
    final remarks = adjustment['remarks'] as String? ?? '';
    final joiningDate = employeeJoiningDate(profile) ?? start;
    final endDate = employeeExitDate(profile);
    if (joiningDate.isAfter(end) ||
        (endDate != null && endDate.isBefore(start)))
      continue;
    final salary = latestSalary[employee.id];
    final entry = entryByUser[employee.id];
    if (salary == null && entry == null) {
      calculations.add(
        _EmployeePayroll(
          employee: employee,
          entry: null,
          salary: null,
          base: 0,
          monthlyGross: 0,
          monthlyDeductions: 0,
          basisDays: monthBasisDays,
          activeDays: 0,
          unpaidDays: 0,
          netPay: 0,
          earningsBreakdown: const [],
          deductionsBreakdown: const [],
          leaveBalanceSnapshot: const [],
          punchVersions: versionsByEmployee[employee.id] ?? const {},
          presentDays: (checkIns[employee.id] ?? {}).length,
          latePenaltyDays: 0,
          latePenaltyDates: const [],
          latePenaltyUnpaidDays: 0,
          latePenaltyExcessPolicy: latePenaltyExcessPolicy,
        ),
      );
      continue;
    }
    final base =
        (salary?['baseMonthlySalary'] as num? ??
                entry?['baseMonthlySalary'] as num? ??
                0)
            .toDouble();
    var additions = 0.0;
    final rawSlabs = salary?['salarySlabs'] ?? entry?['salarySlabs'];
    final itemized = rawSlabs is List && rawSlabs.isNotEmpty;
    var monthlyDeductions = itemized
        ? 0.0
        : (salary?['monthlyDeduction'] as num? ?? 0).toDouble();
    final earningsBreakdown = <Map<String, dynamic>>[
      {'label': 'Basic', 'amount': base, 'kind': 'earning'},
    ];
    final deductionsBreakdown = <Map<String, dynamic>>[];
    if (monthlyDeductions > 0) {
      deductionsBreakdown.add({
        'label': 'Other deductions',
        'amount': monthlyDeductions,
        'kind': 'deduction',
      });
    }
    if (rawSlabs is List) {
      for (final item in rawSlabs.whereType<Map>()) {
        final amount = (item['amount'] as num? ?? 0).toDouble();
        final slab = Map<String, dynamic>.from(item);
        if (item['kind'] == 'deduction') {
          monthlyDeductions += amount;
          deductionsBreakdown.add(slab);
        } else {
          additions += amount;
          earningsBreakdown.add(slab);
        }
      }
    }
    final fixedAllowance = itemized
        ? 0.0
        : (salary?['fixedAllowance'] as num? ?? 0).toDouble();
    if (fixedAllowance > 0 &&
        !earningsBreakdown.any((row) => row['label'] == 'Fixed allowance')) {
      additions += fixedAllowance;
      earningsBreakdown.add({
        'label': 'Fixed allowance',
        'amount': fixedAllowance,
        'kind': 'earning',
      });
    }
    if (salary == null && entry != null) {
      final savedEarnings = entry['earningsBreakdown'];
      if (savedEarnings is List) {
        earningsBreakdown
          ..clear()
          ..addAll(
            savedEarnings.whereType<Map>().map(
              (row) => Map<String, dynamic>.from(row),
            ),
          );
      }
      final savedDeductions = entry['deductionsBreakdown'];
      if (savedDeductions is List) {
        deductionsBreakdown
          ..clear()
          ..addAll(
            savedDeductions.whereType<Map>().map(
              (row) => Map<String, dynamic>.from(row),
            ),
          );
      }
      if (entry['monthlyGrossEarnings'] is num) {
        additions = (entry['monthlyGrossEarnings'] as num).toDouble() - base;
      }
      if (entry['monthlyDeductions'] is num) {
        monthlyDeductions = (entry['monthlyDeductions'] as num).toDouble();
      }
    }
    final monthlyGross = (base + additions)
        .clamp(0, double.infinity)
        .toDouble();
    if (salary == null &&
        entry != null &&
        entry['monthlyDeductions'] is! num &&
        entry['monthlyGross'] is num) {
      final listed = deductionsBreakdown.fold<double>(
        0,
        (sum, row) => sum + ((row['amount'] as num?)?.toDouble() ?? 0),
      );
      final inferred = monthlyGross - (entry['monthlyGross'] as num).toDouble();
      if (inferred > monthlyDeductions) monthlyDeductions = inferred;
      if (monthlyDeductions > listed) {
        deductionsBreakdown.add({
          'label': 'Other deductions',
          'amount': monthlyDeductions - listed,
          'kind': 'deduction',
        });
      }
    }
    if (salary == null && entry != null) {
      final savedGross = entry['monthlyGrossEarnings'];
      if (savedGross is num && savedGross.toDouble() > monthlyGross) {
        earningsBreakdown.add({
          'label': 'Other earnings',
          'amount': savedGross.toDouble() - monthlyGross,
          'kind': 'earning',
        });
      }
      final listedDeductionTotal = deductionsBreakdown.fold<double>(
        0,
        (sum, row) => sum + ((row['amount'] as num?)?.toDouble() ?? 0),
      );
      if (monthlyDeductions > listedDeductionTotal) {
        deductionsBreakdown.add({
          'label': 'Other deductions',
          'amount': monthlyDeductions - listedDeductionTotal,
          'kind': 'deduction',
        });
      }
    }
    var activeStart = joiningDate;
    if (activeStart.isBefore(start)) activeStart = start;
    var activeEnd = endDate ?? end;
    if (activeEnd.isAfter(end)) activeEnd = end;
    if (activeEnd.isBefore(activeStart)) {
      activeEnd = activeStart.subtract(const Duration(days: 1));
    }
    final activeDays = _basisDays(activeStart, activeEnd, holidays, basis);
    final leaveBalanceSnapshot = buildLeaveBalanceSnapshot(
      joiningDate: joiningDate,
      periodStart: start,
      periodEnd: end,
      exitDate: endDate,
      monthlyAccrual: leaveAccrual,
      annualEntitlements: annualEntitlements,
      approvedLeaves: (leaveByUser[employee.id] ?? const [])
          .map((row) => Map<String, Object?>.from(row))
          .toList(),
      holidays: holidays,
      carryForwardCaps: carryForwardCaps,
      approvedLatePenalties: (penaltiesByUser[employee.id] ?? const [])
          .map<Map<String, Object?>>(
            (row) => {
              'period': row['period'] ?? '',
              'penaltyDays': row['penaltyDays'] ?? 0,
            },
          )
          .toList(),
    );
    final latePenaltyRows = (penaltiesByUser[employee.id] ?? const [])
        .where((row) => row['period'] == period)
        .toList();
    final latePenaltyDays = latePenaltyRows.fold<double>(
      0,
      (total, row) => total + ((row['penaltyDays'] as num?)?.toDouble() ?? 0),
    );
    final latePenaltyDates =
        latePenaltyRows
            .expand((row) => (row['lateDates'] as List? ?? const []))
            .whereType<String>()
            .toSet()
            .toList()
          ..sort();
    final totalUnpaidDays = leaveBalanceSnapshot.fold<double>(
      0,
      (days, row) => days + row.unpaid,
    );
    final latePenaltyUnpaidDays = leaveBalanceSnapshot.fold<double>(
      0,
      (days, row) => days + row.latePenaltyUnpaidDays,
    );
    final unpaidDays = payrollUnpaidDayCount(
      totalUnpaidLeaveDays: totalUnpaidDays,
      latePenaltyUnpaidDays: latePenaltyUnpaidDays,
      latePenaltyPolicy: latePenaltyExcessPolicy,
    ).clamp(0, activeDays).toDouble();
    final proration = calculatePayrollProration(
      monthlyGross: monthlyGross,
      monthlyDeductions: monthlyDeductions,
      basisDays: monthBasisDays,
      activeDays: activeDays,
      unpaidLeaveDays: unpaidDays,
      adjustment: adjustmentAmount,
    );
    final finalEntry =
        entry != null && ['processed', 'paid'].contains(entry['status']);
    calculations.add(
      _EmployeePayroll(
        employee: employee,
        entry: entry,
        salary: salary,
        base: finalEntry
            ? (entry['baseMonthlySalary'] as num?)?.toDouble() ?? base
            : base,
        monthlyGross: finalEntry
            ? (entry['monthlyGrossEarnings'] as num?)?.toDouble() ??
                  monthlyGross
            : monthlyGross,
        monthlyDeductions: finalEntry
            ? (entry['monthlyDeductions'] as num?)?.toDouble() ??
                  monthlyDeductions
            : monthlyDeductions,
        basisDays: finalEntry
            ? (entry['monthBasisDays'] as num?)?.toInt() ?? monthBasisDays
            : monthBasisDays,
        activeDays: finalEntry
            ? (entry['activeDays'] as num?)?.toInt() ?? activeDays
            : activeDays,
        unpaidDays: finalEntry
            ? (entry['unpaidLeaveDays'] as num?)?.toDouble() ?? unpaidDays
            : unpaidDays,
        adjustment: finalEntry
            ? (entry['payrollAdjustment'] as num?)?.toDouble() ??
                  adjustmentAmount
            : adjustmentAmount,
        remarks: remarks,
        netPay: entry != null && ['processed', 'paid'].contains(entry['status'])
            ? (entry['netPay'] as num).toDouble()
            : proration.netPay,
        earningsBreakdown: earningsBreakdown,
        deductionsBreakdown: deductionsBreakdown,
        leaveBalanceSnapshot: leaveBalanceSnapshot
            .map((row) => row.toMap())
            .toList(),
        punchVersions: versionsByEmployee[employee.id] ?? const {},
        presentDays: finalEntry
            ? (entry['presentDays'] as num?)?.toInt() ??
                  (checkIns[employee.id] ?? {}).length
            : (checkIns[employee.id] ?? {}).length,
        latePenaltyDays: latePenaltyDays,
        latePenaltyDates: latePenaltyDates,
        latePenaltyUnpaidDays: latePenaltyUnpaidDays,
        latePenaltyExcessPolicy: latePenaltyExcessPolicy,
      ),
    );
  }
  calculations.sort(
    (a, b) =>
        _employeeName(a.employee)
            .toLowerCase()
            .compareTo(_employeeName(b.employee).toLowerCase()),
  );
  return _MonthlyPayrollData(
    employees: calculations,
    holidays: holidays.length,
    salaryBasis: basis,
  );
}

String payrollPeriodKey(DateTime month) =>
    _dateKey(DateTime(month.year, month.month, 1)).substring(0, 7);

/// Reconcile the previous month's drafts and today's approval reminder.
Future<void> prepareMonthlyPayroll(String administratorUid) async {
  final now = indiaBusinessTime(DateTime.now());
  final month = DateTime(now.year, now.month - 1);
  final period = payrollPeriodKey(month);
  final day = employeeDateKey(now);
  final run = _firestore.collection('payrollPreparation').doc(period);
  final reminder = _firestore
      .collection('notifications')
      .doc('payroll_${day}_$administratorUid');

  final data = await _calculateMonth(month);
  for (final row in data.employees) {
    if (row.salary == null ||
        row.activeDays == 0 ||
        (row.entry != null && row.entry?['status'] != 'draft'))
      continue;
    final entry = _firestore
        .collection('payrollEntries')
        .doc('${row.employee.id}_$period');
    await _firestore.runTransaction((transaction) async {
      final saved = await transaction.get(entry);
      if (saved.exists && saved.data()?['status'] != 'draft') return;
      transaction.set(
        entry,
        _payrollEntry(row, month, administratorUid, approved: false),
      );
    });
  }
  final pending = data.employees
      .where(
        (row) =>
            row.entry?['status'] != 'processed' &&
            row.entry?['status'] != 'paid',
      )
      .length;
  await _firestore.runTransaction((transaction) async {
    final existing = await transaction.get(reminder);
    transaction.set(run, {'lastPreparedDay': day}, SetOptions(merge: true));
    if (now.day <= 5 && pending > 0 && !existing.exists) {
      transaction.set(reminder, {
        'userId': administratorUid,
        'type': 'payroll_approval',
        'title': 'Payroll approval due',
        'message':
            '${_monthLabel(month)}: $pending employee(s) still need payroll review.',
        'read': false,
        'createdAt': FieldValue.serverTimestamp(),
      });
    }
  });
}

bool payrollPeriodMayBeIssued(
  String period,
  DateTime? exit, {
  DateTime? clock,
}) {
  if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(period)) return false;
  final today = indiaBusinessTime(clock ?? DateTime.now());
  final current = payrollPeriodKey(today);
  if (period.compareTo(current) < 0) return true;
  return period == current &&
      exit != null &&
      payrollPeriodKey(exit) == period &&
      employeeDateKey(exit).compareTo(employeeDateKey(today)) <= 0;
}

Map<String, dynamic> _payrollEntry(
  _EmployeePayroll item,
  DateTime month,
  String adminUid, {
  required bool approved,
}) => {
  'userId': item.employee.id,
  'employeeName': _employeeName(item.employee),
  'employeeId': item.employee.data()['employeeId'] ?? '',
  'dateOfJoining': employeeDateKey(
    employeeJoiningDate(item.employee.data()) ??
        DateTime(month.year, month.month, 1),
  ),
  'exitDate': employeeExitDate(item.employee.data()) == null
      ? ''
      : employeeDateKey(employeeExitDate(item.employee.data())!),
  'period': payrollPeriodKey(month),
  'baseMonthlySalary': item.base,
  'monthlyGross': item.monthlyGross,
  'monthlyGrossEarnings': item.monthlyGross,
  'monthlyDeductions': item.monthlyDeductions,
  'grossPay': calculatePayrollProration(
    monthlyGross: item.monthlyGross,
    monthlyDeductions: item.monthlyDeductions,
    basisDays: item.basisDays,
    activeDays: item.activeDays,
    unpaidLeaveDays: item.unpaidDays,
  ).grossPay,
  'deductionPay': calculatePayrollProration(
    monthlyGross: item.monthlyGross,
    monthlyDeductions: item.monthlyDeductions,
    basisDays: item.basisDays,
    activeDays: item.activeDays,
    unpaidLeaveDays: item.unpaidDays,
  ).deductionPay,
  'paidBasisDays': item.basisDays <= 0
      ? 0
      : (item.activeDays - item.unpaidDays).clamp(0, item.basisDays),
  'salarySlabs':
      item.salary?['salarySlabs'] ?? item.entry?['salarySlabs'] ?? const [],
  'earningsBreakdown': item.earningsBreakdown,
  'deductionsBreakdown': item.deductionsBreakdown,
  'leaveBalanceSnapshot': item.leaveBalanceSnapshot,
  'salaryBasis': 'scheduled_workdays',
  'monthBasisDays': item.basisDays,
  'activeDays': item.activeDays,
  'unpaidLeaveDays': item.unpaidDays,
  'presentDays': item.presentDays,
  'approvedLatePenaltyDays': item.latePenaltyDays,
  'approvedLatePenaltyDates': item.latePenaltyDates,
  'potentialLatePenaltyLopDays': item.latePenaltyUnpaidDays,
  'latePenaltyExcessPayrollPolicy': item.latePenaltyExcessPolicy,
  'latePenaltyPayrollReviewRequired':
      item.latePenaltyExcessPolicy == 'manual_review' &&
      item.latePenaltyUnpaidDays > 0,
  'netPay': item.netPay,
  'payrollAdjustment': item.adjustment,
  'payrollRemarks': item.remarks,
  'status': approved ? 'processed' : 'draft',
  if (approved) 'processedByUid': adminUid,
  if (approved) 'processedAt': FieldValue.serverTimestamp(),
  'updatedAt': FieldValue.serverTimestamp(),
};

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'fsm_backend.dart';
import 'voice_capture_stub.dart'
    if (dart.library.js_interop) 'voice_capture_web.dart'
    as voice;

class AdminVoiceAssistantDialog extends StatefulWidget {
  const AdminVoiceAssistantDialog({super.key});

  @override
  State<AdminVoiceAssistantDialog> createState() =>
      _AdminVoiceAssistantDialogState();
}

class _AdminVoiceAssistantDialogState extends State<AdminVoiceAssistantDialog> {
  final _input = TextEditingController();
  bool _listening = false;
  bool _working = false;
  String _voiceLanguage = 'en-IN';
  String? _error;
  String _answer =
      'Try “Show Amit’s attendance for November” or “Find machine serial 12345”.';
  List<Map<String, dynamic>> _rows = [];
  Map<String, dynamic>? _attendance;
  String? _attendanceDate;
  String _resultKind = '';

  @override
  void dispose() {
    voice.stopVoiceCapture();
    _input.dispose();
    super.dispose();
  }

  void _listen() {
    if (!voice.voiceCaptureSupported) {
      setState(
        () => _error = 'Voice input is unavailable in this browser. Open this portal in Chrome or type your request.',
      );
      return;
    }
    setState(() {
      _listening = true;
      _error = null;
    });
    voice.startVoiceCapture(
      (text) {
        if (!mounted) return;
        setState(() {
          _listening = false;
          _input.text = text;
        });
        unawaited(_run(text));
      },
      (message) {
        if (!mounted) return;
        setState(() {
          _listening = false;
          _error = message;
        });
      },
      language: _voiceLanguage,
    );
  }

  Future<void> _run([String? raw]) async {
    final command = (raw ?? _input.text).trim();
    if (command.isEmpty || _working) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _working = true;
      _error = null;
      _attendance = null;
      _attendanceDate = null;
      _rows = [];
      _resultKind = '';
      _answer = 'Working on that…';
    });
    try {
      final normalized = _normalize(command);
      if (_isMachineCreate(normalized)) {
        await _createMachine(command);
        return;
      }
      if (_isAttendanceQuery(normalized)) {
        await _showAttendance(command, normalized);
        return;
      }
      if (_isMachineQuery(normalized)) {
        await _showMachines(command, normalized);
        return;
      }
      setState(
        () => _answer = 'I can look up employee attendance or find machines right now. For example: “Show Heera’s attendance for December” or “Find machine serial 3289M320152”.',
      );
    } catch (error) {
      setState(() {
        _error = _safeError(error);
        _answer = 'I could not complete that request.';
      });
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _showAttendance(String command, String normalized) async {
    final employee = await _findEmployee(normalized) ?? await _chooseEmployee();
    if (employee == null) {
      return;
    }
    final target = _attendancePeriod(normalized);
    final data = await callFsmBackend('attendanceMonth', {
      'userId': employee.id,
      'period': target.period,
    });
    final days = _maps(data['days']);
    final selectedDay = target.day;
    final visibleDays = selectedDay == null
        ? days
        : days.where((row) => '${row['date']}' == selectedDay).toList();
    setState(() {
      _attendance = data;
      _attendanceDate = selectedDay;
      _rows = visibleDays;
      _resultKind = 'attendance';
      _answer = selectedDay == null
          ? '${data['employeeName'] ?? employee.data()['fullName'] ?? 'Employee'} · ${_monthName(target.period)}\n${data['presentDays'] ?? 0} present · ${data['absentDays'] ?? 0} absent · ${data['halfDays'] ?? 0} half-days · ${data['approvedPaidLeaveDays'] ?? 0} paid leave days.'
          : '${data['employeeName'] ?? employee.data()['fullName'] ?? 'Employee'} · $selectedDay · ${visibleDays.isEmpty ? 'No attendance record' : _attendanceLabel(visibleDays.first)}';
    });
    voice.speakVoiceResponse(_answer.split('\n').join('. '));
  }

  Future<QueryDocumentSnapshot<Map<String, dynamic>>?> _chooseEmployee() async {
    final people =
        (await FirebaseFirestore.instance
                .collection('users')
                .where('role', isEqualTo: 'employee')
                .get())
            .docs
            .where(
              (doc) =>
                  doc.data()['isDeleted'] != true &&
                  doc.data()['accountStatus'] != 'disabled',
            )
            .toList()
          ..sort(
            (a, b) => '${a.data()['fullName'] ?? ''}'.compareTo(
              '${b.data()['fullName'] ?? ''}',
            ),
          );
    if (!mounted) return null;
    return showDialog<QueryDocumentSnapshot<Map<String, dynamic>>>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Choose the employee'),
        content: SizedBox(
          width: 440,
          height: 420,
          child: ListView.builder(
            itemCount: people.length,
            itemBuilder: (context, index) {
              final person = people[index];
              final data = person.data();
              return ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(
                  '${data['fullName'] ?? data['username'] ?? 'Employee'}',
                ),
                subtitle: Text(
                  'ID ${data['employeeId'] ?? data['username'] ?? '—'}',
                ),
                onTap: () => Navigator.pop(context, person),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
  }

  Future<void> _showMachines(String command, String normalized) async {
    final query = _machineSearchTerm(command);
    final response = await callFsmBackend('machineDirectory', {
      'search': query,
      'pageSize': 100,
    });
    final rows = _maps(response['rows']);
    setState(() {
      _rows = rows;
      _resultKind = 'machines';
      _answer = rows.isEmpty
          ? 'No machines matched “${query.isEmpty ? command : query}”. Search by serial number, organization, make, or model.'
          : 'Found ${response['total'] ?? rows.length} machine${(response['total'] ?? rows.length) == 1 ? '' : 's'}${query.isEmpty ? '' : ' for “$query”'}.';
    });
    voice.speakVoiceResponse(_answer);
  }

  Future<void> _createMachine(String command) async {
    final seed = _machineFieldsFromPhrase(command);
    final fields = await showDialog<Map<String, String>>(
      context: context,
      builder: (context) => _MachineVoiceForm(initial: seed),
    );
    if (fields == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirm machine record'),
        content: Text(
          'Organization: ${fields['organizationName']}\nMake: ${fields['machineMake']}\nModel: ${fields['model']!.isEmpty ? 'Not provided' : fields['model']}\nSerial: ${fields['serialNumber']!.isEmpty ? 'Not provided' : fields['serialNumber']}\nLocation: ${fields['location']!.isEmpty ? 'Not provided' : fields['location']}\n\nA serial number already registered in the machine database cannot be added again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Edit'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Save machine'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final make = fields['machineMake']!.trim();
    final brand = _brandKey(make);
    final result = await callFsmBackend('machineUpsert', {
      'machine': {
        ...fields,
        'brand': brand,
        'machineMake': make,
        'manufacturer': make,
        'customerName': fields['organizationName'],
        'organizationName': fields['organizationName'],
        'source': 'voice_assistant',
      },
    });
    setState(() {
      _resultKind = 'created';
      _answer =
          'Machine record saved for ${fields['organizationName']}. Record ID: ${result['machineId']}.';
    });
    voice.speakVoiceResponse(
      'Machine record saved for ${fields['organizationName']}.',
    );
  }

  Future<QueryDocumentSnapshot<Map<String, dynamic>>?> _findEmployee(
    String command,
  ) async {
    final docs =
        (await FirebaseFirestore.instance
                .collection('users')
                .where('role', isEqualTo: 'employee')
                .get())
            .docs
            .where(
              (doc) =>
                  doc.data()['isDeleted'] != true &&
                  doc.data()['accountStatus'] != 'disabled',
            )
            .toList();
    docs.sort(
      (a, b) => '${b.data()['fullName'] ?? ''}'.length.compareTo(
        '${a.data()['fullName'] ?? ''}'.length,
      ),
    );
    for (final doc in docs) {
      final data = doc.data();
      final candidates = [
        data['fullName'],
        data['username'],
        data['employeeId'],
      ].whereType<String>().map(_normalize).where((value) => value.isNotEmpty);
      if (candidates.any(command.contains)) return doc;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.all(18),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760, maxHeight: 760),
      child: Column(
        children: [
          ListTile(
            leading: const CircleAvatar(child: Icon(Icons.graphic_eq_rounded)),
            title: const Text('FSM voice assistant'),
            subtitle: const Text('Ask about attendance or machines'),
            trailing: IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (_listening) const LinearProgressIndicator(),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _answer,
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                        if (_working) ...[
                          const SizedBox(height: 14),
                          const LinearProgressIndicator(),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            _error!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (_resultKind == 'attendance')
                  _AttendanceResult(
                    data: _attendance!,
                    rows: _rows,
                    selectedDate: _attendanceDate,
                  ),
                if (_resultKind == 'machines')
                  ..._rows.map((row) => _MachineResultCard(row: row)),
                if (_resultKind == 'created')
                  const ListTile(
                    leading: Icon(Icons.check_circle_outline),
                    title: Text('The record was created after confirmation.'),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              children: [
                Row(
                  children: [
                    DropdownButton<String>(
                      value: _voiceLanguage,
                      underline: const SizedBox.shrink(),
                      items: const [
                        DropdownMenuItem(
                          value: 'en-IN',
                          child: Text('English'),
                        ),
                        DropdownMenuItem(value: 'hi-IN', child: Text('हिन्दी')),
                      ],
                      onChanged: (value) =>
                          setState(() => _voiceLanguage = value ?? 'en-IN'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            ActionChip(
                              label: const Text('Attendance'),
                              onPressed: () =>
                                  _input.text = 'Show attendance for ',
                            ),
                            ActionChip(
                              label: const Text('Find machine'),
                              onPressed: () =>
                                  _input.text = 'Find machine serial ',
                            ),
                            ActionChip(
                              label: const Text('Add machine'),
                              onPressed: () =>
                                  _input.text = 'Add a new machine',
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _input,
                        minLines: 1,
                        maxLines: 3,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _run(),
                        decoration: const InputDecoration(
                          hintText: 'Speak or type a request…',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: _listening ? 'Stop listening' : 'Speak request',
                      onPressed: _working
                          ? null
                          : _listening
                          ? () {
                              voice.stopVoiceCapture();
                              setState(() => _listening = false);
                            }
                          : _listen,
                      icon: Icon(
                        _listening ? Icons.stop_rounded : Icons.mic_rounded,
                      ),
                    ),
                    const SizedBox(width: 6),
                    FilledButton.icon(
                      onPressed: _working ? null : _run,
                      icon: const Icon(Icons.arrow_upward_rounded),
                      label: const Text('Ask'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  voice.voiceCaptureSupported
                      ? 'The portal does not record or store audio. Speech recognition is provided by your browser.'
                      : 'Voice input is unavailable here; typing remains available.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _AttendanceResult extends StatelessWidget {
  const _AttendanceResult({
    required this.data,
    required this.rows,
    required this.selectedDate,
  });
  final Map<String, dynamic> data;
  final List<Map<String, dynamic>> rows;
  final String? selectedDate;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${data['employeeName'] ?? 'Employee'} · ${data['employeeId'] ?? ''}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            'Period: ${data['period']} · Present ${data['presentDays'] ?? 0} · Absent ${data['absentDays'] ?? 0} · Half day ${data['halfDays'] ?? 0} · Leave ${data['approvedPaidLeaveDays'] ?? 0}',
          ),
          const Divider(),
          if (selectedDate != null && rows.isEmpty)
            const Text('No attendance record was found for that date.'),
          ...rows
              .take(selectedDate == null ? 31 : 1)
              .map(
                (row) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    radius: 16,
                    child: Text('${row['code'] ?? '—'}'),
                  ),
                  title: Text(
                    '${row['date'] ?? ''} · ${_attendanceLabel(row)}',
                  ),
                  subtitle: Text(
                    'Check in ${_time(row['checkIn'])} · Check out ${_time(row['checkOut'])}${row['leave'] is Map ? ' · ${_map(row['leave'])['type'] ?? 'Leave'}' : ''}',
                  ),
                ),
              ),
        ],
      ),
    ),
  );
}

class _MachineResultCard extends StatelessWidget {
  const _MachineResultCard({required this.row});
  final Map<String, dynamic> row;
  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: const Icon(Icons.print_outlined),
      title: Text(
        '${row['machineMake'] ?? row['brand'] ?? row['manufacturer'] ?? 'Machine'} · ${row['model'] ?? 'Model not recorded'}',
      ),
      subtitle: Text(
        'Serial ${row['serialNumber'] ?? '—'} · ${row['organizationName'] ?? row['customerName'] ?? 'Organization not recorded'}\n${row['location'] ?? row['siteAddress'] ?? ''} · ${row['serviceMode'] ?? 'on call'}',
      ),
      isThreeLine: true,
    ),
  );
}

class _MachineVoiceForm extends StatefulWidget {
  const _MachineVoiceForm({required this.initial});
  final Map<String, String> initial;
  @override
  State<_MachineVoiceForm> createState() => _MachineVoiceFormState();
}

class _MachineVoiceFormState extends State<_MachineVoiceForm> {
  late final fields = <String, TextEditingController>{
    'organizationName': TextEditingController(
      text: widget.initial['organizationName'],
    ),
    'machineMake': TextEditingController(text: widget.initial['machineMake']),
    'model': TextEditingController(text: widget.initial['model']),
    'serialNumber': TextEditingController(text: widget.initial['serialNumber']),
    'location': TextEditingController(text: widget.initial['location']),
    'department': TextEditingController(text: widget.initial['department']),
  };
  final formKey = GlobalKey<FormState>();

  @override
  void dispose() {
    for (final controller in fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add machine details'),
    content: SizedBox(
      width: 540,
      child: Form(
        key: formKey,
        child: SingleChildScrollView(
          child: Column(
            children: [
              for (final item in [
                ('organizationName', 'Organization name', true),
                ('machineMake', 'Machine make', true),
                ('model', 'Machine model', false),
                ('serialNumber', 'Serial number', false),
                ('location', 'Location', false),
                ('department', 'Department', false),
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextFormField(
                    controller: fields[item.$1],
                    decoration: InputDecoration(
                      labelText: item.$2,
                      border: const OutlineInputBorder(),
                    ),
                    validator: item.$3
                        ? (value) => value == null || value.trim().isEmpty
                              ? 'Required'
                              : null
                        : null,
                  ),
                ),
              const Text(
                'Serial numbers are unique. If this serial is already registered, the portal will update the existing machine or reject a conflicting record.',
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (!(formKey.currentState?.validate() ?? false)) return;
          Navigator.pop(
            context,
            fields.map((key, value) => MapEntry(key, value.text.trim())),
          );
        },
        child: const Text('Review'),
      ),
    ],
  );
}

class _AttendancePeriod {
  const _AttendancePeriod(this.period, this.day);
  final String period;
  final String? day;
}

_AttendancePeriod _attendancePeriod(String query) {
  final iso = RegExp(r'\b(20\d{2})-(\d{1,2})-(\d{1,2})\b').firstMatch(query);
  final dmy = RegExp(r'\b(\d{1,2})[/. -](\d{1,2})[/. -](20\d{2})\b')
      .firstMatch(query);
  if (iso != null) {
    final day =
        '${iso.group(1)}-${iso.group(2)!.padLeft(2, '0')}-${iso.group(3)!.padLeft(2, '0')}';
    return _AttendancePeriod(day.substring(0, 7), day);
  }
  if (dmy != null) {
    final day =
        '${dmy.group(3)}-${dmy.group(2)!.padLeft(2, '0')}-${dmy.group(1)!.padLeft(2, '0')}';
    return _AttendancePeriod(day.substring(0, 7), day);
  }
  final now = DateTime.now();
  final base =
      query.contains('last month') ||
          query.contains('previous month') ||
          query.contains('पिछले महीने')
      ? DateTime(now.year, now.month - 1)
      : DateTime(now.year, now.month);
  const months = {
    'january': 1,
    'jan': 1,
    'जनवरी': 1,
    'february': 2,
    'feb': 2,
    'फरवरी': 2,
    'march': 3,
    'mar': 3,
    'मार्च': 3,
    'april': 4,
    'apr': 4,
    'अप्रैल': 4,
    'may': 5,
    'मई': 5,
    'june': 6,
    'jun': 6,
    'जून': 6,
    'july': 7,
    'jul': 7,
    'जुलाई': 7,
    'august': 8,
    'aug': 8,
    'अगस्त': 8,
    'september': 9,
    'sep': 9,
    'सितंबर': 9,
    'october': 10,
    'oct': 10,
    'अक्टूबर': 10,
    'november': 11,
    'nov': 11,
    'नवंबर': 11,
    'december': 12,
    'dec': 12,
    'दिसंबर': 12,
  };
  var year = base.year, month = base.month;
  for (final entry in months.entries) {
    if (query.contains(entry.key)) {
      month = entry.value;
      break;
    }
  }
  final yearMatch = RegExp(r'\b(20\d{2})\b').firstMatch(query);
  if (yearMatch != null) year = int.parse(yearMatch.group(1)!);
  return _AttendancePeriod('$year-${month.toString().padLeft(2, '0')}', null);
}

Map<String, String> _machineFieldsFromPhrase(String command) {
  final normalized = command;
  String find(String field, List<String> aliases) {
    for (final alias in aliases) {
      final match = RegExp(
        alias + r'\s*[:=]?\s*(.+?)(?=\s*(?:,|;|\b(?:organization|make|model|serial|location|department)\b\s*[:=]?)|$)',
        caseSensitive: false,
      ).firstMatch(normalized);
      if (match != null) {
        return match.group(1)!.trim().replaceAll(RegExp(r'[.?!]+$'), '');
      }
    }
    return '';
  }

  return {
    'organizationName': find('organizationName', [
      'organization(?: name)?',
      'customer',
    ]),
    'machineMake': find('machineMake', ['machine make', 'make', 'brand']),
    'model': find('model', ['machine model', 'model']),
    'serialNumber': find('serialNumber', ['serial(?: number)?', 's ?n']),
    'location': find('location', ['location', 'site']),
    'department': find('department', ['department']),
  };
}

String _machineSearchTerm(String command) => command
    .replaceAll(
      RegExp(
        r'\b(show|find|search|look up|locate|machine|machines|printer|copier|serial number|serial|please|for|the|a|of)\b',
        caseSensitive: false,
      ),
      ' ',
    )
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

bool _isAttendanceQuery(String query) => [
  'attendance',
  'punch',
  'check in',
  'check out',
  'उपस्थिति',
  'हाजिरी',
].any(query.contains);
bool _isMachineCreate(String query) =>
    RegExp(
      r'\b(add|create|register|new)\b.*\b(machine|printer|copier)\b|\b(machine|printer|copier)\b.*\b(add|create|register)\b',
    ).hasMatch(query) ||
    query.contains('मशीन जोड़');
bool _isMachineQuery(String query) =>
    ['machine', 'serial', 'printer', 'copier', 'मशीन'].any(query.contains);
String _normalize(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
List<Map<String, dynamic>> _maps(Object? value) => value is List
    ? value
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList()
    : [];
Map<String, dynamic> _map(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : {};
String _safeError(Object error) => error
    .toString()
    .replaceFirst(RegExp(r'^Exception: '), '')
    .replaceAll('FirebaseException: ', '');
String _time(Object? value) {
  if (value == null) return '—';
  if (value is Timestamp) return _clock(value.toDate());
  if (value is Map && value['_seconds'] is num) {
    return _clock(
      DateTime.fromMillisecondsSinceEpoch(
        (value['_seconds'] as num).toInt() * 1000,
        isUtc: true,
      ).toLocal(),
    );
  }
  final parsed = DateTime.tryParse('$value');
  return parsed == null ? '—' : _clock(parsed.toLocal());
}

String _clock(DateTime date) =>
    '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
String _attendanceLabel(Map<String, dynamic> row) =>
    '${row['code'] ?? '—'}${row['late'] == true ? ' · Late' : ''}${row['early'] == true ? ' · Early checkout' : ''}${row['needsReview'] == true ? ' · Review needed' : ''}';
String _monthName(String period) {
  final split = period.split('-');
  final date = DateTime(int.parse(split[0]), int.parse(split[1]));
  const names = [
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
  return '${names[date.month - 1]} ${date.year}';
}

String _brandKey(String value) {
  final make = value.toLowerCase();
  if (make.contains('ricoh')) return 'RICOH';
  if (make.contains('sharp')) return 'SHARP';
  if (make.contains('konica') || make.contains('minolta')) {
    return 'KONICA_MINOLTA';
  }
  return 'UNIDENTIFIED';
}

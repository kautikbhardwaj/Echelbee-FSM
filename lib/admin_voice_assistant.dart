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
    final filters = _machineFiltersFromPhrase(command);
    final responseRows = <Map<String, dynamic>>[];
    var offset = 0;
    do {
      final response = await callFsmBackend('machineDirectory', {
        'pageSize': 500,
        'offset': offset,
      });
      responseRows.addAll(_maps(response['rows']));
      final next = response['nextOffset'];
      if (next is! num) break;
      offset = next.toInt();
    } while (offset >= 0 && responseRows.length < 10000);

    final terms = _machineSearchTerms(command);
    final rows = responseRows.where((row) {
      for (final entry in filters.entries) {
        final value = _machineFieldValue(row, entry.key);
        if (!_containsNormalized(value, entry.value)) return false;
      }
      if (terms.isEmpty) return true;
      final searchable = _normalize(_machineSearchableText(row));
      return terms.every(searchable.contains);
    }).toList();
    rows.sort((a, b) {
      final org = '${a['organizationName'] ?? a['customerName'] ?? ''}'
          .compareTo('${b['organizationName'] ?? b['customerName'] ?? ''}');
      return org != 0
          ? org
          : '${a['serialNumber'] ?? ''}'.compareTo(
              '${b['serialNumber'] ?? ''}',
            );
    });
    final label = filters.isNotEmpty
        ? filters.entries
              .map((e) => '${_machineFieldLabel(e.key)}: ${e.value}')
              .join(' · ')
        : terms.join(' ');
    setState(() {
      _rows = rows.take(100).toList();
      _resultKind = 'machines';
      _answer = rows.isEmpty
          ? 'No machines matched${label.isEmpty ? '' : ' “$label”'}. Search by organization, serial number, make, model, location, department, contact, or any recorded machine detail.'
          : 'Found ${rows.length} machine${rows.length == 1 ? '' : 's'}${label.isEmpty ? '' : ' for “$label”'}. Open a result to see its complete record, counters, and service history.';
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
            subtitle: const Text('Ask about attendance or any machine detail'),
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

class _MachineResultCard extends StatefulWidget {
  const _MachineResultCard({required this.row});
  final Map<String, dynamic> row;

  @override
  State<_MachineResultCard> createState() => _MachineResultCardState();
}

class _MachineResultCardState extends State<_MachineResultCard> {
  bool _expanded = false;
  bool _loading = false;
  String? _error;
  Map<String, dynamic>? _details;

  Future<void> _loadDetails() async {
    final id = '${widget.row['id'] ?? ''}'.trim();
    if (id.isEmpty || _details != null || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final details = await callFsmBackend('machineDetails', {'machineId': id});
      if (mounted) setState(() => _details = details);
    } catch (error) {
      if (mounted) setState(() => _error = _safeError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final machine = _map(_details?['machine']).isEmpty
        ? row
        : _map(_details?['machine']);
    final contacts = machine['contactPersons'] is List
        ? (machine['contactPersons'] as List).whereType<Map>().toList()
        : const <Map>[];
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        leading: const Icon(Icons.print_outlined),
        title: Text(
          '${machine['machineMake'] ?? machine['brand'] ?? machine['manufacturer'] ?? 'Machine'} · ${machine['model'] ?? machine['machineName'] ?? 'Model not recorded'}',
        ),
        subtitle: Text(
          'Serial ${machine['serialNumber'] ?? '—'} · ${machine['organizationName'] ?? machine['customerName'] ?? 'Organization not recorded'}\n${machine['location'] ?? machine['siteAddress'] ?? ''} · ${machine['serviceMode'] ?? 'on call'}',
        ),
        initiallyExpanded: false,
        onExpansionChanged: (expanded) {
          setState(() => _expanded = expanded);
          if (expanded) _loadDetails();
        },
        children: [
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            ListTile(
              leading: const Icon(Icons.error_outline),
              title: Text(_error!),
            ),
          if (_expanded && !_loading)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _detailGrid(machine),
                  if (contacts.isNotEmpty) ...[
                    const Divider(),
                    Text(
                      'Contact people',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    for (final person in contacts)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          person['id'] == machine['primaryContactId']
                              ? Icons.star
                              : Icons.person_outline,
                        ),
                        title: Text(
                          '${person['name'] ?? 'Contact'}${person['id'] == machine['primaryContactId'] ? ' · Primary' : ''}',
                        ),
                        subtitle: Text(
                          '${person['phone'] ?? 'No phone'}${person['email'] == null ? '' : ' · ${person['email']}'}',
                        ),
                      ),
                  ],
                  _historySection(
                    'Latest counters',
                    _maps(_details?['counters']),
                    const [
                      'observedAt',
                      'createdAt',
                      'source',
                      'status',
                      'total',
                      'bwTotal',
                      'colorTotal',
                      'copierBw',
                      'copierColor',
                      'printerBw',
                      'printerColor',
                      'scanner',
                      'fax',
                    ],
                  ),
                  _historySection(
                    'Service history',
                    _maps(_details?['service']),
                    null,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _detailGrid(Map<String, dynamic> machine) {
    const preferredKeys = [
      'organizationName',
      'customerName',
      'branch',
      'machineMake',
      'brand',
      'manufacturer',
      'model',
      'machineName',
      'serialNumber',
      'assetId',
      'department',
      'location',
      'siteAddress',
      'city',
      'state',
      'postalCode',
      'serviceMode',
      'status',
      'verificationStatus',
      'installationDate',
      'warrantyStartDate',
      'warrantyEndDate',
      'warrantyUntil',
      'amcStartDate',
      'amcEndDate',
      'contractNumber',
      'contractType',
      'contractStatus',
      'lastServiceDate',
      'lastServiceMeterReading',
      'nextServiceDate',
      'nextCounterDueDate',
      'assignedEngineerUsername',
      'installationEngineerUsername',
      'primaryContactName',
      'primaryContactPhone',
      'contactEmail',
      'remarks',
    ];
    const internalKeys = {
      'id',
      'customerId',
      'createdByUid',
      'createdByUsername',
      'updatedByUid',
      'updatedByUsername',
      'historyReaderUids',
      'mergedInto',
      'revision',
      'contactPersons',
      'createdAt',
      'updatedAt',
    };
    final keys = <String>{
      ...preferredKeys,
      ...machine.keys.where((key) => !internalKeys.contains(key)),
    }.toList();
    final rows = keys
        .where(
          (key) => machine[key] != null && '${machine[key]}'.trim().isNotEmpty,
        )
        .map(
          (key) => MapEntry(
            _machineFieldLabel(key),
            _displayMachineValue(machine[key]),
          ),
        )
        .toList();
    return Wrap(
      spacing: 20,
      runSpacing: 10,
      children: rows
          .map(
            (entry) => SizedBox(
              width: 300,
              child: Text('${entry.key}: ${entry.value}', softWrap: true),
            ),
          )
          .toList(),
    );
  }

  Widget _historySection(
    String title,
    List<Map<String, dynamic>> items,
    List<String>? preferred,
  ) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(),
        Text(title, style: Theme.of(context).textTheme.titleSmall),
        for (final item in items.take(20))
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(_formatDetailMap(item, preferred)),
          ),
      ],
    );
  }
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

const _machineAliases = <String, List<String>>{
  'organization': [
    'organization(?: name)?',
    'org(?:anization)?',
    'company',
    'customer',
    'account',
  ],
  'serialNumber': ['serial(?: number| no)?', 's ?n', 'asset serial'],
  'machineMake': ['machine make', 'make', 'brand', 'manufacturer'],
  'model': ['machine model', 'model'],
  'location': ['machine location', 'location', 'site', 'address', 'branch'],
  'department': ['department', 'dept'],
  'contact': [
    'contact person',
    'contact name',
    'contact number',
    'phone',
    'mobile',
  ],
  'serviceMode': ['service mode', 'amc', 'on call', 'on-call'],
  'status': ['verification status', 'machine status', 'status'],
  'assetId': ['asset id', 'asset tag'],
};

Map<String, String> _machineFiltersFromPhrase(String command) {
  final filters = <String, String>{};
  final allAliases = _machineAliases.values.expand((items) => items).toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  final boundary = allAliases.map((alias) => '(?:$alias)').join('|');
  for (final entry in _machineAliases.entries) {
    final aliases = entry.value.map((alias) => '(?:$alias)').join('|');
    final match = RegExp(
      '(?:$aliases)\\s*(?:(?:is|number|no\\.?|equals|called|named|में|है|नंबर)\\s*)?[:=]?\\s*(.+?)(?=\\s*(?:,|;|\\band\\b|\\b(?:$boundary)\\b)|(?![\\s\\S]))',
      caseSensitive: false,
      unicode: true,
    ).firstMatch(command);
    final value =
        match?.group(1)?.trim().replaceAll(RegExp(r'[.?!,;]+$'), '') ?? '';
    if (value.isNotEmpty) filters[entry.key] = value;
  }
  return filters;
}

List<String> _machineSearchTerms(String command) {
  if (_machineFiltersFromPhrase(command).isNotEmpty) return const [];
  const ignored = {
    'show',
    'find',
    'search',
    'look',
    'up',
    'locate',
    'get',
    'give',
    'tell',
    'list',
    'fetch',
    'details',
    'detail',
    'information',
    'info',
    'data',
    'machine',
    'machines',
    'printer',
    'copier',
    'serial',
    'number',
    'please',
    'for',
    'the',
    'a',
    'an',
    'of',
    'is',
    'are',
    'with',
    'and',
    'in',
    'at',
    'from',
    'about',
    'me',
    'my',
    'all',
    'on',
    'रिकॉर्ड',
    'मशीन',
    'दिखाओ',
    'बताओ',
    'खोजो',
    'की',
    'का',
    'के',
    'में',
    'मुझे',
    'जानकारी',
    'निकालो',
  };
  return _normalize(command)
      .split(' ')
      .where((word) => word.length > 1 && !ignored.contains(word))
      .toSet()
      .toList();
}

String _machineFieldValue(Map<String, dynamic> row, String field) {
  final keys = switch (field) {
    'organization' => ['organizationName', 'customerName', 'customerId'],
    'serialNumber' => ['serialNumber'],
    'machineMake' => ['machineMake', 'brand', 'manufacturer'],
    'model' => ['model', 'machineName', 'machineType'],
    'location' => [
      'location',
      'siteAddress',
      'branch',
      'city',
      'state',
      'postalCode',
    ],
    'department' => ['department'],
    'contact' => [
      'contactName',
      'contactPhone',
      'contactEmail',
      'primaryContactName',
      'primaryContactPhone',
      'contactPersons',
    ],
    'serviceMode' => ['serviceMode', 'contractType', 'contractStatus'],
    'status' => ['status', 'verificationStatus', 'needsReview'],
    'assetId' => ['assetId'],
    _ => [field],
  };
  return _normalize(
    keys.map((key) => _displayMachineValue(row[key])).join(' '),
  );
}

String _machineSearchableText(Map<String, dynamic> row) => _normalize(
  row.entries
      .where(
        (entry) => !{
          'id',
          'customerId',
          'createdByUid',
          'createdByUsername',
          'updatedByUsername',
          'createdAt',
          'updatedAt',
          'historyReaderUids',
          'revision',
          'mergedInto',
        }.contains(entry.key),
      )
      .map((entry) => _displayMachineValue(entry.value))
      .join(' '),
);

bool _containsNormalized(String source, String query) {
  final normalizedSource = _normalize(source);
  final normalizedQuery = _normalize(query);
  if (normalizedQuery.isEmpty) return true;
  if (normalizedQuery.replaceAll(' ', '').length >= 5 &&
      normalizedQuery
          .replaceAll(' ', '')
          .runes
          .every((rune) => rune >= 48 && rune <= 57)) {
    return normalizedSource
        .replaceAll(' ', '')
        .contains(normalizedQuery.replaceAll(' ', ''));
  }
  return normalizedSource.contains(normalizedQuery);
}

String _displayMachineValue(Object? value) {
  if (value == null) return '';
  if (value is Map) {
    return value.entries
        .map((entry) => '${entry.key}: ${_displayMachineValue(entry.value)}')
        .where((part) => !part.endsWith(': '))
        .join(' · ');
  }
  if (value is Iterable) {
    return value
        .map(_displayMachineValue)
        .where((part) => part.isNotEmpty)
        .join(' · ');
  }
  if (value is Timestamp) return value.toDate().toLocal().toString();
  return '$value';
}

String _formatDetailMap(Map<String, dynamic> item, List<String>? preferred) {
  final keys = preferred ?? item.keys.where((key) => key != 'id').toList();
  return keys
      .where((key) => item[key] != null && '${item[key]}'.trim().isNotEmpty)
      .map(
        (key) =>
            '${_machineFieldLabel(key)}: ${_displayMachineValue(item[key])}',
      )
      .join(' · ');
}

String _machineFieldLabel(String key) {
  final labels = {
    'organizationName': 'Organization',
    'customerName': 'Customer',
    'machineMake': 'Make',
    'brand': 'Make',
    'manufacturer': 'Manufacturer',
    'model': 'Model',
    'machineName': 'Machine',
    'serialNumber': 'Serial number',
    'siteAddress': 'Address',
    'serviceMode': 'Service cover',
    'verificationStatus': 'Record status',
    'installationDate': 'Installed',
    'warrantyStartDate': 'Warranty starts',
    'warrantyEndDate': 'Warranty ends',
    'warrantyUntil': 'Warranty until',
    'amcStartDate': 'AMC starts',
    'amcEndDate': 'AMC ends',
    'contractNumber': 'Contract number',
    'contractType': 'Contract type',
    'contractStatus': 'Contract status',
    'lastServiceDate': 'Last service',
    'lastServiceMeterReading': 'Last meter reading',
    'nextServiceDate': 'Next service',
    'nextCounterDueDate': 'Counter due',
    'assignedEngineerUsername': 'Assigned engineer',
    'installationEngineerUsername': 'Installation engineer',
    'primaryContactName': 'Primary contact',
    'primaryContactPhone': 'Primary phone',
    'contactEmail': 'Contact email',
    'contactPersons': 'Contacts',
    'observedAt': 'Read at',
    'createdAt': 'Recorded at',
    'bwTotal': 'B&W total',
    'colorTotal': 'Colour total',
    'copierBw': 'Copier B&W',
    'copierColor': 'Copier colour',
    'printerBw': 'Printer B&W',
    'printerColor': 'Printer colour',
    'total': 'Total counter',
  };
  return labels[key] ??
      key
          .replaceAllMapped(
            RegExp(r'([a-z])([A-Z])'),
            (match) => '${match[1]} ${match[2]}',
          )
          .replaceFirst(key[0], key[0].toUpperCase());
}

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
bool _isMachineQuery(String query) => [
  'machine',
  'serial',
  'printer',
  'copier',
  'मशीन',
  'organization',
  'customer',
  'department',
  'amc',
  'manufacturer',
  'make',
  'model',
  'asset id',
].any(query.contains);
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

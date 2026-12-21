import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'fsm_backend.dart';
import 'field_report_templates.dart';
import 'primary_data_store.dart';
import 'voice_machine_search.dart';
import 'voice_learning_store.dart' as learning;
import 'voice_capture_stub.dart'
    if (dart.library.js_interop) 'voice_capture_web.dart'
    as voice;

class AdminVoiceAssistantDialog extends StatefulWidget {
  const AdminVoiceAssistantDialog({
    super.key,
    this.initialPrompt,
    this.autoListen = false,
    required this.wakeWordEnabled,
    required this.onWakeWordChanged,
  });
  final String? initialPrompt;
  final bool autoListen;
  final bool wakeWordEnabled;
  final ValueChanged<bool> onWakeWordChanged;

  @override
  State<AdminVoiceAssistantDialog> createState() =>
      _AdminVoiceAssistantDialogState();
}

class _AdminVoiceAssistantDialogState extends State<AdminVoiceAssistantDialog> {
  final _input = TextEditingController();
  bool _listening = false;
  bool _working = false;
  String _voiceLanguage = 'en-IN';
  double _speechRate = 1.15;
  String _speechVoice = '';
  List<String> _speechVoices = const [];
  String? _error;
  late String _answer = widget.initialPrompt ?? _helpAnswer;
  List<Map<String, dynamic>> _rows = [];
  Map<String, dynamic>? _attendance;
  String? _attendanceDate;
  String _resultKind = '';
  String _recordsTitle = '';
  Map<String, dynamic>? _taskDraft;
  String? _lastVoiceCommand;
  Map<String, String> _learnedVoiceAliases = {};
  int _learnedVoiceCount = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadVoiceLearning());
    _refreshSpeechVoices();
    if (widget.initialPrompt != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _speak(
            widget.initialPrompt!,
            onComplete: () {
              if (mounted) _listen();
            },
          );
        }
      });
    } else if (widget.autoListen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _listen();
      });
    }
  }

  Future<void> _loadVoiceLearning() async {
    final aliases = await learning.loadVoiceAliases();
    final count = await learning.voiceLearningCount();
    if (!mounted) return;
    setState(() {
      _learnedVoiceAliases = aliases;
      _learnedVoiceCount = count;
    });
  }

  String _applyLearnedVoiceAliases(String command) {
    var result = command;
    final aliases = _learnedVoiceAliases.entries.toList()
      ..sort((a, b) => b.key.length.compareTo(a.key.length));
    for (final alias in aliases) {
      result = result.replaceAll(
        RegExp('\\b${RegExp.escape(alias.key)}\\b', caseSensitive: false),
        alias.value,
      );
    }
    return result;
  }

  Future<void> _learnVocabularyFromText(String spoken, String canonical) async {
    final knownWords = normalizeMachineVoiceText(canonical)
        .split(' ')
        .where((word) => word.length >= 4)
        .toSet();
    for (final spokenWord in _machineSearchTerms(spoken)
        .expand((term) => term.split(' '))) {
      if (spokenWord.length < 4 || knownWords.contains(spokenWord)) continue;
      final matches = knownWords
          .where((word) => machineVoiceTextMatches(word, spokenWord))
          .toList(growable: false);
      if (matches.length == 1) {
        await learning.saveVoiceAlias(spokenWord, matches.single);
        _learnedVoiceAliases[spokenWord] = matches.single;
      }
    }
    _learnedVoiceCount = await learning.voiceLearningCount();
  }

  void _speak(String text, {VoidCallback? onComplete}) =>
      voice.speakVoiceResponse(
        text,
        onComplete: onComplete,
        onInterrupt: (command) {
          if (!mounted || _working || _listening || command.trim().isEmpty)
            return;
          setState(() {
            _input.text = command;
            _listening = false;
          });
          unawaited(_run(command));
        },
      );

  Future<void> _refreshSpeechVoices() async {
    var voices = voice.availableSpeechVoices();
    for (var attempt = 0; voices.isEmpty && attempt < 8; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      voices = voice.availableSpeechVoices();
    }
    if (!mounted) return;
    setState(() {
      _speechVoices = voices;
      if (_speechVoice.isEmpty && voices.isNotEmpty) {
        _speechVoice = voices.firstWhere(
          (item) =>
              item.toLowerCase().contains('en-in') &&
              RegExp(r'google|natural|neural|premium|female').hasMatch(
                item.toLowerCase(),
              ),
          orElse: () => voices.firstWhere(
            (item) => item.toLowerCase().contains('en-in'),
            orElse: () => voices.firstWhere(
              (item) => RegExp(r'google|natural|neural|premium').hasMatch(
                item.toLowerCase(),
              ),
              orElse: () => voices.first,
            ),
          ),
        );
      }
    });
    voice.setSpeechSettings(_speechVoice, _speechRate);
  }

  @override
  void dispose() {
    voice.stopVoiceCapture();
    voice.stopSpeaking();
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
    voice.stopSpeaking();
    voice.pauseWakeWord();
    voice.stopVoiceCapture();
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
    final spokenCommand = (raw ?? _input.text).trim();
    final command = _applyLearnedVoiceAliases(spokenCommand);
    if (command.isEmpty || _working) return;
    unawaited(learning.rememberVoiceUtterance(spokenCommand));
    unawaited(_loadVoiceLearning());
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
      var effectiveCommand = _followUpCommand(command);
      var normalized = _normalize(effectiveCommand);
      if (_taskDraft != null) {
        await _consumeTaskAnswer(command);
        return;
      }
      _lastVoiceCommand = effectiveCommand;
      if (_isWorkCreate(normalized)) {
        _beginWorkTask(
          normalized.contains('installation') ? 'installation' : 'service',
        );
        return;
      }
      if (_isWorkAssign(normalized)) {
        await _assignWorkOrder();
        return;
      }
      if (_isWorkUpdate(normalized)) {
        await _updateWorkOrder(normalized);
        return;
      }
      if (_isDashboardQuery(normalized)) {
        await _showDashboardOverview();
        return;
      }
      if (_isMachineCreate(normalized)) {
        _beginMachineTask(command);
        return;
      }
      if (_isAttendanceQuery(normalized)) {
        await _showAttendance(command, normalized);
        return;
      }
      if (_isPortalDataQuery(normalized)) {
        await _showPortalData(command, normalized);
        return;
      }
      if (_isMachineQuery(normalized)) {
        await _showMachines(command, normalized);
        return;
      }
      setState(() => _answer = _helpAnswer);
    } catch (error) {
      _taskDraft = null;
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
    await _learnVocabularyFromText(
      command,
      _machineSearchableText(employee.profile),
    );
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
    final present = _number(data['presentDays']);
    final halfDays = _number(data['halfDays']);
    final paidLeave = _number(data['approvedPaidLeaveDays']);
    final payableDays = present + halfDays * 0.5 + paidLeave;
    final lateDays = days.where((row) => row['late'] == true).length;
    setState(() {
      _attendance = data;
      _attendanceDate = selectedDay;
      _rows = visibleDays;
      _resultKind = 'attendance';
      _answer = selectedDay == null
          ? '${data['employeeName'] ?? employee.profile['fullName'] ?? 'Employee'} · ${_monthName(target.period)}\n$present present · ${data['absentDays'] ?? 0} absent · $halfDays half-days · $paidLeave paid leave days · $lateDays late arrivals · ${_formatNumber(payableDays)} payable days.'
          : '${data['employeeName'] ?? employee.profile['fullName'] ?? 'Employee'} · $selectedDay · ${visibleDays.isEmpty ? 'No attendance record' : _attendanceLabel(visibleDays.first)}';
    });
    _speak(_answer.split('\n').join('. '));
  }

  Future<void> _showDashboardOverview() async {
    final store = const PrimaryDataStore();
    final results = await Future.wait([
      store.query(collectionPath: 'users', limit: 1000),
      store.query(collectionPath: 'serviceCalls', limit: 1000),
      store.query(collectionPath: 'leaveRequests', limit: 1000),
      store.query(collectionPath: 'salesLeads', limit: 1000),
      store.query(collectionPath: 'salesTenders', limit: 1000),
      store.query(collectionPath: 'salesQuotations', limit: 1000),
      store.query(collectionPath: 'machines', limit: 1000),
    ]);
    final employees = results[0]
        .map(_flattenPrimaryRow)
        .where(
          (row) =>
              row['role'] == 'employee' &&
              row['isDeleted'] != true &&
              row['accountStatus'] != 'disabled',
        )
        .length;
    final work = results[1]
        .map(_flattenPrimaryRow)
        .where((row) => row['isDeleted'] != true)
        .toList();
    final open = work
        .where(
          (row) => !{
            'completed',
            'closed',
            'cancelled',
          }.contains('${row['status']}'.toLowerCase()),
        )
        .length;
    final pendingLeaves = results[2]
        .map(_flattenPrimaryRow)
        .where(
          (row) => {
            'pending',
            'submitted',
            'awaiting_review',
          }.contains('${row['status']}'.toLowerCase()),
        )
        .length;
    final activeLeads = results[3].length;
    final activeTenders = results[4].length;
    final drafts = results[5]
        .map(_flattenPrimaryRow)
        .where((row) => '${row['status']}'.toLowerCase().contains('draft'))
        .length;
    final machines = results[6]
        .map(_flattenPrimaryRow)
        .where((row) => row['isDeleted'] != true)
        .length;
    final answer =
        'Portal overview · ${DateTime.now().toLocal().toString().substring(0, 10)}\n$employees active employees · $open open work orders · $pendingLeaves leave requests awaiting review · $activeLeads sales leads · $activeTenders tenders · $drafts draft quotations · $machines active machines.';
    setState(() => _answer = answer);
    _speak(answer.replaceAll('\n', '. '));
  }

  Future<_VoiceEmployee?> _chooseEmployee() async {
    final people = await _voiceEmployees();
    people.sort(
      (a, b) => '${a.profile['fullName'] ?? ''}'.compareTo(
        '${b.profile['fullName'] ?? ''}',
      ),
    );
    if (!mounted) return null;
    return showDialog<_VoiceEmployee>(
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
              final data = person.profile;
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
      final searchable = _machineSearchableText(row);
      return terms.every((term) => machineVoiceTextMatches(searchable, term));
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
    if (rows.length == 1) {
      await _learnVocabularyFromText(command, _machineSearchableText(rows.single));
    }
    final label = filters.isNotEmpty
        ? filters.entries
              .map((e) => '${_machineFieldLabel(e.key)}: ${e.value}')
              .join(' · ')
        : terms.join(' ');
    final wantsCount = RegExp(
      r'\b(how many|count|total number|total machines)\b',
    ).hasMatch(_normalize(command));
    final makeCounts = <String, int>{};
    for (final row in rows) {
      final make =
          '${row['machineMake'] ?? row['brand'] ?? row['manufacturer'] ?? 'Unspecified'}';
      makeCounts[make] = (makeCounts[make] ?? 0) + 1;
    }
    setState(() {
      _rows = rows.take(100).toList();
      _resultKind = 'machines';
      _answer = rows.isEmpty
          ? 'No machines matched${label.isEmpty ? '' : ' “$label”'}. Search by organization, serial number, make, model, location, department, contact, or any recorded machine detail.'
          : wantsCount
          ? 'There ${rows.length == 1 ? 'is' : 'are'} ${rows.length} matching machine${rows.length == 1 ? '' : 's'}${label.isEmpty ? '' : ' for $label'}${makeCounts.length > 1 ? '. By make: ${makeCounts.entries.map((entry) => '${entry.key} ${entry.value}').join(', ')}' : ''}.'
          : 'Found ${rows.length} machine${rows.length == 1 ? '' : 's'}${label.isEmpty ? '' : ' for “$label”'}. ${rows.take(3).map(_machineVoiceSummary).join(' ')}';
    });
    _speak(_answer);
  }

  Future<void> _showPortalData(String command, String normalized) async {
    final section = _portalDataSection(normalized);
    if (section == null) return;
    final rawRows = await const PrimaryDataStore()
        .query(collectionPath: section.collection, limit: 1000)
        .timeout(const Duration(seconds: 25));
    var rows = rawRows.map(_flattenPrimaryRow).toList();
    if (section.installationOnly) {
      rows = rows.where(_isInstallationRecord).toList();
    }

    final employee = await _findEmployee(normalized);
    if (employee != null) {
      final profile = employee.profile;
      final needles = <String>{
        employee.id,
        '${profile['username'] ?? ''}',
        '${profile['employeeId'] ?? ''}',
        '${profile['fullName'] ?? ''}',
      }.map(_normalize).where((value) => value.isNotEmpty).toList();
      rows = rows.where((row) {
        final ownerValues = [
          'userId',
          'employeeId',
          'employeeUid',
          'engineerUid',
          'assignedEngineerUid',
          'username',
          'employeeName',
          'engineerName',
          'assignedTo',
          'requestedBy',
          'ownerUid',
        ].map((key) => _normalize(_displayMachineValue(row[key])));
        final ownerText = ownerValues.join(' ');
        return needles.any(ownerText.contains);
      }).toList();
    }

    final dateRange = _voiceDateRange(normalized);
    if (dateRange != null) {
      rows = rows.where((row) {
        final date = _recordDate(row);
        return date != null &&
            !date.isBefore(dateRange.start) &&
            date.isBefore(dateRange.endExclusive);
      }).toList();
    }

    final terms = _genericSearchTerms(normalized, section.words);
    if (terms.isNotEmpty) {
      rows = rows.where((row) {
        final searchable = _normalize(_machineSearchableText(row));
        return terms.every(searchable.contains);
      }).toList();
    }
    rows.sort((a, b) {
      final dateA = _recordDate(a) ?? DateTime(1970);
      final dateB = _recordDate(b) ?? DateTime(1970);
      return dateB.compareTo(dateA);
    });
    if (rows.length == 1) {
      await _learnVocabularyFromText(
        command,
        _machineSearchableText(rows.single),
      );
    }

    final complete = rows
        .where((row) => _statusBucket(row) == 'completed')
        .length;
    final pending = rows.where((row) => _statusBucket(row) == 'pending').length;
    final onHold = rows.where((row) => _statusBucket(row) == 'on hold').length;
    final rejected = rows
        .where((row) => _statusBucket(row) == 'rejected')
        .length;
    final amount = section.isPayroll
        ? rows.fold<double>(0, (sum, row) => sum + _recordAmount(row))
        : null;
    final filterLabel = [
      if (employee != null)
        '${employee.profile['fullName'] ?? employee.profile['username'] ?? 'employee'}',
      if (dateRange != null) dateRange.label,
      if (terms.isNotEmpty) terms.join(' '),
    ].join(' · ');
    final summary = StringBuffer(
      '${section.title}: ${rows.length} record${rows.length == 1 ? '' : 's'}',
    );
    if (filterLabel.isNotEmpty) summary.write(' · $filterLabel');
    if (complete + pending + onHold + rejected > 0) {
      summary.write(
        '\n$complete completed · $pending pending · $onHold on hold · $rejected rejected',
      );
    }
    if (amount != null)
      summary.write('\nTotal recorded amount: ₹${_formatNumber(amount)}');

    setState(() {
      _recordsTitle = section.title;
      _rows = rows.take(40).toList();
      _resultKind = 'portalRecords';
      _answer = summary.toString();
    });
    _speak(summary.toString().replaceAll('\n', '. '));
  }

  void _beginMachineTask(String command) {
    final values = _machineFieldsFromPhrase(command);
    _taskDraft = {
      'kind': 'machine',
      'step': 0,
      'values': values,
      'steps': const [
        ('organizationName', 'Which organization is this machine for?', true),
        (
          'machineMake',
          'What is the machine make: Ricoh, Sharp, Konica Minolta, or another make?',
          true,
        ),
        (
          'model',
          'What is the machine model? Say skip if you do not have it.',
          false,
        ),
        (
          'serialNumber',
          'What is the serial number? This identifies the machine record. Say skip if unavailable.',
          false,
        ),
        (
          'location',
          'What is the machine location? Say skip if you do not have it.',
          false,
        ),
        (
          'department',
          'Which department uses it? Say skip if not applicable.',
          false,
        ),
        (
          'primaryContactName',
          'Who is the primary contact? Say skip if unknown.',
          false,
        ),
        (
          'primaryContactPhone',
          'What is the primary contact number? Say skip if unknown.',
          false,
        ),
        (
          'serviceMode',
          'Is it covered by AMC or on-call service? Say AMC, on-call, or skip.',
          false,
        ),
      ],
    };
    _askTaskStep();
  }

  void _beginWorkTask(String workType) {
    _taskDraft = {
      'kind': 'work',
      'workType': workType,
      'step': 0,
      'values': <String, String>{},
      'steps': const [
        ('title', 'Give this work order a short title.', true),
        ('customerName', 'What organization is this for?', true),
        (
          'contactPerson',
          'Who is the contact person? Say skip if unknown.',
          false,
        ),
        (
          'customerPhone',
          'What is their contact number? Say skip if unknown.',
          false,
        ),
        (
          'customerEmail',
          'What is their email address? Say skip if unknown.',
          false,
        ),
        (
          'address',
          'What is the organization address? Say skip if unavailable.',
          false,
        ),
        (
          'location',
          'What is the service or installation location? Say skip if unavailable.',
          false,
        ),
        (
          'machineMake',
          'What is the machine make? Say skip if unknown.',
          false,
        ),
        (
          'machineModel',
          'What is the machine model? Say skip if unknown.',
          false,
        ),
        (
          'machineSerialNumber',
          'What is the machine serial number? Say skip if unknown.',
          false,
        ),
        ('description', 'Describe the issue or installation scope.', true),
        (
          'engineerName',
          'Which engineer should I assign? Say skip to leave it unassigned.',
          false,
        ),
        (
          'isDone',
          'Is the work already done? Say yes to prepare the report, otherwise say no.',
          false,
        ),
      ],
    };
    _askTaskStep();
  }

  void _askTaskStep() {
    final draft = _taskDraft;
    if (draft == null || !mounted) return;
    final steps = draft['steps'] as List<(String, String, bool)>;
    var index = draft['step'] as int;
    final values = draft['values'] as Map<String, String>;
    while (index < steps.length &&
        values[steps[index].$1]?.isNotEmpty == true) {
      index++;
    }
    draft['step'] = index;
    if (index >= steps.length) {
      unawaited(_reviewVoiceTask());
      return;
    }
    final question = steps[index].$2;
    setState(() {
      _answer = question;
      _resultKind = 'task';
    });
    _speak(
      question,
      onComplete: () {
        if (mounted && _taskDraft != null) _listen();
      },
    );
  }

  Future<void> _consumeTaskAnswer(String answer) async {
    final draft = _taskDraft;
    if (draft == null) return;
    final normalizedAnswer = _normalize(answer);
    if ([
      'cancel',
      'cancel this',
      'stop this',
      'रद्द करो',
    ].contains(normalizedAnswer)) {
      _taskDraft = null;
      _setVoiceResult(
        'The current voice task was cancelled. No changes were saved.',
      );
      return;
    }
    if ([
      'go back',
      'back',
      'previous',
      'repeat',
      'say that again',
    ].contains(normalizedAnswer)) {
      final index = draft['step'] as int;
      draft['step'] = index > 0 ? index - 1 : 0;
      _askTaskStep();
      return;
    }
    if ([
      'show details',
      'what have i entered',
      'read it back',
      'summary',
    ].contains(normalizedAnswer)) {
      final values = draft['values'] as Map<String, String>;
      final summary = values.entries
          .where((entry) => entry.value.trim().isNotEmpty)
          .map((entry) => '${_machineFieldLabel(entry.key)}: ${entry.value}')
          .join('. ');
      final prompt = summary.isEmpty
          ? 'No details have been entered yet.'
          : '$summary. I will continue with the next field.';
      _speak(prompt, onComplete: _askTaskStep);
      return;
    }
    final steps = draft['steps'] as List<(String, String, bool)>;
    final index = draft['step'] as int;
    if (index >= steps.length) return;
    final (key, _, required) = steps[index];
    final value = answer.trim();
    final skip =
        _normalize(value) == 'skip' ||
        _normalize(value) == 'none' ||
        _normalize(value) == 'not applicable';
    if (required && (value.isEmpty || skip)) {
      final message =
          'I need this detail to continue. Please say it, or type it below.';
      setState(() => _answer = message);
      _speak(message, onComplete: _listen);
      return;
    }
    final values = draft['values'] as Map<String, String>;
    values[key] = skip ? '' : value;
    draft['step'] = index + 1;
    _askTaskStep();
  }

  Future<void> _reviewVoiceTask() async {
    final draft = _taskDraft;
    if (draft == null || !mounted) return;
    final values = draft['values'] as Map<String, String>;
    final kind = draft['kind'] as String;
    if (kind == 'completion') {
      final workType = draft['workType'] as String;
      final job = draft['job'] as Map<String, dynamic>;
      final reportValues = values.entries
          .where((entry) => entry.value.trim().isNotEmpty)
          .map(
            (entry) =>
                '${_machineFieldLabel(entry.key)}: ${entry.value.trim()}',
          )
          .join('\n');
      final confirmed = await _confirmVoiceSave(
        'Review completed field report',
        '${job['title'] ?? job['customerName'] ?? 'Work order'}\n\n$reportValues\n\nA PDF report will be generated. Physical customer signature will remain pending.',
      );
      if (confirmed) {
        await _saveVoiceCompletion(
          values,
          draft['template'] as FieldReportTemplate,
          '${draft['workId']}',
          workType,
        );
      } else {
        _taskDraft = null;
        _setVoiceResult(
          'Completion report cancelled. The work order is unchanged.',
        );
      }
      return;
    }
    if (kind == 'machine') {
      final content = [
        'Organization: ${values['organizationName']}',
        'Make: ${values['machineMake']}',
        'Model: ${_blankLabel(values['model'])}',
        'Serial number: ${_blankLabel(values['serialNumber'])}',
        'Location: ${_blankLabel(values['location'])}',
        'Department: ${_blankLabel(values['department'])}',
        'Primary contact: ${_blankLabel(values['primaryContactName'])} · ${_blankLabel(values['primaryContactPhone'])}',
        'Service cover: ${_blankLabel(values['serviceMode'])}',
      ].join('\n');
      final confirmed = await _confirmVoiceSave(
        'Review machine details',
        content,
      );
      if (confirmed)
        await _saveVoiceMachine(values);
      else {
        _taskDraft = null;
        _setVoiceResult('Machine entry cancelled.');
      }
      return;
    }
    final content = [
      'Type: ${draft['workType'] == 'installation' ? 'Installation' : 'Service call'}',
      'Title: ${values['title']}',
      'Organization: ${values['customerName']}',
      'Contact: ${_blankLabel(values['contactPerson'])} · ${_blankLabel(values['customerPhone'])}',
      'Email: ${_blankLabel(values['customerEmail'])}',
      'Address: ${_blankLabel(values['address'])}',
      'Location: ${_blankLabel(values['location'])}',
      'Machine: ${_blankLabel(values['machineMake'])} ${_blankLabel(values['machineModel'])} · ${_blankLabel(values['machineSerialNumber'])}',
      'Scope / issue: ${values['description']}',
      'Engineer: ${_blankLabel(values['engineerName'])}',
      'Work done now: ${_yes(values['isDone']) ? 'Yes' : 'No'}',
    ].join('\n');
    final confirmed = await _confirmVoiceSave('Review field work', content);
    if (confirmed)
      await _saveVoiceWork(values, draft['workType'] as String);
    else {
      _taskDraft = null;
      _setVoiceResult('Field work entry cancelled.');
    }
  }

  Future<bool> _confirmVoiceSave(String title, String details) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(child: Text(details)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.save_outlined),
            label: const Text('Save'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _saveVoiceMachine(Map<String, String> values) async {
    final make = values['machineMake']!.trim();
    final contacts = <Map<String, dynamic>>[];
    if ((values['primaryContactName'] ?? '').isNotEmpty ||
        (values['primaryContactPhone'] ?? '').isNotEmpty) {
      contacts.add({
        'id': 'voice_primary',
        'name': values['primaryContactName'] ?? '',
        'phone': values['primaryContactPhone'] ?? '',
      });
    }
    final machine = <String, dynamic>{
      'brand': _brandKey(make),
      'machineMake': make,
      'manufacturer': make,
      'model': values['model'] ?? '',
      'machineName': values['model'] ?? '',
      'serialNumber': values['serialNumber'] ?? '',
      'organizationName': values['organizationName'],
      'customerName': values['organizationName'],
      'location': values['location'] ?? '',
      'department': values['department'] ?? '',
      'serviceMode': _normalize(values['serviceMode'] ?? '').contains('amc')
          ? 'amc'
          : 'on_call',
      'contactPersons': contacts,
      if (contacts.isNotEmpty) ...{
        'primaryContactId': 'voice_primary',
        'primaryContactName': contacts.first['name'],
        'primaryContactPhone': contacts.first['phone'],
      },
      'source': 'voice_assistant',
    };
    final result = await callFsmBackend('machineUpsert', {'machine': machine});
    _taskDraft = null;
    _setVoiceResult(
      'Machine saved. ${values['organizationName']} · $make · ${_blankLabel(values['serialNumber'])}. Record ID ${result['machineId']}.',
    );
  }

  Future<void> _saveVoiceWork(
    Map<String, String> values,
    String workType,
  ) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null)
      throw StateError('Sign in again before creating field work.');
    final engineer = (values['engineerName'] ?? '').trim().isEmpty
        ? null
        : await _findEmployee(_normalize(values['engineerName']!));
    if ((values['engineerName'] ?? '').trim().isNotEmpty && engineer == null) {
      throw StateError(
        'No active employee matched the engineer name. No organization, machine, or work order was saved.',
      );
    }
    final customerRows = await const PrimaryDataStore().query(
      collectionPath: 'customers',
      limit: 1000,
    );
    final organization = _normalize(values['customerName'] ?? '');
    final existing = customerRows
        .map(_flattenPrimaryRow)
        .where(
          (row) =>
              _normalize('${row['name'] ?? row['customerName'] ?? ''}') ==
                  organization &&
              row['isDeleted'] != true,
        )
        .firstOrNull;
    final customerId = existing == null
        ? FirebaseFirestore.instance.collection('customers').doc().id
        : '${existing['id']}';
    if (existing == null) {
      await const PrimaryDataStore().commitAdminChanges([
        {
          'path': 'customers/$customerId',
          'operation': 'set',
          'merge': false,
          'data': {
            'name': values['customerName'],
            'customerName': values['customerName'],
            'contactPerson': values['contactPerson'] ?? '',
            'phone': values['customerPhone'] ?? '',
            'email': values['customerEmail'] ?? '',
            'siteAddress': values['address'] ?? '',
            'createdByUid': user.uid,
            'createdAt': DateTime.now(),
          },
        },
      ]);
    }
    final workId = FirebaseFirestore.instance
        .collection('serviceCalls')
        .doc()
        .id;
    String? machineId;
    final serial = (values['machineSerialNumber'] ?? '').trim();
    final make = (values['machineMake'] ?? '').trim();
    if (make.isNotEmpty && serial.isNotEmpty) {
      final machineResult = await callFsmBackend('machineUpsert', {
        'machine': {
          'brand': _brandKey(make),
          'machineMake': make,
          'manufacturer': make,
          'model': values['machineModel'] ?? '',
          'machineName': values['machineModel'] ?? '',
          'serialNumber': serial,
          'customerId': customerId,
          'customerName': values['customerName'],
          'organizationName': values['customerName'],
          'location': values['location'] ?? '',
          'source': 'voice_assistant',
        },
      });
      machineId = machineResult['machineId'] as String?;
    }
    final now = DateTime.now();
    await const PrimaryDataStore().commitAdminChanges([
      {
        'path': 'serviceCalls/$workId',
        'operation': 'set',
        'merge': false,
        'data': {
          'workType': workType,
          'source': 'voice_assistant',
          'isDeleted': false,
          'title': (values['title'] ?? '').trim(),
          'customerName': values['customerName'],
          'customerId': customerId,
          'contactPerson': values['contactPerson'] ?? '',
          'customerPhone': values['customerPhone'] ?? '',
          'customerEmail': values['customerEmail'] ?? '',
          'address': values['address'] ?? '',
          'location': values['location'] ?? '',
          'machineMake': make,
          'machineModel': values['machineModel'] ?? '',
          'machineSerialNumber': serial,
          if (machineId != null) ...{
            'machineId': machineId,
            'machineRegistrySynced': true,
          },
          'description': values['description'],
          'scope': values['description'],
          'createdAt': now,
          'updatedAt': now,
          'dueAt': now.add(const Duration(hours: 4)),
          'tatHours': 4,
          'createdByUid': user.uid,
          'assignedEngineerUids': engineer == null
              ? <String>[]
              : <String>[engineer.id],
          'assignedToUid': engineer?.id ?? '',
          'assignedByUid': engineer == null ? '' : user.uid,
          'assignedAt': engineer == null ? null : now,
          'assignmentHistory': engineer == null
              ? <Map<String, dynamic>>[]
              : <Map<String, dynamic>>[
                  {
                    'engineerUids': [engineer.id],
                    'assignedByUid': user.uid,
                    'assignedAt': now,
                    'source': 'voice_assistant',
                  },
                ],
          'status': engineer == null ? 'unassigned' : 'assigned',
          'statusUpdatedAt': now,
          'holdReason': '',
        },
      },
    ]);
    _taskDraft = null;
    _setVoiceResult(
      '${workType == 'installation' ? 'Installation' : 'Service call'} created for ${values['customerName']}. ${engineer == null ? 'It is awaiting assignment.' : 'Assigned to ${engineer.profile['fullName'] ?? engineer.profile['username']}.'} Work order ID $workId.',
    );
    if (_yes(values['isDone'])) {
      await _startCompletion(workId, {
        'id': workId,
        'workType': workType,
        'customerName': values['customerName'],
        'title': values['title'],
        'description': values['description'],
      });
    }
  }

  Future<void> _assignWorkOrder() async {
    final jobs = await _loadVoiceWorkOrders();
    final open = jobs
        .where(
          (row) => !{
            'completed',
            'closed',
            'cancelled',
          }.contains('${row['status']}'.toLowerCase()),
        )
        .toList();
    final job = await _chooseVoiceRecord('Choose an open work order', open);
    if (job == null) return;
    final engineer = await _chooseEmployee();
    if (engineer == null) return;
    final confirmed = await _confirmVoiceSave(
      'Confirm assignment',
      '${job['title'] ?? job['customerName'] ?? 'Work order'}\nAssign to ${engineer.profile['fullName'] ?? engineer.profile['username']}?',
    );
    if (!confirmed) return;
    await callFsmBackend('updateWorkOrder', {
      'workOrderId': job['id'],
      'updates': {
        'addEngineerUids': [engineer.id],
      },
    });
    _setVoiceResult(
      'Work order assigned to ${engineer.profile['fullName'] ?? engineer.profile['username']}.',
    );
  }

  Future<void> _updateWorkOrder(String normalized) async {
    final jobs = await _loadVoiceWorkOrders();
    final open = jobs
        .where(
          (row) => !{
            'completed',
            'closed',
            'cancelled',
          }.contains('${row['status']}'.toLowerCase()),
        )
        .toList();
    final job = await _chooseVoiceRecord('Choose a work order to update', open);
    if (job == null) return;
    final status = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Update work status'),
        content: Wrap(
          spacing: 8,
          children: [
            for (final item in const [
              ('assigned', 'Assigned'),
              ('in_progress', 'In progress'),
              ('on_hold', 'On hold'),
              ('completed', 'Work done'),
            ])
              ActionChip(
                label: Text(item.$2),
                onPressed: () => Navigator.pop(context, item.$1),
              ),
          ],
        ),
      ),
    );
    if (status == null) return;
    if (status == 'completed') {
      await _startCompletion('${job['id']}', job);
      return;
    }
    var updates = <String, dynamic>{'status': status};
    if (status == 'on_hold') {
      final reason = await _askOneVoiceText('Why is this work on hold?');
      if (reason == null || reason.trim().isEmpty) return;
      updates['holdReason'] = reason.trim();
    }
    if (!await _confirmVoiceSave(
      'Confirm work update',
      '${job['title'] ?? job['customerName'] ?? 'Work order'}\nNew status: ${_voiceStatusLabel(status)}',
    ))
      return;
    await callFsmBackend('updateWorkOrder', {
      'workOrderId': job['id'],
      'updates': updates,
    });
    _setVoiceResult('Work status updated to ${_voiceStatusLabel(status)}.');
  }

  Future<void> _startCompletion(String workId, Map<String, dynamic> job) async {
    final workType = '${job['workType'] ?? 'service'}' == 'installation'
        ? 'installation'
        : 'service';
    final template = await FieldReportTemplate.load(workType);
    final values = <String, String>{
      for (final field in template.fields)
        if (field.type != 'checkbox' && !_isVoiceSignatureField(field.name))
          field.name: '',
    };
    values['CustomerName'] = '${job['customerName'] ?? ''}';
    final questions = <(String, String, bool)>[];
    for (final field in template.fields) {
      if (_isVoiceSignatureField(field.name)) continue;
      questions.add((
        field.name,
        '${field.label}? Say skip if blank.',
        field.name == 'CustomerName' ||
            (workType == 'service' &&
                {
                  'SymptomDescription',
                  'ActionDescription',
                }.contains(field.name)),
      ));
    }
    _taskDraft = {
      'kind': 'completion',
      'workId': workId,
      'job': job,
      'template': template,
      'workType': workType,
      'steps': questions,
      'step': 0,
      'values': values,
      'checks': <String, bool>{},
    };
    _askTaskStep();
  }

  Future<void> _saveVoiceCompletion(
    Map<String, String> values,
    FieldReportTemplate template,
    String workId,
    String workType,
  ) async {
    final customerName = values['CustomerName']?.trim() ?? '';
    final problem = (values['SymptomDescription'] ?? values['CallReason'] ?? '')
        .trim();
    final action =
        (values['ActionDescription'] ?? values['WorkPerformed'] ?? '').trim();
    if (customerName.isEmpty ||
        (workType == 'service' && (problem.isEmpty || action.isEmpty))) {
      throw StateError(
        workType == 'service'
            ? 'Customer, problem, and work performed are required to complete a service report.'
            : 'Customer name is required to complete an installation report.',
      );
    }
    final now = DateTime.now();
    if (workType == 'service') {
      values.putIfAbsent('CompletedDate', () => _dateLabel(now));
      values.putIfAbsent('CompletedTime', () => _clock(now));
    }
    final report = <String, dynamic>{
      'templateId': template.id,
      'templateValues': values,
      'checkboxValues':
          (_taskDraft?['checks'] as Map<String, bool>?) ?? <String, bool>{},
      'problemFound': problem,
      'workPerformed': action,
      'customerName': customerName,
      'engineerName': 'Administrator voice assistant',
      'physicalSignaturePending': true,
      'submittedAt': now.toIso8601String(),
    };
    final pdf = await buildFieldReportPdf(
      template: template,
      values: values,
      checkValues: report['checkboxValues'] as Map<String, bool>,
      customerSignature: null,
      engineerSignature: null,
      physicalSignaturePending: true,
    );
    final encoded = base64Encode(pdf);
    if (encoded.length > 850000)
      throw StateError('The voice report is too large to save.');
    await callFsmBackend('updateWorkOrder', {
      'workOrderId': workId,
      'updates': {
        'status': 'completed',
        'reportData': report,
        'reportPdfBase64': encoded,
      },
    });
    _taskDraft = null;
    _setVoiceResult(
      'The ${workType == 'installation' ? 'installation' : 'service'} report is saved and the work order is marked completed. The physical customer signature remains pending.',
    );
  }

  Future<List<Map<String, dynamic>>> _loadVoiceWorkOrders() async =>
      (await const PrimaryDataStore().query(
            collectionPath: 'serviceCalls',
            limit: 1000,
          ))
          .map(_flattenPrimaryRow)
          .where((row) => row['isDeleted'] != true)
          .toList();

  Future<Map<String, dynamic>?> _chooseVoiceRecord(
    String title,
    List<Map<String, dynamic>> rows,
  ) async {
    if (!mounted || rows.isEmpty) {
      _setVoiceResult('There are no matching open work orders.');
      return null;
    }
    return showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 540,
          height: 420,
          child: ListView(
            children: [
              for (final row in rows)
                ListTile(
                  title: Text(
                    '${row['title'] ?? row['customerName'] ?? 'Work order'}',
                  ),
                  subtitle: Text(
                    '${row['workType'] ?? 'service'} · ${row['customerName'] ?? ''} · ${_voiceStatusLabel('${row['status'] ?? 'unassigned'}')} · ${row['serviceCallNumber'] ?? row['id']}',
                  ),
                  onTap: () => Navigator.pop(context, row),
                ),
            ],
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

  Future<String?> _askOneVoiceText(String question) async {
    final controller = TextEditingController();
    try {
      return await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(question),
          content: TextField(controller: controller, autofocus: true),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  void _setVoiceResult(String message) {
    if (!mounted) return;
    setState(() {
      _answer = message;
      _resultKind = 'created';
      _rows = [];
    });
    _speak(message);
  }

  String _blankLabel(String? value) =>
      value == null || value.trim().isEmpty ? 'Not provided' : value.trim();
  bool _yes(String? value) => {
    'yes',
    'yeah',
    'yep',
    'sure',
    'correct',
    'y',
    'done',
    'completed',
    'work done',
  }.contains(_normalize(value ?? ''));
  String _followUpCommand(String command) {
    final normalized = _normalize(command);
    if (_lastVoiceCommand == null ||
        !RegExp(r'^(what about|how about|and|now|same for|what if)\b')
            .hasMatch(normalized))
      return command;
    final base = _lastVoiceCommand!.replaceAll(
      RegExp(
        r'\b(this|last|previous|past)\s+(month|week|year|7 days|30 days)\b',
        caseSensitive: false,
      ),
      ' ',
    );
    return '$base $command';
  }

  Future<_VoiceEmployee?> _findEmployee(String command) async {
    final docs = await _voiceEmployees();
    docs.sort(
      (a, b) => '${b.profile['fullName'] ?? ''}'.length.compareTo(
        '${a.profile['fullName'] ?? ''}'.length,
      ),
    );
    for (final doc in docs) {
      final data = doc.profile;
      final candidates = [
        data['fullName'],
        data['username'],
        data['employeeId'],
      ].whereType<String>().map(_normalize).where((value) => value.isNotEmpty);
      if (candidates.any(command.contains)) return doc;
    }
    return null;
  }

  Future<List<_VoiceEmployee>> _voiceEmployees() async {
    final rows = await const PrimaryDataStore()
        .query(collectionPath: 'users', limit: 1000)
        .timeout(const Duration(seconds: 20));
    return rows
        .map(_flattenPrimaryRow)
        .where((row) {
          return row['role'] == 'employee' &&
              row['isDeleted'] != true &&
              row['accountStatus'] != 'disabled';
        })
        .map((row) => _VoiceEmployee('${row['id'] ?? ''}', row))
        .toList();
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
            subtitle: Text(
              widget.wakeWordEnabled
                  ? 'Mic on · Say “Hey HLB” or ask about portal data'
                  : 'Ask about portal data, attendance, or machines',
            ),
            trailing: IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close),
            ),
          ),
          const Divider(height: 1),
          if (_learnedVoiceCount > 0)
            ListTile(
              dense: true,
              leading: const Icon(Icons.auto_awesome_outlined, size: 18),
              title: Text(
                'Learning your words and phrasing on this browser · $_learnedVoiceCount saved',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              trailing: TextButton(
                onPressed: () async {
                  await learning.clearVoiceLearning();
                  if (!mounted) return;
                  setState(() {
                    _learnedVoiceAliases = {};
                    _learnedVoiceCount = 0;
                  });
                },
                child: const Text('Clear'),
              ),
            ),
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
                if (_resultKind == 'portalRecords')
                  _PortalDataResult(title: _recordsTitle, rows: _rows),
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
                    if (_speechVoices.isNotEmpty)
                      Flexible(
                        flex: 2,
                        child: DropdownButton<String>(
                          isExpanded: true,
                          value: _speechVoices.contains(_speechVoice)
                              ? _speechVoice
                              : _speechVoices.first,
                          underline: const SizedBox.shrink(),
                          hint: const Text('Voice'),
                          items: _speechVoices
                              .map(
                                (item) => DropdownMenuItem(
                                  value: item,
                                  child: Text(
                                    item,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(growable: false),
                          onChanged: (value) {
                            if (value == null) return;
                            voice.stopSpeaking();
                            setState(() => _speechVoice = value);
                            voice.setSpeechSettings(_speechVoice, _speechRate);
                          },
                        ),
                      ),
                    if (_speechVoices.isNotEmpty) const SizedBox(width: 8),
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
                              label: const Text('Service call'),
                              onPressed: () =>
                                  _input.text = 'Create a service call',
                            ),
                            ActionChip(
                              label: const Text('Installation'),
                              onPressed: () =>
                                  _input.text = 'Create an installation report',
                            ),
                            ActionChip(
                              label: const Text('Assign work'),
                              onPressed: () =>
                                  _input.text = 'Assign a pending work order',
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
                            ActionChip(
                              label: const Text('Leave requests'),
                              onPressed: () => _input.text =
                                  'Show leave requests waiting for approval',
                            ),
                            ActionChip(
                              label: const Text('Payroll'),
                              onPressed: () =>
                                  _input.text = 'Show payroll this month',
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    const Icon(Icons.speed_rounded, size: 18),
                    const SizedBox(width: 8),
                    const Text('Speech'),
                    Expanded(
                      child: Slider(
                        min: .75,
                        max: 1.4,
                        divisions: 13,
                        value: _speechRate,
                        label: '${_speechRate.toStringAsFixed(2)}×',
                        onChanged: (value) {
                          setState(() => _speechRate = value);
                          voice.setSpeechSettings(_speechVoice, value);
                        },
                      ),
                    ),
                    Text('${_speechRate.toStringAsFixed(2)}×'),
                    IconButton(
                      tooltip: widget.wakeWordEnabled
                          ? 'Turn wake-word microphone off'
                          : 'Turn wake-word microphone on',
                      onPressed: () =>
                          widget.onWakeWordChanged(!widget.wakeWordEnabled),
                      icon: Icon(
                        widget.wakeWordEnabled
                            ? Icons.mic_rounded
                            : Icons.mic_off_rounded,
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
                        onChanged: (_) => voice.stopSpeaking(),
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
                    IconButton(
                      tooltip: 'Stop speech and listen',
                      onPressed: _working ? null : _listen,
                      icon: const Icon(Icons.record_voice_over_rounded),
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
                      ? 'Audio is processed by your browser speech service while the mic is on. Audio is not stored in the portal. Say something while it speaks to interrupt.'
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

class _PortalDataResult extends StatelessWidget {
  const _PortalDataResult({required this.title, required this.rows});
  final String title;
  final List<Map<String, dynamic>> rows;

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        if (rows.isEmpty)
          const ListTile(title: Text('No matching records were found.')),
        for (final row in rows.take(40))
          ExpansionTile(
            dense: true,
            title: Text(
              '${row['title'] ?? row['subject'] ?? row['organizationName'] ?? row['employeeName'] ?? row['fullName'] ?? row['customerName'] ?? row['workOrderNumber'] ?? row['id'] ?? 'Record'}',
            ),
            subtitle: Text(
              [
                if (_recordDate(row) case final date?)
                  '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}',
                if (row['status'] != null) '${row['status']}',
                if (row['username'] != null) '@${row['username']}',
              ].join(' · '),
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 14),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(_formatDetailMap(row, null)),
                ),
              ),
            ],
          ),
      ],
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

class _AttendancePeriod {
  const _AttendancePeriod(this.period, this.day);
  final String period;
  final String? day;
}

class _VoiceEmployee {
  const _VoiceEmployee(this.id, this.profile);
  final String id;
  final Map<String, dynamic> profile;
}

class _VoiceDateRange {
  const _VoiceDateRange(this.start, this.endExclusive, this.label);
  final DateTime start;
  final DateTime endExclusive;
  final String label;
}

_VoiceDateRange? _voiceDateRange(String query) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  if (query.split(' ').contains('today') || query.split(' ').contains('आज')) {
    return _VoiceDateRange(today, today.add(const Duration(days: 1)), 'Today');
  }
  if (query.split(' ').contains('yesterday') ||
      query.split(' ').contains('कल')) {
    final date = today.subtract(const Duration(days: 1));
    return _VoiceDateRange(date, today, 'Yesterday');
  }
  if (query.contains('this week') || query.contains('इस सप्ताह')) {
    final start = today.subtract(Duration(days: today.weekday - 1));
    return _VoiceDateRange(
      start,
      start.add(const Duration(days: 7)),
      'This week',
    );
  }
  if (query.contains('last week') ||
      query.contains('previous week') ||
      query.contains('पिछले सप्ताह')) {
    final thisWeek = today.subtract(Duration(days: today.weekday - 1));
    final start = thisWeek.subtract(const Duration(days: 7));
    return _VoiceDateRange(start, thisWeek, 'Last week');
  }
  if (query.contains('last 7 days') || query.contains('past 7 days')) {
    final start = today.subtract(const Duration(days: 6));
    return _VoiceDateRange(
      start,
      today.add(const Duration(days: 1)),
      'Last 7 days',
    );
  }
  if (query.contains('last 30 days') || query.contains('past 30 days')) {
    final start = today.subtract(const Duration(days: 29));
    return _VoiceDateRange(
      start,
      today.add(const Duration(days: 1)),
      'Last 30 days',
    );
  }
  if (query.contains('this month') || query.contains('इस महीने')) {
    final start = DateTime(now.year, now.month);
    return _VoiceDateRange(
      start,
      DateTime(now.year, now.month + 1),
      'This month',
    );
  }
  if (query.contains('last month') ||
      query.contains('previous month') ||
      query.contains('पिछले महीने')) {
    final start = DateTime(now.year, now.month - 1);
    return _VoiceDateRange(start, DateTime(now.year, now.month), 'Last month');
  }
  if (query.contains('this year') || query.contains('इस साल')) {
    final start = DateTime(now.year);
    return _VoiceDateRange(start, DateTime(now.year + 1), 'This year');
  }
  final day = RegExp(
    r'\b(20\d{2}-\d{1,2}-\d{1,2}|\d{1,2}[/. -]\d{1,2}[/. -]20\d{2})\b',
  ).firstMatch(query);
  if (day != null) {
    final parsed =
        DateTime.tryParse(day.group(0)!) ?? _parseVoiceDate(day.group(0)!);
    if (parsed != null) {
      final start = DateTime(parsed.year, parsed.month, parsed.day);
      return _VoiceDateRange(
        start,
        start.add(const Duration(days: 1)),
        _dateLabel(start),
      );
    }
  }
  if (_hasExplicitPeriod(query)) {
    if (RegExp(r'\b20\d{2}\b').hasMatch(query) &&
        !RegExp(
          r'\b(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec|january|february|march|april|june|july|august|september|october|november|december)\b',
        ).hasMatch(query)) {
      final year = int.parse(
        RegExp(r'\b20\d{2}\b').firstMatch(query)!.group(0)!,
      );
      return _VoiceDateRange(DateTime(year), DateTime(year + 1), '$year');
    }
    final period = _attendancePeriod(query).period.split('-');
    final start = DateTime(int.parse(period[0]), int.parse(period[1]));
    return _VoiceDateRange(
      start,
      DateTime(start.year, start.month + 1),
      _monthName(_attendancePeriod(query).period),
    );
  }
  return null;
}

DateTime? _parseVoiceDate(String value) {
  final match = RegExp(r'^(\d{1,2})[/. -](\d{1,2})[/. -](20\d{2})$')
      .firstMatch(value);
  if (match == null) return null;
  return DateTime(
    int.parse(match.group(3)!),
    int.parse(match.group(2)!),
    int.parse(match.group(1)!),
  );
}

String _dateLabel(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

Map<String, dynamic> _flattenPrimaryRow(Map<String, dynamic> row) {
  final data = row['data'];
  return {
    if (data is Map) ...Map<String, dynamic>.from(data),
    if (row['id'] != null) 'id': row['id'],
    if (row['path'] != null) 'recordPath': row['path'],
  };
}

bool _isInstallationRecord(Map<String, dynamic> row) {
  final report = row['reportData'] is Map
      ? Map<String, dynamic>.from(row['reportData'] as Map)
      : row['report'] is Map
      ? Map<String, dynamic>.from(row['report'] as Map)
      : <String, dynamic>{};
  final templateId = '${report['templateId'] ?? row['templateId'] ?? ''}'
      .toLowerCase();
  return '${row['workType'] ?? ''}'.toLowerCase() == 'installation' ||
      templateId.startsWith('installation');
}

class _PortalVoiceSection {
  const _PortalVoiceSection(
    this.collection,
    this.title,
    this.words, {
    this.isPayroll = false,
    this.installationOnly = false,
  });
  final String collection;
  final String title;
  final Set<String> words;
  final bool isPayroll;
  final bool installationOnly;
}

const _voiceSections = <_PortalVoiceSection>[
  _PortalVoiceSection('attendanceChangeRequests', 'Attendance corrections', {
    'regularization',
    'regularize',
    'regularization request',
    'attendance correction',
    'punch correction',
    'approval',
    'approvals',
    'अनुमति',
  }),
  _PortalVoiceSection('leaveRequests', 'Leave requests', {
    'leave',
    'leaves',
    'vacation',
    'chutti',
    'छुट्टी',
  }),
  _PortalVoiceSection('serviceCalls', 'Service calls', {
    'service',
    'call',
    'calls',
    'repair',
    'मरम्मत',
    'सर्विस',
  }),
  _PortalVoiceSection('serviceCalls', 'Installations', {
    'installation',
    'installations',
    'इंस्टॉलेशन',
    'स्थापना',
  }, installationOnly: true),
  _PortalVoiceSection('workOrders', 'Work orders', {
    'work',
    'order',
    'orders',
    'assignment',
    'काम',
    'ऑर्डर',
  }),
  _PortalVoiceSection('payrollEntries', 'Payroll', {
    'payroll',
    'salary',
    'payslip',
    'wages',
    'वेतन',
    'तनख्वाह',
  }, isPayroll: true),
  _PortalVoiceSection('salesLeads', 'Sales leads', {
    'lead',
    'leads',
    'buyer',
    'buyers',
    'opportunity',
    'बायर',
    'लीड',
  }),
  _PortalVoiceSection('salesTenders', 'Tenders', {
    'tender',
    'tenders',
    'bid',
    'bids',
    'निविदा',
    'टेंडर',
  }),
  _PortalVoiceSection('salesQuotations', 'Quotations', {
    'quote',
    'quotes',
    'quotation',
    'quotations',
    'कोटेशन',
  }),
  _PortalVoiceSection('users', 'Employees', {
    'employee',
    'employees',
    'team',
    'staff',
    'कर्मचारी',
    'स्टाफ',
  }),
  _PortalVoiceSection('locations', 'Location history', {
    'location',
    'locations',
    'route',
    'routes',
    'लोकेशन',
    'स्थान',
  }),
  _PortalVoiceSection('locationAttemptEvents', 'Location monitoring attempts', {
    'location failure',
    'location inactivity',
    'tracking alert',
    'failed location',
    'monitoring attempt',
  }),
  _PortalVoiceSection('counterReadings', 'Machine counter readings', {
    'counter',
    'meter',
    'page count',
    'black and white',
    'colour counter',
    'color counter',
  }),
  _PortalVoiceSection('customers', 'Organizations', {
    'organization',
    'organizations',
    'customer',
    'customers',
    'company',
    'companies',
    'client',
    'clients',
  }),
  _PortalVoiceSection('notifications', 'Portal notifications', {
    'notification',
    'notifications',
    'alert',
    'alerts',
    'inbox',
    'communication',
    'communications',
    'message',
    'messages',
  }),
  _PortalVoiceSection('holidays', 'Holidays', {
    'holiday',
    'holidays',
    'public holiday',
    'calendar',
  }),
  _PortalVoiceSection('salesProducts', 'Products and catalogue', {
    'catalog',
    'catalogue',
    'product',
    'products',
    'pricing',
  }),
];

const _helpAnswer =
    'Ask about any portal section, or say: add a machine; create a service call; create an installation report; assign a work order; update work status; show the complete service sheet; check attendance, leave, payroll, sales, machines, contacts, counters, locations, notifications, and approvals. I will ask for missing details one at a time and show the complete record before saving.';

_PortalVoiceSection? _portalDataSection(String query) {
  for (final section in _voiceSections) {
    if (section.words.any((word) => query.split(' ').contains(word))) {
      return section;
    }
  }
  return null;
}

bool _isPortalDataQuery(String query) => _portalDataSection(query) != null;

Set<String> _genericSearchTerms(String query, Set<String> sectionWords) {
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
    'how',
    'many',
    'much',
    'count',
    'total',
    'number',
    'records',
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
    'under',
    'belongs',
    'belonging',
    'registered',
    'listed',
    'associated',
    'related',
    'from',
    'about',
    'me',
    'my',
    'all',
    'on',
    'this',
    'last',
    'previous',
    'past',
    'month',
    'year',
    'week',
    'day',
    'days',
    'within',
    'during',
    'since',
    '7',
    '30',
    'today',
    'yesterday',
    'completed',
    'pending',
    'approved',
    'rejected',
    'hold',
    'held',
    'status',
    'record',
    'what',
    'was',
    'were',
    'did',
    'has',
    'have',
    'been',
    'do',
    'does',
    'करो',
    'दिखाओ',
    'बताओ',
    'खोजो',
    'कितने',
    'कितना',
    'पिछले',
    'महीने',
    'दिन',
    'सप्ताह',
    'साल',
    'इस',
    'आज',
    'कल',
    'का',
    'की',
    'के',
    'में',
    'पर',
    'कर्मचारी',
    'दिखाइए',
  };
  return query
      .split(' ')
      .where(
        (word) =>
            word.length > 1 &&
            !ignored.contains(word) &&
            !sectionWords.contains(word),
      )
      .toSet();
}

bool _hasExplicitPeriod(String query) =>
    RegExp(r'\b20\d{2}[-/. ]\d{1,2}[-/. ]\d{1,2}\b').hasMatch(query) ||
    RegExp(r'\b\d{1,2}[-/. ]\d{1,2}[-/. ]20\d{2}\b').hasMatch(query) ||
    RegExp(r'\b20\d{2}\b').hasMatch(query) ||
    [
      'january',
      'february',
      'march',
      'april',
      'may',
      'june',
      'july',
      'august',
      'september',
      'october',
      'november',
      'december',
      'jan',
      'feb',
      'mar',
      'apr',
      'jun',
      'jul',
      'aug',
      'sep',
      'oct',
      'nov',
      'dec',
      'जनवरी',
      'फरवरी',
      'मार्च',
      'अप्रैल',
      'मई',
      'जून',
      'जुलाई',
      'अगस्त',
      'सितंबर',
      'अक्टूबर',
      'नवंबर',
      'दिसंबर',
      'last month',
      'previous month',
      'पिछले महीने',
    ].any(query.contains);

DateTime? _recordDate(Map<String, dynamic> row) {
  for (final key in [
    'workDate',
    'date',
    'createdAt',
    'requestedAt',
    'requestDate',
    'serviceDate',
    'completedAt',
    'resolvedAt',
    'updatedAt',
    'checkIn',
    'startDate',
    'month',
  ]) {
    final value = row[key];
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    if (value is Map && value['_seconds'] is num) {
      return DateTime.fromMillisecondsSinceEpoch(
        (value['_seconds'] as num).toInt() * 1000,
        isUtc: true,
      );
    }
    if (value is String) {
      final parsed = DateTime.tryParse(value);
      if (parsed != null) return parsed;
    }
  }
  return null;
}

String _statusBucket(Map<String, dynamic> row) {
  final status = _normalize(
    [
      row['status'],
      row['state'],
      row['workflowStatus'],
      row['approvalStatus'],
    ].whereType<Object>().join(' '),
  );
  if (RegExp(r'\b(hold|on hold|paused)\b').hasMatch(status)) return 'on hold';
  if (RegExp(r'\b(reject|rejected|denied|cancelled|canceled)\b')
      .hasMatch(status))
    return 'rejected';
  if (RegExp(r'\b(complete|completed|closed|done|approved|resolved|paid)\b')
      .hasMatch(status))
    return 'completed';
  if (RegExp(r'\b(pending|open|review|awaiting|assigned|progress|requested)\b')
      .hasMatch(status))
    return 'pending';
  return 'other';
}

double _recordAmount(Map<String, dynamic> row) {
  for (final key in [
    'netPay',
    'netSalary',
    'netAmount',
    'salaryAmount',
    'paidAmount',
    'amount',
    'finalAmount',
  ]) {
    final value = row[key];
    if (value is num) return value.toDouble();
    if (value is String) {
      final parsed = double.tryParse(value.replaceAll(RegExp(r'[^0-9.-]'), ''));
      if (parsed != null) return parsed;
    }
  }
  return 0;
}

double _number(Object? value) =>
    value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

String _formatNumber(double value) => value == value.roundToDouble()
    ? value.toInt().toString()
    : value.toStringAsFixed(1);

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
    final value = cleanVoiceFilterValue(match?.group(1) ?? '');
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
    'under',
    'belongs',
    'belonging',
    'registered',
    'listed',
    'associated',
    'related',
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
    'organization' => [
      'organizationName',
      'customerName',
      'organization',
      'companyName',
      'accountName',
      'siteName',
      'branchName',
      'customerId',
    ],
    'serialNumber' => ['serialNumber', 'machineSerialNumber', 'serial'],
    'machineMake' => ['machineMake', 'brand', 'manufacturer'],
    'model' => ['model', 'machineModel', 'machineName', 'machineType'],
    'location' => [
      'location',
      'siteAddress',
      'address',
      'streetAddress',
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

String _machineVoiceSummary(Map<String, dynamic> row) {
  String first(List<String> keys, [String fallback = 'not recorded']) {
    for (final key in keys) {
      final value = _displayMachineValue(row[key]).trim();
      if (value.isNotEmpty) return value;
    }
    return fallback;
  }

  final organization = first([
    'organizationName',
    'customerName',
    'companyName',
  ]);
  final make = first(['machineMake', 'brand', 'manufacturer']);
  final model = first(['model', 'machineModel', 'machineName']);
  final serial = first(['serialNumber', 'machineSerialNumber', 'serial']);
  final location = first(['location', 'siteAddress', 'branch', 'city'], '');
  final department = first(['department'], '');
  return '$organization: $make $model, serial $serial'
      '${location.isEmpty ? '' : ', location $location'}'
      '${department.isEmpty ? '' : ', department $department'}.';
}

bool _containsNormalized(String source, String query) {
  return machineVoiceTextMatches(source, query);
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
bool _isWorkCreate(String query) =>
    RegExp(
      r'\b(add|create|new|start|open|raise|log|record)\b.*\b(service call|service request|work order|installation|installation report)\b|\b(service call|service request|work order|installation report)\b.*\b(add|create|new|raise|log)\b',
    ).hasMatch(query) ||
    query.contains('नई सर्विस') ||
    query.contains('इंस्टॉलेशन रिपोर्ट बनाओ');
bool _isWorkAssign(String query) => RegExp(
  r'\b(assign|allocate|allot|give)\b.*\b(service|installation|work|call|engineer)\b|\b(assign|allocate|allot)\b.*\b(to|engineer)\b',
).hasMatch(query);
bool _isWorkUpdate(String query) => RegExp(
  r'\b(mark|set|change|update|put|place|complete|finish|close)\b.*\b(work|call|installation|order|status|done|hold)\b|\b(work|service call|installation|order)\b.*\b(done|completed|on hold|in progress|status)\b',
).hasMatch(query);
bool _isVoiceSignatureField(String name) =>
    name.toLowerCase().contains('signature') ||
    name.toLowerCase().contains('seal');
bool _isDashboardQuery(String query) => [
  'dashboard',
  'overview',
  'team pulse',
  'summary',
  'what needs attention',
  'आज क्या',
].any(query.contains);
String _voiceStatusLabel(String value) => switch (value) {
  'unassigned' => 'Awaiting assignment',
  'in_progress' => 'In progress',
  'on_hold' => 'On hold',
  'completed' => 'Completed',
  'closed' => 'Closed',
  'assigned' => 'Assigned',
  _ => value,
};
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
  'asset number',
  'device',
  'equipment',
  'owned by',
  'belongs to',
  'registered under',
].any(query.contains);
String _normalize(String value) => value
    .toLowerCase()
    .replaceAll(
      RegExp(
        r'\b(?:r\s*[- ]\s*i\s*[- ]\s*c\s*[- ]\s*o\s*[- ]\s*h|r\s+i\s+c\s+o\s+h)\b',
      ),
      'ricoh',
    )
    .replaceAll(RegExp(r'\b(?:recoh|reecoh|ricco|riko)\b'), 'ricoh')
    .replaceAll(RegExp(r'\b(?:conica|konika)\s+minolta\b'), 'konica minolta')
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

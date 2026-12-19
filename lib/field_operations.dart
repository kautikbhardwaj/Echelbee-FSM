import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'customer_directory.dart';
import 'employee_lifecycle.dart';
import 'field_report_templates.dart';
import 'firestore_error_messages.dart';
import 'machine_service_history.dart';
import 'fsm_backend.dart';
import 'primary_data_store.dart';
import 'pdf_download.dart';
import 'work_order_policy.dart';
import 'trash_center.dart';

const _jaipurAutoAssignLimitKm = 80.0;

class _WorkOrderRecord {
  const _WorkOrderRecord({required this.id, required this.value});

  factory _WorkOrderRecord.fromPrimaryRow(Map<String, dynamic> row) =>
      _WorkOrderRecord(
        id: row['id'] as String? ?? '',
        value: Map<String, dynamic>.from((row['data'] as Map?) ?? const {}),
      );

  final String id;
  final Map<String, dynamic> value;

  Map<String, dynamic> data() => value;

  DocumentReference<Map<String, dynamic>> get reference =>
      FirebaseFirestore.instance.collection('serviceCalls').doc(id);
}

class _MachineRecord {
  const _MachineRecord({required this.id, required this.value});

  factory _MachineRecord.fromPrimaryRow(Map<String, dynamic> row) =>
      _MachineRecord(
        id: row['id'] as String? ?? '',
        value: Map<String, dynamic>.from((row['data'] as Map?) ?? const {}),
      );

  final String id;
  final Map<String, dynamic> value;

  Map<String, dynamic> data() => value;

  DocumentReference<Map<String, dynamic>> get reference =>
      FirebaseFirestore.instance.collection('machines').doc(id);
}

class _EmployeeOption {
  const _EmployeeOption({required this.id, required this.value});

  factory _EmployeeOption.fromPrimaryRow(Map<String, dynamic> row) =>
      _EmployeeOption(
        id: row['id'] as String? ?? '',
        value: Map<String, dynamic>.from((row['data'] as Map?) ?? const {}),
      );

  final String id;
  final Map<String, dynamic> value;

  Map<String, dynamic> data() => value;
}

Stream<List<_WorkOrderRecord>> _watchWorkOrders({String? employeeUid}) =>
    employeeUid == null
    ? FirebaseFirestore.instance
          .collection('serviceCalls')
          .snapshots()
          .map(
            (snapshot) => snapshot.docs
                .map(
                  (document) =>
                      _WorkOrderRecord(id: document.id, value: document.data()),
                )
                .where((job) => job.data()['isDeleted'] != true)
                .toList(growable: false),
          )
    : _watchAllPrimary(collectionPath: 'serviceCalls').map(
        (rows) => rows
            .map(_WorkOrderRecord.fromPrimaryRow)
            .where(
              (job) => job.id.isNotEmpty && job.data()['isDeleted'] != true,
            )
            .where(
              (job) => _fieldWorkEngineerUids(job.data()).contains(employeeUid),
            )
            .toList(growable: false),
      );

Stream<List<_MachineRecord>> _watchMachines() =>
    _watchAllPrimary(collectionPath: 'machines').map(
      (rows) => rows
          .map(_MachineRecord.fromPrimaryRow)
          .where(
            (machine) =>
                machine.id.isNotEmpty && machine.data()['isDeleted'] != true,
          )
          .toList(growable: false),
    );

Stream<List<Map<String, dynamic>>> _watchAllPrimary({
  required String collectionPath,
  Duration refreshInterval = const Duration(seconds: 15),
}) async* {
  while (true) {
    try {
      final rows = <Map<String, dynamic>>[];
      var offset = 0;
      while (true) {
        final page = await const PrimaryDataStore().query(
          collectionPath: collectionPath,
          limit: 500,
          offset: offset,
        );
        rows.addAll(page);
        if (page.length < 500) break;
        offset += page.length;
      }
      yield rows;
    } catch (error, stackTrace) {
      yield* Stream<List<Map<String, dynamic>>>.error(error, stackTrace);
    }
    await Future<void>.delayed(refreshInterval);
  }
}

class AdminFieldOperationsPage extends StatefulWidget {
  const AdminFieldOperationsPage({
    super.key,
    required this.administratorUid,
    this.initialFilter = 'All',
  });

  final String administratorUid;
  final String initialFilter;

  @override
  State<AdminFieldOperationsPage> createState() =>
      _AdminFieldOperationsPageState();
}

class _AdminFieldOperationsPageState extends State<AdminFieldOperationsPage> {
  Future<void> _createJob() async {
    await showDialog<void>(
      context: context,
      builder: (_) =>
          _CreateFieldJobDialog(administratorUid: widget.administratorUid),
    );
  }

  Future<void> _openJob(_WorkOrderRecord job) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _AdminJobDetailsSheet(
        jobId: job.id,
        jobRef: job.reference,
        job: job.data(),
        administratorUid: widget.administratorUid,
      ),
    );
  }

  Future<void> _moveJobToTrash(_WorkOrderRecord job) async {
    final data = job.data();
    final title = data['title'] as String? ?? 'Work order';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Move work order to Trash?'),
        content: Text(
          '“$title” will leave active Field Work lists. It can be restored from Trash for 60 days.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Move to Trash'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await TrashArchiveService.moveToTrash(
        sourceCollection: 'serviceCalls',
        sourceId: job.id,
        itemType: data['workType'] == 'installation'
            ? 'installation'
            : 'service_call',
        displayName: title,
        displayDetails:
            '${data['customerName'] ?? 'Customer'} · ${_statusLabel(data['status'] as String? ?? 'unassigned')}',
        administratorUid: widget.administratorUid,
      );
      _message('“$title” moved to Trash. Open Trash to restore it.');
    } on StateError catch (error) {
      _message(error.message.toString());
    } on FirebaseException catch (error) {
      _message(firestoreActionError(error, 'Moving this work order to Trash'));
    }
  }

  Future<void> _setAutoAssign(bool enabled) async {
    try {
      await const PrimaryDataStore().commitAdminChanges([
        {
          'path': 'appSettings/fieldOperations',
          'operation': 'set',
          'merge': true,
          'data': {
            'autoAssignEnabled': enabled,
            'autoAssignLimitKm': _jaipurAutoAssignLimitKm,
            'updatedByUid': widget.administratorUid,
            'updatedAt': DateTime.now(),
          },
        },
      ]);
    } on FirebaseException catch (error) {
      _message(firestoreActionError(error, 'Updating auto-assignment'));
    }
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 5,
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          widget.initialFilter == 'Service calls'
              ? 'Service call dashboard'
              : 'Field Work dashboard',
        ),
        actions: [
          IconButton(
            tooltip: 'Trash and restore',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    AdminTrashPage(administratorUid: widget.administratorUid),
              ),
            ),
            icon: const Icon(Icons.delete_outline),
          ),
          const SizedBox(width: 8),
        ],
        bottom: const TabBar(
          isScrollable: true,
          tabs: [
            Tab(icon: Icon(Icons.assignment_outlined), text: 'Work orders'),
            Tab(icon: Icon(Icons.print_outlined), text: 'Machines & QR'),
            Tab(icon: Icon(Icons.description_outlined), text: 'Reports'),
            Tab(icon: Icon(Icons.business_outlined), text: 'Customers'),
            Tab(
              icon: Icon(Icons.analytics_outlined),
              text: 'Employee activity',
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createJob,
        icon: const Icon(Icons.add),
        label: const Text('New work order'),
      ),
      body: TabBarView(
        children: [
          _AdminWorkOrdersView(
            administratorUid: widget.administratorUid,
            initialFilter: widget.initialFilter,
            onOpenJob: _openJob,
            onMoveToTrash: _moveJobToTrash,
            onAutoAssignChanged: _setAutoAssign,
          ),
          _AdminMachinesView(administratorUid: widget.administratorUid),
          _AdminReportsView(onOpenJob: _openJob),
          AdminCustomerDirectoryPage(administratorUid: widget.administratorUid),
          _AdminEmployeeWorkView(
            administratorUid: widget.administratorUid,
            onOpenJob: _openJob,
          ),
        ],
      ),
    ),
  );
}

class _AdminWorkOrdersView extends StatefulWidget {
  const _AdminWorkOrdersView({
    required this.administratorUid,
    required this.initialFilter,
    required this.onOpenJob,
    required this.onMoveToTrash,
    required this.onAutoAssignChanged,
  });

  final String administratorUid;
  final String initialFilter;
  final ValueChanged<_WorkOrderRecord> onOpenJob;
  final ValueChanged<_WorkOrderRecord> onMoveToTrash;
  final ValueChanged<bool> onAutoAssignChanged;

  @override
  State<_AdminWorkOrdersView> createState() => _AdminWorkOrdersViewState();
}

class _AdminWorkOrdersViewState extends State<_AdminWorkOrdersView> {
  final _search = TextEditingController();
  late String _filter = widget.initialFilter;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matchesFilter(Map<String, dynamic> data) {
    final status = data['status'] as String? ?? 'unassigned';
    final workType = data['workType'] as String? ?? 'service';
    final due = _timeValue(data['dueAt']);
    final isOverdue =
        due != null && due.isBefore(DateTime.now()) && !_closed(status);
    final assigned = data['assignedEngineerUids'];
    final hasAssignee =
        (assigned is List && assigned.isNotEmpty) ||
        ((data['assignedToUid'] as String?)?.trim().isNotEmpty ?? false);
    return switch (_filter) {
      'Service calls' => workType == 'service',
      'Installations' => workType == 'installation',
      'Awaiting assignment' => status == 'unassigned' || !hasAssignee,
      'Assigned' => status == 'assigned',
      'In progress' => status == 'in_progress',
      'Overdue' => isOverdue,
      'On hold' => status == 'on_hold',
      'Completed' => status == 'completed' || status == 'closed',
      'Open' => !_closed(status),
      _ => true,
    };
  }

  bool _matchesSearch(Map<String, dynamic> data, String query) {
    if (query.isEmpty) return true;
    final text = [
      data['title'],
      data['customerName'],
      data['customerPhone'],
      data['address'],
      data['status'],
      data['workType'],
      data['machineSerialNumber'],
      data['serialNumber'],
    ].whereType<Object>().join(' ').toLowerCase();
    return text.contains(query);
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<Map<String, dynamic>?>(
    stream: const PrimaryDataStore().watchDocument(
      path: 'appSettings/fieldOperations',
    ),
    builder: (context, settingsSnapshot) =>
        StreamBuilder<List<_WorkOrderRecord>>(
          stream: _watchWorkOrders(),
          builder: (context, jobsSnapshot) {
            if (jobsSnapshot.hasError) {
              return const Center(
                child: Text('Work orders could not be loaded.'),
              );
            }
            if (!jobsSnapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final allJobs =
                jobsSnapshot.data!
                    .where((job) => job.data()['isDeleted'] != true)
                    .toList()
                  ..sort(
                    (a, b) =>
                        (_timeValue(b.data()['createdAt']) ??
                                DateTime.fromMillisecondsSinceEpoch(0))
                            .compareTo(
                              _timeValue(a.data()['createdAt']) ??
                                  DateTime.fromMillisecondsSinceEpoch(0),
                            ),
                  );
            final open = allJobs
                .where((job) => !_closed(job.data()['status']))
                .length;
            final overdue = allJobs.where((job) {
              final due = _timeValue(job.data()['dueAt']);
              return due != null &&
                  due.isBefore(DateTime.now()) &&
                  !_closed(job.data()['status']);
            }).length;
            final held = allJobs
                .where((job) => job.data()['status'] == 'on_hold')
                .length;
            final query = _search.text.trim().toLowerCase();
            final jobs = allJobs
                .where(
                  (job) =>
                      _matchesFilter(job.data()) &&
                      _matchesSearch(job.data(), query),
                )
                .toList();
            final settings = Map<String, dynamic>.from(
              (settingsSnapshot.data?['data'] as Map?) ?? const {},
            );
            final autoAssign = settings['autoAssignEnabled'] == true;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 100),
              children: [
                _StatsStrip(
                  onTap: (label) => setState(() => _filter = label),
                  values: [
                    ('Open', '$open', Icons.assignment),
                    ('Overdue', '$overdue', Icons.timer_off_outlined),
                    ('On hold', '$held', Icons.pause_circle_outline),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Search calls, customers, phone or address',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            onPressed: () {
                              _search.clear();
                              setState(() {});
                            },
                            icon: const Icon(Icons.close),
                          ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children:
                        [
                              'All',
                              'Open',
                              'Service calls',
                              'Installations',
                              'Awaiting assignment',
                              'Assigned',
                              'In progress',
                              'Overdue',
                              'On hold',
                              'Completed',
                            ]
                            .map(
                              (filter) => Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(filter),
                                  selected: _filter == filter,
                                  onSelected: (_) =>
                                      setState(() => _filter = filter),
                                ),
                              ),
                            )
                            .toList(),
                  ),
                ),
                const SizedBox(height: 6),
                Card(
                  child: SwitchListTile.adaptive(
                    value: autoAssign,
                    onChanged: widget.onAutoAssignChanged,
                    title: const Text('Automatically assign nearby calls'),
                    subtitle: const Text(
                      'Calls over 80 km from Jaipur stay in the Admin queue.',
                    ),
                    secondary: const Icon(Icons.auto_awesome_outlined),
                  ),
                ),
                if (allJobs.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 40),
                    child: _EmptyWorkState(
                      title: 'No work orders yet',
                      message: 'Create a service call or installation to get started.',
                    ),
                  )
                else if (jobs.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 32),
                    child: _EmptyWorkState(
                      title: 'No matching work orders',
                      message: 'Change the status filter or search text.',
                    ),
                  )
                else
                  ...jobs.map(
                    (job) => _AdminJobCard(
                      job: job,
                      onTap: () => widget.onOpenJob(job),
                      onMoveToTrash: () => widget.onMoveToTrash(job),
                    ),
                  ),
              ],
            );
          },
        ),
  );
}

class _AdminReportsView extends StatefulWidget {
  const _AdminReportsView({required this.onOpenJob});

  final ValueChanged<_WorkOrderRecord> onOpenJob;

  @override
  State<_AdminReportsView> createState() => _AdminReportsViewState();
}

class _AdminReportsViewState extends State<_AdminReportsView> {
  final _search = TextEditingController();
  String _typeFilter = 'All reports';
  String _engineerFilter = '';
  String _customerFilter = '';
  DateTimeRange? _dateRange;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Map<String, dynamic> _reportData(Map<String, dynamic> job) {
    final value = job['reportData'];
    return value is Map
        ? Map<String, dynamic>.from(value)
        : const <String, dynamic>{};
  }

  Map<String, dynamic> _templateValues(Map<String, dynamic> job) {
    final value = _reportData(job)['templateValues'];
    return value is Map
        ? Map<String, dynamic>.from(value)
        : const <String, dynamic>{};
  }

  bool _isInstallation(Map<String, dynamic> job) {
    final report = _reportData(job);
    return job['workType'] == 'installation' ||
        (report['templateId'] as String? ?? '').startsWith('installation');
  }

  String _customerName(Map<String, dynamic> job) {
    final values = _templateValues(job);
    final report = _reportData(job);
    return (job['customerName'] as String? ??
            report['customerName'] as String? ??
            values['CustomerName'] as String? ??
            'Customer')
        .trim();
  }

  String _engineerName(Map<String, dynamic> job) {
    final report = _reportData(job);
    final values = _templateValues(job);
    final name =
        (report['engineerName'] as String? ??
                values['EngineerTechnicianName'] as String? ??
                '')
            .trim();
    if (name.isNotEmpty) return name;
    final submittedBy = (job['reportSubmittedByUid'] as String? ?? '').trim();
    return submittedBy.isEmpty ? 'Engineer not recorded' : submittedBy;
  }

  DateTime? _reportDate(Map<String, dynamic> job) {
    final report = _reportData(job);
    final submittedAt = DateTime.tryParse(
      report['submittedAt']?.toString() ?? '',
    );
    return _timeValue(job['reportSubmittedAt']) ??
        submittedAt ??
        _timeValue(job['createdAt']);
  }

  bool _matchesDate(Map<String, dynamic> job) {
    final range = _dateRange;
    if (range == null) return true;
    final date = _reportDate(job);
    if (date == null) return false;
    final first = DateTime(
      range.start.year,
      range.start.month,
      range.start.day,
    );
    final afterLast = DateTime(
      range.end.year,
      range.end.month,
      range.end.day,
    ).add(const Duration(days: 1));
    return !date.isBefore(first) && date.isBefore(afterLast);
  }

  bool _matchesSearch(_WorkOrderRecord job, String query) {
    if (query.isEmpty) return true;
    final data = job.data();
    final values = _templateValues(data);
    final text = [
      job.id,
      data['title'],
      _customerName(data),
      _engineerName(data),
      data['machineSerialNumber'],
      data['serialNumber'],
      values['MachineSerialNumber'],
      _isInstallation(data) ? 'installation' : 'service call',
    ].whereType<Object>().join(' ').toLowerCase();
    return text.contains(query);
  }

  Future<void> _chooseDateRange() async {
    final today = DateTime.now();
    final selected = await showDateRangePicker(
      context: context,
      initialDateRange: _dateRange,
      firstDate: DateTime(2000),
      lastDate: DateTime(today.year + 10, 12, 31),
      helpText: 'Filter reports by date',
    );
    if (selected != null && mounted) {
      setState(() => _dateRange = selected);
    }
  }

  void _clearFilters() {
    setState(() {
      _search.clear();
      _typeFilter = 'All reports';
      _engineerFilter = '';
      _customerFilter = '';
      _dateRange = null;
    });
  }

  Future<void> _downloadReport(_WorkOrderRecord job) async {
    final data = job.data();
    final encoded = data['reportPdfBase64'] as String? ?? '';
    if (encoded.isEmpty) return;
    try {
      final type = _isInstallation(data) ? 'Installation' : 'ServiceCall';
      await _downloadPdf(context, encoded, '${type}_${job.id}');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Report PDF saved to Downloads.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('The report PDF could not be downloaded.'),
          ),
        );
      }
    }
  }

  String _dateLabel(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

  @override
  Widget build(BuildContext context) => StreamBuilder<List<_WorkOrderRecord>>(
    stream: _watchWorkOrders(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        final message = snapshot.error is FirebaseException
            ? firestoreActionError(
                snapshot.error as FirebaseException,
                'Loading field reports',
              )
            : 'Reports could not be loaded.';
        return Center(child: Text(message));
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }

      final allReports =
          snapshot.data!.where((job) {
            final data = job.data();
            return data['isDeleted'] != true && data['reportData'] is Map;
          }).toList()..sort((a, b) {
            final left = _reportDate(a.data());
            final right = _reportDate(b.data());
            if (left == null && right == null) return 0;
            if (left == null) return 1;
            if (right == null) return -1;
            return right.compareTo(left);
          });

      final engineers =
          allReports
              .map((job) => _engineerName(job.data()))
              .where((name) => name != 'Engineer not recorded')
              .toSet()
              .toList()
            ..sort();
      final customers =
          allReports
              .map((job) => _customerName(job.data()))
              .where((name) => name != 'Customer' && name.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
      final query = _search.text.trim().toLowerCase();
      final reports = allReports.where((job) {
        final data = job.data();
        final installation = _isInstallation(data);
        final typeMatches = switch (_typeFilter) {
          'Installations' => installation,
          'Service calls' => !installation,
          _ => true,
        };
        return typeMatches &&
            (_engineerFilter.isEmpty ||
                _engineerName(data) == _engineerFilter) &&
            (_customerFilter.isEmpty ||
                _customerName(data) == _customerFilter) &&
            _matchesDate(data) &&
            _matchesSearch(job, query);
      }).toList();

      final installations = allReports
          .where((job) => _isInstallation(job.data()))
          .length;
      final services = allReports.length - installations;
      final selectedEngineer = engineers.contains(_engineerFilter)
          ? _engineerFilter
          : '';
      final selectedCustomer = customers.contains(_customerFilter)
          ? _customerFilter
          : '';

      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 100),
        children: [
          Text(
            'Completed reports',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 4),
          const Text(
            'Browse installation and service reports, open the work order, or download its PDF.',
          ),
          const SizedBox(height: 12),
          _StatsStrip(
            onTap: (label) => setState(() {
              _typeFilter = switch (label) {
                'Installations' => 'Installations',
                'Service calls' => 'Service calls',
                _ => 'All reports',
              };
            }),
            values: [
              (
                'All reports',
                '${allReports.length}',
                Icons.description_outlined,
              ),
              (
                'Installations',
                '$installations',
                Icons.precision_manufacturing_outlined,
              ),
              ('Service calls', '$services', Icons.build_outlined),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Search customer, engineer, machine or report',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      onPressed: () {
                        _search.clear();
                        setState(() {});
                      },
                      icon: const Icon(Icons.close),
                    ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: ['All reports', 'Installations', 'Service calls']
                  .map(
                    (filter) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(filter),
                        selected: _typeFilter == filter,
                        onSelected: (_) => setState(() => _typeFilter = filter),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth >= 860
                  ? (constraints.maxWidth - 16) / 3
                  : constraints.maxWidth;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  SizedBox(
                    width: width,
                    child: DropdownButtonFormField<String>(
                      initialValue: selectedEngineer,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Engineer',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: '',
                          child: Text('All engineers'),
                        ),
                        ...engineers.map(
                          (name) => DropdownMenuItem(
                            value: name,
                            child: Text(name, overflow: TextOverflow.ellipsis),
                          ),
                        ),
                      ],
                      onChanged: (value) =>
                          setState(() => _engineerFilter = value ?? ''),
                    ),
                  ),
                  SizedBox(
                    width: width,
                    child: DropdownButtonFormField<String>(
                      initialValue: selectedCustomer,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Customer',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: '',
                          child: Text('All customers'),
                        ),
                        ...customers.map(
                          (name) => DropdownMenuItem(
                            value: name,
                            child: Text(name, overflow: TextOverflow.ellipsis),
                          ),
                        ),
                      ],
                      onChanged: (value) =>
                          setState(() => _customerFilter = value ?? ''),
                    ),
                  ),
                  SizedBox(
                    width: width,
                    child: OutlinedButton.icon(
                      onPressed: _chooseDateRange,
                      icon: const Icon(Icons.date_range_outlined),
                      label: Text(
                        _dateRange == null
                            ? 'Choose date range'
                            : '${_dateLabel(_dateRange!.start)} - ${_dateLabel(_dateRange!.end)}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: _clearFilters,
              icon: const Icon(Icons.filter_alt_off_outlined),
              label: const Text('Clear filters'),
            ),
          ),
          if (allReports.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 28),
              child: _EmptyWorkState(
                title: 'No completed reports yet',
                message: 'Submitted installation and service reports will appear here.',
              ),
            )
          else if (reports.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 28),
              child: _EmptyWorkState(
                title: 'No reports match these filters',
                message:
                    'Adjust the date range, engineer, customer, or search.',
              ),
            )
          else ...[
            Text(
              '${reports.length} report${reports.length == 1 ? '' : 's'}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            ...reports.map((job) {
              final data = job.data();
              final installation = _isInstallation(data);
              final type = installation ? 'Installation' : 'Service call';
              final serial =
                  data['machineSerialNumber'] as String? ??
                  data['serialNumber'] as String? ??
                  _templateValues(data)['MachineSerialNumber'] as String? ??
                  '';
              final pdfAvailable =
                  (data['reportPdfBase64'] as String? ?? '').isNotEmpty;
              final date = _reportDate(data);
              return Card(
                margin: const EdgeInsets.only(top: 8),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  onTap: () => widget.onOpenJob(job),
                  leading: CircleAvatar(
                    child: Icon(
                      installation
                          ? Icons.precision_manufacturing_outlined
                          : Icons.build_outlined,
                    ),
                  ),
                  title: Text(
                    '${_customerName(data)} · $type',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${data['title'] ?? 'Work order'}\nEngineer: ${_engineerName(data)} · ${date == null ? 'Date not recorded' : _formatTime(date)}${serial.isEmpty ? '' : '\nMachine serial: $serial'}',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  isThreeLine: serial.isNotEmpty,
                  trailing: IconButton(
                    tooltip: pdfAvailable
                        ? 'Download report PDF'
                        : 'PDF unavailable',
                    onPressed: pdfAvailable ? () => _downloadReport(job) : null,
                    icon: const Icon(Icons.download_outlined),
                  ),
                ),
              );
            }),
          ],
        ],
      );
    },
  );
}

String _fieldWorkMonthKey(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}';

String _fieldWorkMonthLabel(DateTime date) {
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
  return '${months[date.month - 1]} ${date.year}';
}

String _fieldWorkDateLabel(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

DateTime? _fieldWorkDate(Map<String, dynamic> job) {
  final report = job['reportData'] is Map
      ? Map<String, dynamic>.from(job['reportData'] as Map)
      : const <String, dynamic>{};
  final submitted = report['submittedAt'];
  final date =
      _timeValue(job['reportSubmittedAt']) ??
      (submitted is String ? DateTime.tryParse(submitted) : null);
  if (date != null) return date;
  final values = report['templateValues'] is Map
      ? Map<String, dynamic>.from(report['templateValues'] as Map)
      : const <String, dynamic>{};
  for (final value in [
    values['CompletedDate'],
    values['EquipmentInstalledDate'],
  ]) {
    if (value is! String) continue;
    final iso = DateTime.tryParse(value);
    if (iso != null) return iso;
    final match = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{2}|\d{4})$')
        .firstMatch(value.trim());
    if (match != null) {
      final yearValue = int.parse(match[3]!);
      return DateTime(
        yearValue < 100 ? 2000 + yearValue : yearValue,
        int.parse(match[2]!),
        int.parse(match[1]!),
      );
    }
  }
  return _timeValue(job['reportSubmittedAt']) ?? _timeValue(job['createdAt']);
}

bool _fieldWorkIsInstallation(Map<String, dynamic> job) {
  final report = job['reportData'] is Map
      ? Map<String, dynamic>.from(job['reportData'] as Map)
      : const <String, dynamic>{};
  return job['workType'] == 'installation' ||
      (report['templateId'] as String? ?? '').startsWith('installation');
}

List<String> _fieldWorkEngineerUids(Map<String, dynamic> job) {
  final assigned = job['assignedEngineerUids'];
  if (assigned is List) {
    final ids = assigned
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet();
    if (ids.isNotEmpty) return ids.toList();
  }
  final primary = '${job['assignedToUid'] ?? ''}'.trim();
  if (primary.isNotEmpty) return [primary];
  final reporter = '${job['reportSubmittedByUid'] ?? ''}'.trim();
  return reporter.isEmpty ? const [] : [reporter];
}

class _AdminEmployeeWorkView extends StatefulWidget {
  const _AdminEmployeeWorkView({
    required this.administratorUid,
    required this.onOpenJob,
  });

  final String administratorUid;
  final ValueChanged<_WorkOrderRecord> onOpenJob;

  @override
  State<_AdminEmployeeWorkView> createState() => _AdminEmployeeWorkViewState();
}

class _AdminEmployeeWorkViewState extends State<_AdminEmployeeWorkView> {
  final _search = TextEditingController();
  String _employeeUid = 'all';
  String _month = _fieldWorkMonthKey(DateTime.now());
  DateTimeRange? _range;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matchesDate(Map<String, dynamic> job) {
    final date = _fieldWorkDate(job);
    if (date == null) return false;
    if (_range case final range?) {
      final first = DateTime(
        range.start.year,
        range.start.month,
        range.start.day,
      );
      final afterLast = DateTime(
        range.end.year,
        range.end.month,
        range.end.day,
      ).add(const Duration(days: 1));
      return !date.isBefore(first) && date.isBefore(afterLast);
    }
    return _month == 'all' || _fieldWorkMonthKey(date) == _month;
  }

  Future<void> _chooseRange() async {
    final today = DateTime.now();
    final selected = await showDateRangePicker(
      context: context,
      initialDateRange: _range,
      firstDate: DateTime(2000),
      lastDate: DateTime(today.year + 10, 12, 31),
      helpText: 'Filter employee work by date',
    );
    if (selected != null) setState(() => _range = selected);
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<_EmployeeOption>>(
    stream: const PrimaryDataStore()
        .watchQuery(
          collectionPath: 'users',
          filters: const [
            {'field': 'role', 'operator': '==', 'value': 'employee'},
          ],
          limit: 500,
        )
        .map((rows) => rows.map(_EmployeeOption.fromPrimaryRow).toList()),
    builder: (context, peopleSnapshot) {
      if (peopleSnapshot.hasError) {
        return const Center(
          child: Text('Employee accounts could not be loaded.'),
        );
      }
      if (!peopleSnapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final people = peopleSnapshot.data!;
      final names = {
        for (final person in people)
          person.id:
              '${person.data()['fullName'] ?? person.data()['username'] ?? 'Employee'}',
      };
      return StreamBuilder<List<_WorkOrderRecord>>(
        stream: _watchWorkOrders(),
        builder: (context, jobsSnapshot) {
          if (jobsSnapshot.hasError) {
            return Center(
              child: Text(
                jobsSnapshot.error is FirebaseException
                    ? firestoreActionError(
                        jobsSnapshot.error! as FirebaseException,
                        'Loading employee work history',
                      )
                    : 'Employee work history could not be loaded.',
              ),
            );
          }
          if (!jobsSnapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final completed = jobsSnapshot.data!.where((job) {
            final data = job.data();
            return data['isDeleted'] != true &&
                data['status'] == 'completed' &&
                data['reportData'] is Map &&
                _fieldWorkEngineerUids(data).isNotEmpty;
          }).toList();
          final periodJobs = completed
              .where((job) => _matchesDate(job.data()))
              .toList();
          final allEngineerIds =
              <String>{
                ...names.keys,
                for (final job in completed)
                  ..._fieldWorkEngineerUids(job.data()),
              }.toList()..sort(
                (a, b) => (names[a] ?? a).toLowerCase().compareTo(
                  (names[b] ?? b).toLowerCase(),
                ),
              );
          final selectedUid = allEngineerIds.contains(_employeeUid)
              ? _employeeUid
              : 'all';
          final query = _search.text.trim().toLowerCase();
          final filteredEmployees = allEngineerIds.where((uid) {
            if (selectedUid != 'all' && uid != selectedUid) return false;
            final name =
                names[uid] ??
                'Former employee ${uid.substring(0, math.min(6, uid.length))}';
            if (query.isEmpty) return true;
            final employeeJobs = periodJobs.where(
              (job) => _fieldWorkEngineerUids(job.data()).contains(uid),
            );
            return name.toLowerCase().contains(query) ||
                employeeJobs.any((job) {
                  final data = job.data();
                  return [
                    data['title'],
                    data['customerName'],
                    data['machineModel'],
                    data['machineSerialNumber'],
                  ].whereType<Object>().join(' ').toLowerCase().contains(query);
                });
          }).toList();
          final visibleJobs =
              periodJobs.where((job) {
                if (selectedUid != 'all' &&
                    !_fieldWorkEngineerUids(job.data()).contains(selectedUid)) {
                  return false;
                }
                if (query.isEmpty) return true;
                final data = job.data();
                return [
                          data['title'],
                          data['customerName'],
                          data['machineModel'],
                          data['machineSerialNumber'],
                        ]
                        .whereType<Object>()
                        .join(' ')
                        .toLowerCase()
                        .contains(query) ||
                    _fieldWorkEngineerUids(data).any(
                      (uid) => (names[uid] ?? '').toLowerCase().contains(query),
                    );
              }).toList()..sort(
                (a, b) => (_fieldWorkDate(b.data()) ?? DateTime(1970))
                    .compareTo(_fieldWorkDate(a.data()) ?? DateTime(1970)),
              );
          final serviceCount = visibleJobs
              .where((job) => !_fieldWorkIsInstallation(job.data()))
              .length;
          final installationCount = visibleJobs
              .where((job) => _fieldWorkIsInstallation(job.data()))
              .length;
          final activeEmployees = visibleJobs
              .expand((job) => _fieldWorkEngineerUids(job.data()))
              .toSet()
              .length;
          final months = [
            for (var offset = 0; offset < 12; offset++)
              DateTime(DateTime.now().year, DateTime.now().month - offset),
          ];
          final monthOptions = [
            const DropdownMenuItem(value: 'all', child: Text('All dates')),
            ...months.map(
              (month) => DropdownMenuItem(
                value: _fieldWorkMonthKey(month),
                child: Text(_fieldWorkMonthLabel(month)),
              ),
            ),
          ];
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 100),
            children: [
              Text(
                'Employee work history',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 4),
              const Text(
                'Completed service calls and installations, grouped by employee and sorted by work date.',
              ),
              const SizedBox(height: 12),
              _StatsStrip(
                onTap: (_) {},
                values: [
                  ('Completed work', '${visibleJobs.length}', Icons.task_alt),
                  ('Service calls', '$serviceCount', Icons.build_outlined),
                  ('Installations', '$installationCount', Icons.print_outlined),
                  (
                    'Employees with work',
                    '$activeEmployees',
                    Icons.people_outline,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  SizedBox(
                    width: 220,
                    child: DropdownButtonFormField<String>(
                      value: selectedUid,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Employee',
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: 'all',
                          child: Text('All employees'),
                        ),
                        ...allEngineerIds.map(
                          (uid) => DropdownMenuItem(
                            value: uid,
                            child: Text(
                              names[uid] ??
                                  'Former employee ${uid.substring(0, math.min(6, uid.length))}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (value) =>
                          setState(() => _employeeUid = value ?? 'all'),
                    ),
                  ),
                  SizedBox(
                    width: 190,
                    child: DropdownButtonFormField<String>(
                      value: _month,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Work month',
                        border: OutlineInputBorder(),
                      ),
                      items: monthOptions,
                      onChanged: (value) => setState(() {
                        _month = value ?? 'all';
                        _range = null;
                      }),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _chooseRange,
                    icon: const Icon(Icons.date_range_outlined),
                    label: Text(
                      _range == null
                          ? 'Choose date range'
                          : '${_fieldWorkDateLabel(_range!.start)} – ${_fieldWorkDateLabel(_range!.end)}',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Search employee, customer, machine or work order',
                  prefixIcon: const Icon(Icons.search),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              if (visibleJobs.isNotEmpty) ...[
                const SizedBox(height: 12),
                _EmployeeWorkDateChart(jobs: visibleJobs),
              ],
              if (visibleJobs.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 30),
                  child: _EmptyWorkState(
                    title: 'No completed work in this period',
                    message: 'Choose another month or date range to see employee service calls and installations.',
                  ),
                )
              else
                for (final uid in filteredEmployees)
                  Builder(
                    builder: (context) {
                      final employeeJobs =
                          visibleJobs
                              .where(
                                (job) =>
                                    _fieldWorkEngineerUids(job.data())
                                        .contains(uid),
                              )
                              .toList()
                            ..sort(
                              (a, b) =>
                                  (_fieldWorkDate(b.data()) ?? DateTime(1970))
                                      .compareTo(
                                        _fieldWorkDate(a.data()) ??
                                            DateTime(1970),
                                      ),
                            );
                      if (employeeJobs.isEmpty) return const SizedBox.shrink();
                      final name =
                          names[uid] ??
                          'Former employee ${uid.substring(0, math.min(6, uid.length))}';
                      final services = employeeJobs
                          .where((job) => !_fieldWorkIsInstallation(job.data()))
                          .length;
                      final installations = employeeJobs.length - services;
                      return Card(
                        margin: const EdgeInsets.only(top: 10),
                        child: ExpansionTile(
                          initiallyExpanded: selectedUid != 'all',
                          title: Text(name),
                          subtitle: Text(
                            '${employeeJobs.length} completed · $services service calls · $installations installations',
                          ),
                          children: employeeJobs.map((job) {
                            final data = job.data();
                            final date = _fieldWorkDate(data);
                            final installation = _fieldWorkIsInstallation(data);
                            final serial =
                                '${data['machineSerialNumber'] ?? data['serialNumber'] ?? ''}'
                                    .trim();
                            return ListTile(
                              onTap: () => widget.onOpenJob(job),
                              leading: Icon(
                                installation
                                    ? Icons.print_outlined
                                    : Icons.build_outlined,
                              ),
                              title: Text(
                                '${data['customerName'] ?? 'Customer'} · ${installation ? 'Installation' : 'Service call'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${data['title'] ?? 'Work order'} · ${date == null ? 'Date not recorded' : _formatTime(date)}${serial.isEmpty ? '' : ' · S/N $serial'}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: const Icon(Icons.chevron_right),
                            );
                          }).toList(),
                        ),
                      );
                    },
                  ),
            ],
          );
        },
      );
    },
  );
}

class _EmployeeWorkDateChart extends StatelessWidget {
  const _EmployeeWorkDateChart({required this.jobs});

  final List<_WorkOrderRecord> jobs;

  @override
  Widget build(BuildContext context) {
    final daily = <String, ({int service, int installation, DateTime date})>{};
    for (final job in jobs) {
      final date = _fieldWorkDate(job.data());
      if (date == null) continue;
      final key =
          '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
      final current = daily[key] ?? (service: 0, installation: 0, date: date);
      daily[key] = _fieldWorkIsInstallation(job.data())
          ? (
              service: current.service,
              installation: current.installation + 1,
              date: date,
            )
          : (
              service: current.service + 1,
              installation: current.installation,
              date: date,
            );
    }
    final days = daily.values.toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    final peak = days.fold<int>(
      1,
      (value, day) => math.max(value, day.service + day.installation),
    );
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Completed work by date',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            const Text(
              'Daily service calls and installations for the selected employee and period.',
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _ChartLegend(color: colors.primary, label: 'Service calls'),
                const SizedBox(width: 18),
                _ChartLegend(color: colors.tertiary, label: 'Installations'),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 144,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final day in days)
                      SizedBox(
                        width: 46,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Text(
                                '${day.service + day.installation}',
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                              const SizedBox(height: 4),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(4),
                                child: SizedBox(
                                  height: math.max(
                                    4,
                                    96 *
                                        (day.service + day.installation) /
                                        peak,
                                  ),
                                  width: 28,
                                  child: Column(
                                    children: [
                                      if (day.installation > 0)
                                        Container(
                                          height: 96 * day.installation / peak,
                                          color: colors.tertiary,
                                        ),
                                      if (day.service > 0)
                                        Container(
                                          height: 96 * day.service / peak,
                                          color: colors.primary,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                '${day.date.day}/${day.date.month}',
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChartLegend extends StatelessWidget {
  const _ChartLegend({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      const SizedBox(width: 6),
      Text(label, style: Theme.of(context).textTheme.labelMedium),
    ],
  );
}

class _CreateFieldJobDialog extends StatefulWidget {
  const _CreateFieldJobDialog({required this.administratorUid});
  final String administratorUid;

  @override
  State<_CreateFieldJobDialog> createState() => _CreateFieldJobDialogState();
}

class _CreateFieldJobDialogState extends State<_CreateFieldJobDialog> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _customer = TextEditingController();
  final _contactPerson = TextEditingController();
  final _location = TextEditingController();
  final _model = TextEditingController();
  final _serial = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _address = TextEditingController();
  final _distance = TextEditingController(text: '0');
  final _tatHours = TextEditingController(text: '4');
  final _description = TextEditingController();
  String _workType = 'service';
  String _serviceMode = 'auto';
  bool _saving = false;
  List<_EmployeeOption> _engineers = [];
  final Set<String> _selected = {};

  @override
  void initState() {
    super.initState();
    _loadEngineers();
  }

  Future<void> _loadEngineers() async {
    try {
      final rows = await const PrimaryDataStore().query(
        collectionPath: 'users',
        filters: const [
          {'field': 'role', 'operator': '==', 'value': 'employee'},
          {'field': 'accountStatus', 'operator': '==', 'value': 'active'},
        ],
        limit: 500,
      );
      if (mounted)
        setState(
          () => _engineers = rows
              .map(_EmployeeOption.fromPrimaryRow)
              .where((doc) => currentEmployee(doc.data()))
              .toList(),
        );
    } catch (_) {
      if (mounted) setState(() => _engineers = []);
    }
  }

  Future<List<String>> _autoAssign(double distanceKm) async {
    final settingsRecord = await const PrimaryDataStore().getDocument(
      'appSettings/fieldOperations',
    );
    final settings = Map<String, dynamic>.from(
      (settingsRecord['data'] as Map?) ?? const {},
    );
    if (settings['autoAssignEnabled'] != true ||
        distanceKm > _jaipurAutoAssignLimitKm ||
        _engineers.isEmpty) {
      return const [];
    }
    final onApprovedLeave = await _primaryUsersOnApprovedLeave(DateTime.now());
    final eligibleEngineers = _engineers
        .where(
          (engineer) =>
              currentEmployee(engineer.data()) &&
              !onApprovedLeave.contains(engineer.id),
        )
        .toList();
    if (eligibleEngineers.isEmpty) return const [];
    final jobs = await const PrimaryDataStore().query(
      collectionPath: 'serviceCalls',
      limit: 500,
    );
    final loads = <String, int>{
      for (final engineer in eligibleEngineers) engineer.id: 0,
    };
    for (final job in jobs) {
      final data = Map<String, dynamic>.from((job['data'] as Map?) ?? const {});
      if (data['isDeleted'] == true || _closed(data['status'])) {
        continue;
      }
      final assigned = data['assignedEngineerUids'];
      final uids = assigned is List
          ? assigned.whereType<String>().toList()
          : [data['assignedToUid']].whereType<String>().toList();
      for (final uid in uids) {
        if (loads.containsKey(uid)) loads[uid] = loads[uid]! + 1;
      }
    }
    final available = eligibleEngineers
      ..sort((a, b) => (loads[a.id] ?? 0).compareTo(loads[b.id] ?? 0));
    return available.isEmpty ? const [] : [available.first.id];
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final distanceKm = double.parse(_distance.text.trim());
    final tat = int.parse(_tatHours.text.trim());
    final ref = FirebaseFirestore.instance.collection('serviceCalls').doc();
    final now = DateTime.now();
    try {
      final customerId = await upsertCustomerRecord(
        database: FirebaseFirestore.instance,
        administratorUid: widget.administratorUid,
        matchOrganizationSite: true,
        customer: {
          'name': _customer.text.trim(),
          'contactPerson': _contactPerson.text.trim(),
          'phone': _phone.text.trim(),
          'email': _email.text.trim(),
          'siteAddress': _address.text.trim(),
        },
      );
      var assigned = _selected.toList();
      if (assigned.isEmpty) {
        try {
          assigned = await _autoAssign(distanceKm);
        } catch (_) {
          // Keep the job safely unassigned when an availability lookup fails.
          assigned = [];
        }
      }
      final serial = _serial.text.trim();
      final machine = serial.isEmpty && _model.text.trim().isEmpty
          ? null
          : await registerMachine(
              database: ref.firestore,
              customerId: customerId,
              administratorUid: widget.administratorUid,
              preferredId: 'work_${ref.id}',
              details: {
                'customerName': _customer.text.trim(),
                'siteAddress': _address.text.trim(),
                'location': _location.text.trim(),
                'model': _model.text.trim(),
                'serialNumber': serial,
                if (_serviceMode != 'auto') 'serviceMode': _serviceMode,
              },
            );
      if (machine != null && assigned.isNotEmpty) {
        await machine.update({
          'historyReaderUids': FieldValue.arrayUnion(assigned),
        });
      }
      await const PrimaryDataStore().commitAdminChanges([
        {
          'path': ref.path,
          'operation': 'set',
          'merge': false,
          'data': {
            'workType': _workType,
            'source': 'admin',
            'isDeleted': false,
            'title': _title.text.trim(),
            'customerName': _customer.text.trim(),
            'customerId': customerId,
            'contactPerson': _contactPerson.text.trim(),
            'location': _location.text.trim(),
            'machineModel': _model.text.trim(),
            'machineSerialNumber': serial,
            if (_serviceMode != 'auto') 'serviceMode': _serviceMode,
            if (machine != null) ...{
              'machineId': machine.id,
              'machineRegistrySynced': true,
            },
            'customerPhone': _phone.text.trim(),
            'customerEmail': _email.text.trim(),
            'address': _address.text.trim(),
            'description': _description.text.trim(),
            'distanceFromJaipurKm': distanceKm,
            'tatHours': tat,
            'createdAt': now,
            'dueAt': now.add(Duration(hours: tat)),
            'createdByUid': widget.administratorUid,
            'assignedEngineerUids': assigned,
            'assignedToUid': assigned.isEmpty ? '' : assigned.first,
            'assignedByUid': assigned.isEmpty ? '' : widget.administratorUid,
            'assignedAt': assigned.isEmpty ? null : now,
            'assignmentHistory': assigned.isEmpty
                ? <Map<String, dynamic>>[]
                : <Map<String, dynamic>>[
                    {
                      'engineerUids': assigned,
                      'assignedByUid': widget.administratorUid,
                      'assignedAt': now,
                      'source': 'admin_create',
                    },
                  ],
            'status': assigned.isEmpty ? 'unassigned' : 'assigned',
            'statusUpdatedAt': now,
            'updatedAt': now,
            'holdReason': '',
          },
        },
      ]);
      if (mounted) Navigator.pop(context);
    } on FirebaseException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              firestoreActionError(error, 'Creating the work order'),
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not create the work order: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _customer.dispose();
    _contactPerson.dispose();
    _location.dispose();
    _model.dispose();
    _serial.dispose();
    _phone.dispose();
    _email.dispose();
    _address.dispose();
    _distance.dispose();
    _tatHours.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Create field work'),
    content: SizedBox(
      width: 560,
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                value: _workType,
                decoration: const InputDecoration(labelText: 'Work type'),
                items: const [
                  DropdownMenuItem(
                    value: 'service',
                    child: Text('Service call'),
                  ),
                  DropdownMenuItem(
                    value: 'installation',
                    child: Text('Installation'),
                  ),
                ],
                onChanged: (value) =>
                    setState(() => _workType = value ?? 'service'),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: _serviceMode,
                decoration: const InputDecoration(
                  labelText: 'Machine service arrangement',
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'auto',
                    child: Text('Use existing machine setting'),
                  ),
                  DropdownMenuItem(value: 'amc', child: Text('AMC')),
                  DropdownMenuItem(value: 'on_call', child: Text('On-call')),
                ],
                onChanged: (value) =>
                    setState(() => _serviceMode = value ?? 'auto'),
              ),
              const SizedBox(height: 8),
              _field(_title, 'Work order title'),
              _field(_customer, 'Organization name'),
              _field(_contactPerson, 'Contact person', required: false),
              _field(_phone, 'Contact number', required: false),
              _field(_email, 'Customer email', required: false),
              _field(_address, 'Organization address'),
              _field(_location, 'Location', required: false),
              _field(_model, 'Machine model', required: false),
              _field(_serial, 'Machine serial number', required: false),
              Row(
                children: [
                  Expanded(
                    child: _field(
                      _distance,
                      'Distance from Jaipur (km)',
                      numeric: true,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _field(
                      _tatHours,
                      'Turnaround time (hours)',
                      numeric: true,
                    ),
                  ),
                ],
              ),
              _field(_description, 'Issue / installation scope', maxLines: 3),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Assign engineers (choose more than one when needed)',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (_engineers.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('No active employees were available to assign.'),
                )
              else
                ..._engineers.map((engineer) {
                  final profile = engineer.data();
                  return CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: _selected.contains(engineer.id),
                    title: Text(profile['fullName'] as String? ?? 'Engineer'),
                    subtitle: Text(profile['employeeId'] as String? ?? ''),
                    onChanged: (selected) => setState(() {
                      if (selected == true) {
                        _selected.add(engineer.id);
                      } else {
                        _selected.remove(engineer.id);
                      }
                    }),
                  );
                }),
              const _InfoNote(
                text: 'When automatic assignment is on and no engineer is selected, a nearby call goes to the engineer with the lightest open workload. Calls over 80 km stay unassigned for Admin review.',
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton.icon(
        onPressed: _saving ? null : _save,
        icon: _saving
            ? const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.save_outlined),
        label: const Text('Create work order'),
      ),
    ],
  );
}

Widget _field(
  TextEditingController controller,
  String label, {
  bool required = true,
  bool numeric = false,
  int maxLines = 1,
}) => Padding(
  padding: const EdgeInsets.only(top: 8),
  child: TextFormField(
    controller: controller,
    keyboardType: numeric
        ? const TextInputType.numberWithOptions(decimal: true)
        : TextInputType.text,
    maxLines: maxLines,
    decoration: InputDecoration(labelText: label),
    validator: (value) {
      final text = value?.trim() ?? '';
      if (required && text.isEmpty) return 'Required';
      if (numeric && text.isNotEmpty && double.tryParse(text) == null)
        return 'Enter a number';
      if (numeric &&
          label.contains('hours') &&
          (int.tryParse(text) == null ||
              int.parse(text) < 1 ||
              int.parse(text) > 720))
        return 'Use 1–720 hours';
      if (numeric &&
          label.contains('km') &&
          double.tryParse(text) != null &&
          double.parse(text) < 0)
        return 'Cannot be negative';
      return null;
    },
  ),
);

class _AdminJobDetailsSheet extends StatefulWidget {
  const _AdminJobDetailsSheet({
    required this.jobId,
    required this.jobRef,
    required this.job,
    required this.administratorUid,
  });
  final String jobId;
  final DocumentReference<Map<String, dynamic>> jobRef;
  final Map<String, dynamic> job;
  final String administratorUid;

  @override
  State<_AdminJobDetailsSheet> createState() => _AdminJobDetailsSheetState();
}

class _AdminJobDetailsSheetState extends State<_AdminJobDetailsSheet> {
  Set<String> _selected = {};
  List<_EmployeeOption> _engineers = [];
  final List<Map<String, dynamic>> _assignmentHistory = [];
  late final TextEditingController _tatHours = TextEditingController(
    text: '${widget.job['tatHours'] ?? 4}',
  );
  late final TextEditingController _distanceKm = TextEditingController(
    text: '${widget.job['distanceFromJaipurKm'] ?? ''}',
  );
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _selected = engineeringAssignees(widget.job);
    final history = widget.job['assignmentHistory'];
    if (history is List) {
      _assignmentHistory.addAll(
        history.whereType<Map>().map(
          (entry) => Map<String, dynamic>.from(entry),
        ),
      );
    }
    _load();
  }

  String _engineerName(String uid) {
    for (final engineer in _engineers) {
      if (engineer.id == uid) {
        return engineer.data()['fullName'] as String? ?? uid;
      }
    }
    return uid;
  }

  Future<void> _load() async {
    final rows = await const PrimaryDataStore().query(
      collectionPath: 'users',
      filters: const [
        {'field': 'role', 'operator': '==', 'value': 'employee'},
        {'field': 'accountStatus', 'operator': '==', 'value': 'active'},
      ],
      limit: 500,
    );
    if (mounted) {
      setState(
        () => _engineers = rows
            .map(_EmployeeOption.fromPrimaryRow)
            .where((engineer) => currentEmployee(engineer.data()))
            .toList(),
      );
    }
  }

  Future<void> _assign() async {
    if (_saving || _selected.isEmpty) return;
    setState(() => _saving = true);
    try {
      final prior = engineeringAssignees(widget.job);
      final newEngineers = _selected.difference(prior);
      if (newEngineers.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('These engineers are already assigned.'),
            ),
          );
        }
        return;
      }
      final result = await callFsmBackend('updateWorkOrder', {
        'workOrderId': widget.jobId,
        'updates': {
          'addEngineerUids': newEngineers.toList(),
          'assignmentSource': 'admin_assignment',
        },
      });
      final added = result['addedCount'] as int? ?? newEngineers.length;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              added == 0
                  ? 'These engineers are already assigned.'
                  : 'Work order assigned to $added engineer(s).',
            ),
          ),
        );
        Navigator.of(context).pop();
      }
    } on StateError catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
    } on FirebaseException catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              firestoreActionError(error, 'Updating engineer assignments'),
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveTiming() async {
    final hours = int.tryParse(_tatHours.text.trim());
    final distance = double.tryParse(_distanceKm.text.trim());
    if (hours == null ||
        hours < 1 ||
        hours > 720 ||
        distance == null ||
        distance < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a valid turnaround time and distance.'),
        ),
      );
      return;
    }
    try {
      await callFsmBackend('updateWorkOrder', {
        'workOrderId': widget.jobId,
        'updates': {'tatHours': hours, 'distanceFromJaipurKm': distance},
      });
      String message = 'Turnaround time and Jaipur distance saved.';
      if (distance <= _jaipurAutoAssignLimitKm &&
          _selected.isEmpty &&
          (widget.job['status'] == 'unassigned' ||
              widget.job['status'] == null)) {
        try {
          final settingsRecord = await const PrimaryDataStore().getDocument(
            'appSettings/fieldOperations',
          );
          final settings = Map<String, dynamic>.from(
            (settingsRecord['data'] as Map?) ?? const {},
          );
          if (settings['autoAssignEnabled'] == true) {
            final engineers = _engineers;
            final onApprovedLeave = await _primaryUsersOnApprovedLeave(
              DateTime.now(),
            );
            final eligibleEngineers = engineers
                .where(
                  (engineer) =>
                      currentEmployee(engineer.data()) &&
                      !onApprovedLeave.contains(engineer.id),
                )
                .toList();
            final allJobs = await const PrimaryDataStore().query(
              collectionPath: 'serviceCalls',
              limit: 500,
            );
            final loads = <String, int>{
              for (final engineer in eligibleEngineers) engineer.id: 0,
            };
            for (final call in allJobs) {
              final data = Map<String, dynamic>.from(
                (call['data'] as Map?) ?? const {},
              );
              if (data['isDeleted'] == true || _closed(data['status'])) {
                continue;
              }
              final ids = data['assignedEngineerUids'];
              final assigned = ids is List
                  ? ids.whereType<String>()
                  : [data['assignedToUid']].whereType<String>();
              for (final uid in assigned) {
                if (loads.containsKey(uid)) loads[uid] = loads[uid]! + 1;
              }
            }
            final ordered = eligibleEngineers
              ..sort((a, b) => (loads[a.id] ?? 0).compareTo(loads[b.id] ?? 0));
            if (ordered.isNotEmpty) {
              final engineer = ordered.first;
              await callFsmBackend('updateWorkOrder', {
                'workOrderId': widget.jobId,
                'updates': {
                  'addEngineerUids': [engineer.id],
                  'assignmentSource': 'auto_assignment',
                  'requireUnassigned': true,
                },
              });
              final assignmentRecord = <String, dynamic>{
                'engineerUids': [engineer.id],
                'assignedByUid': widget.administratorUid,
                'source': 'auto_assignment',
              };
              if (mounted) {
                setState(() {
                  _selected = {engineer.id};
                  _assignmentHistory.add(assignmentRecord);
                });
              }
              message =
                  'TAT saved and automatically assigned to ${engineer.data()['fullName'] ?? 'an engineer'}.';
            }
          }
        } catch (_) {
          message = 'TAT saved. Automatic assignment failed; assign an engineer manually.';
        }
      }
      if (distance > _jaipurAutoAssignLimitKm) {
        message = 'TAT saved. Calls above 80 km remain in the Admin queue for manual assignment.';
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    } on FirebaseException catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              firestoreActionError(error, 'Saving turnaround time'),
            ),
          ),
        );
    }
  }

  @override
  void dispose() {
    _tatHours.dispose();
    _distanceKm.dispose();
    super.dispose();
  }

  Future<void> _closeJob(String status) async {
    try {
      if (status == 'closed' &&
          !adminCanCloseWorkOrder(Map<String, Object?>.from(widget.job))) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'This work order cannot be completed until the Engineer submits a report PDF.',
              ),
            ),
          );
        }
        return;
      }
      await callFsmBackend('updateWorkOrder', {
        'workOrderId': widget.jobId,
        'updates': {'status': status},
      });
      if (mounted) Navigator.pop(context);
    } on FirebaseException catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              firestoreActionError(error, 'Updating this work order'),
            ),
          ),
        );
    }
  }

  Future<void> _moveToTrash() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Move work order to Trash?'),
        content: const Text(
          'The work order will leave active Field Work lists. It can be restored for 60 days, then it is permanently removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep work order'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Move to Trash'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final type = widget.job['workType'] == 'installation'
          ? 'installation'
          : 'service_call';
      await TrashArchiveService.moveToTrash(
        sourceCollection: 'serviceCalls',
        sourceId: widget.jobId,
        itemType: type,
        displayName: widget.job['title'] as String? ?? 'Work order',
        displayDetails:
            '${widget.job['customerName'] ?? 'Customer'} · ${_statusLabel(widget.job['status'] as String? ?? 'unassigned')}',
        administratorUid: widget.administratorUid,
      );
      if (mounted) Navigator.pop(context);
    } on StateError catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('${error.message}')));
      }
    } on FirebaseException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Could not move this work order to Trash: ${error.message ?? error.code}',
            ),
          ),
        );
      }
    }
  }

  Future<void> _downloadReport() async {
    final encoded = widget.job['reportPdfBase64'] as String?;
    if (encoded == null || encoded.isEmpty) return;
    try {
      await _downloadPdf(context, encoded, 'FieldReport_${widget.jobId}');
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('The report PDF could not be downloaded.'),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final assigned = _selected
        .map(
          (uid) =>
              _engineers
                  .where((item) => item.id == uid)
                  .map((item) => item.data()['fullName'] ?? uid)
                  .firstOrNull ??
              uid,
        )
        .join(', ');
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          8,
          18,
          MediaQuery.viewInsetsOf(context).bottom + 24,
        ),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .82,
          child: ListView(
            children: [
              Text(
                widget.job['title'] as String? ?? 'Work order',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              _DetailLine(
                'Type',
                _workTypeLabel(widget.job['workType'] as String? ?? 'service'),
              ),
              _DetailLine(
                'Status',
                _statusLabel(widget.job['status'] as String? ?? 'unassigned'),
              ),
              _DetailLine(
                'Customer',
                widget.job['customerName'] as String? ?? '—',
              ),
              _DetailLine('Address', widget.job['address'] as String? ?? '—'),
              if ((widget.job['contactPerson'] as String? ?? '').isNotEmpty)
                _DetailLine(
                  'Contact person',
                  widget.job['contactPerson'] as String,
                ),
              if ((widget.job['location'] as String? ?? '').isNotEmpty)
                _DetailLine('Location', widget.job['location'] as String),
              if ((widget.job['machineModel'] as String? ?? '').isNotEmpty)
                _DetailLine(
                  'Machine model',
                  widget.job['machineModel'] as String,
                ),
              if ((widget.job['machineSerialNumber'] as String? ?? '')
                  .isNotEmpty)
                _DetailLine(
                  'Machine serial number',
                  widget.job['machineSerialNumber'] as String,
                ),
              if (widget.job['machineRegistrySynced'] == true)
                OutlinedButton.icon(
                  onPressed: () => showMachineHistory(
                    context,
                    machineId: widget.job['machineId'] as String,
                    details: widget.job,
                  ),
                  icon: const Icon(Icons.history),
                  label: const Text('Machine history'),
                ),
              _DetailLine(
                'Distance from Jaipur',
                widget.job['distanceFromJaipurKm'] == null
                    ? 'Needs Admin review'
                    : '${widget.job['distanceFromJaipurKm']} km',
              ),
              _DetailLine(
                'TAT / due',
                '${widget.job['tatHours'] ?? '—'} hours · ${_formatTime(widget.job['dueAt'])}',
              ),
              if ((widget.job['customerPhone'] as String? ?? '').isNotEmpty)
                _DetailLine('Phone', widget.job['customerPhone'] as String),
              if ((widget.job['description'] as String? ?? '').isNotEmpty)
                _DetailLine('Scope', widget.job['description'] as String),
              if ((widget.job['holdReason'] as String? ?? '').isNotEmpty)
                _DetailLine('Hold remark', widget.job['holdReason'] as String),
              if ((widget.job['engineerNotes'] as String? ?? '').isNotEmpty)
                _DetailLine(
                  'Engineer note',
                  widget.job['engineerNotes'] as String,
                ),
              if (assigned.isNotEmpty) _DetailLine('Assigned', assigned),
              const SizedBox(height: 8),
              Text(
                'Admin service settings',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final fieldWidth = constraints.maxWidth < 460
                      ? constraints.maxWidth
                      : (constraints.maxWidth - 12) / 2;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      SizedBox(
                        width: fieldWidth,
                        child: TextField(
                          controller: _tatHours,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'TAT hours',
                          ),
                        ),
                      ),
                      SizedBox(
                        width: fieldWidth,
                        child: TextField(
                          controller: _distanceKm,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Distance from Jaipur (km)',
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _saveTiming,
                icon: const Icon(Icons.schedule),
                label: const Text('Save TAT and distance'),
              ),
              if (widget.job['reportData'] is Map) ...[
                const Divider(height: 28),
                Text(
                  'Completed report',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                ..._fieldReportSummary(
                  Map<String, dynamic>.from(widget.job['reportData'] as Map),
                ).map((line) => _DetailLine(line.$1, line.$2)),
              ],
              if ((widget.job['reportPdfBase64'] as String? ?? '').isNotEmpty)
                OutlinedButton.icon(
                  onPressed: _downloadReport,
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Download completed PDF'),
                ),
              const Divider(height: 28),
              Text(
                'Assign engineers',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              if (_assignmentHistory.isNotEmpty) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Assignment history',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                ..._assignmentHistory.reversed.map((record) {
                  final uids = record['engineerUids'];
                  final names = uids is List
                      ? uids.whereType<String>().map(_engineerName).join(', ')
                      : '';
                  final label = names.isEmpty ? 'Unassigned' : names;
                  final source = record['source'] == 'auto_assignment'
                      ? 'Automatic assignment'
                      : record['source'] == 'admin_create'
                      ? 'Assigned when created'
                      : 'Admin assignment';
                  return _DetailLine(
                    source,
                    '$label · ${_formatTime(record['assignedAt'])}',
                  );
                }),
                const SizedBox(height: 8),
              ],
              ..._engineers.map((engineer) {
                final profile = engineer.data();
                return CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _selected.contains(engineer.id),
                  title: Text(profile['fullName'] as String? ?? 'Employee'),
                  subtitle: Text(profile['employeeId'] as String? ?? ''),
                  onChanged:
                      _saving ||
                          engineeringAssignees(widget.job).contains(engineer.id)
                      ? null
                      : (value) => setState(() {
                          if (value == true)
                            _selected.add(engineer.id);
                          else
                            _selected.remove(engineer.id);
                        }),
                );
              }),
              FilledButton.icon(
                onPressed: _saving ? null : _assign,
                icon: const Icon(Icons.group_add_outlined),
                label: const Text('Save assignment'),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (!_closed(widget.job['status']))
                    OutlinedButton.icon(
                      onPressed: () => _closeJob('closed'),
                      icon: const Icon(Icons.task_alt),
                      label: const Text('Close reported work order'),
                    ),
                  if (widget.job['status'] == 'closed' ||
                      widget.job['status'] == 'cancelled')
                    OutlinedButton.icon(
                      onPressed: () => _closeJob('assigned'),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Reopen'),
                    ),
                  OutlinedButton.icon(
                    onPressed: _saving ? null : _moveToTrash,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Move to Trash'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AdminJobCard extends StatelessWidget {
  const _AdminJobCard({
    required this.job,
    required this.onTap,
    required this.onMoveToTrash,
  });
  final _WorkOrderRecord job;
  final VoidCallback onTap;
  final VoidCallback onMoveToTrash;

  @override
  Widget build(BuildContext context) {
    final data = job.data();
    final due = _timeValue(data['dueAt']);
    final overdue =
        due != null && due.isBefore(DateTime.now()) && !_closed(data['status']);
    return Card(
      margin: const EdgeInsets.only(top: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    data['workType'] == 'installation'
                        ? Icons.settings_input_component_outlined
                        : Icons.build_circle_outlined,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      data['title'] as String? ?? 'Work order',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  _StatusChip(
                    text: _statusLabel(
                      data['status'] as String? ?? 'unassigned',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${data['customerName'] ?? 'Customer'} · ${_workTypeLabel(data['workType'] as String? ?? 'service')}',
              ),
              if ((data['address'] as String? ?? '').isNotEmpty)
                Text(
                  data['address'] as String,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    overdue ? Icons.error_outline : Icons.schedule,
                    size: 16,
                    color: overdue ? Theme.of(context).colorScheme.error : null,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '${overdue ? 'OVERDUE · ' : ''}Due ${_formatTime(data['dueAt'])}',
                    style: TextStyle(
                      color: overdue
                          ? Theme.of(context).colorScheme.error
                          : null,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${data['distanceFromJaipurKm'] ?? 0} km from Jaipur',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: onMoveToTrash,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Move to Trash'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class EmployeeFieldWorkPage extends StatelessWidget {
  const EmployeeFieldWorkPage({super.key, required this.user});
  final User user;

  @override
  Widget build(BuildContext context) => _EmployeeFieldWorkContent(user: user);
}

class _EmployeeFieldWorkContent extends StatefulWidget {
  const _EmployeeFieldWorkContent({required this.user});
  final User user;

  @override
  State<_EmployeeFieldWorkContent> createState() =>
      _EmployeeFieldWorkContentState();
}

class _EmployeeFieldWorkContentState extends State<_EmployeeFieldWorkContent> {
  String _view = 'assigned';
  String _month = _fieldWorkMonthKey(DateTime.now());
  DateTimeRange? _range;

  Future<void> _chooseRange() async {
    final today = DateTime.now();
    final selected = await showDateRangePicker(
      context: context,
      initialDateRange: _range,
      firstDate: DateTime(2000),
      lastDate: DateTime(today.year + 10, 12, 31),
      helpText: 'Filter your completed work by date',
    );
    if (selected != null) setState(() => _range = selected);
  }

  bool _matchesDate(Map<String, dynamic> job) {
    final date = _fieldWorkDate(job);
    if (date == null) return _month == 'all' && _range == null;
    final range = _range;
    if (range != null) {
      final first = DateTime(
        range.start.year,
        range.start.month,
        range.start.day,
      );
      final afterLast = DateTime(
        range.end.year,
        range.end.month,
        range.end.day,
      ).add(const Duration(days: 1));
      return !date.isBefore(first) && date.isBefore(afterLast);
    }
    return _month == 'all' || _fieldWorkMonthKey(date) == _month;
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<_WorkOrderRecord>>(
    stream: _watchWorkOrders(employeeUid: widget.user.uid),
    builder: (context, snapshot) {
      if (snapshot.hasError)
        return Center(
          child: Text(
            snapshot.error is FirebaseException
                ? firestoreActionError(
                    snapshot.error! as FirebaseException,
                    'Loading assigned work',
                  )
                : 'Assigned work could not be loaded.',
          ),
        );
      if (!snapshot.hasData)
        return const Center(child: CircularProgressIndicator());
      final jobs = [...snapshot.data!]
        ..sort((a, b) {
          final left = _timeValue(a.data()['dueAt']) ?? DateTime(2100);
          final right = _timeValue(b.data()['dueAt']) ?? DateTime(2100);
          return left.compareTo(right);
        });
      final completed =
          jobs
              .where((job) {
                final data = job.data();
                return data['status'] == 'completed' &&
                    data['reportData'] is Map;
              })
              .where((job) => _matchesDate(job.data()))
              .toList()
            ..sort(
              (a, b) => (_fieldWorkDate(b.data()) ?? DateTime(1970)).compareTo(
                _fieldWorkDate(a.data()) ?? DateTime(1970),
              ),
            );
      final assigned = jobs
          .where((job) => !_closed(job.data()['status']))
          .toList();
      final serviceCount = completed
          .where((job) => !_fieldWorkIsInstallation(job.data()))
          .length;
      final installationCount = completed.length - serviceCount;
      final months = [
        for (var offset = 0; offset < 12; offset++)
          DateTime(DateTime.now().year, DateTime.now().month - offset),
      ];
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          Text(
            'My field work',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 4),
          const Text(
            'See assigned work and your completed service calls and installations.',
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(
                value: 'assigned',
                icon: Icon(Icons.assignment_outlined),
                label: Text('Assigned work'),
              ),
              ButtonSegment(
                value: 'history',
                icon: Icon(Icons.history),
                label: Text('My work history'),
              ),
            ],
            selected: {_view},
            onSelectionChanged: (value) => setState(() => _view = value.first),
          ),
          if (_view == 'assigned') ...[
            const SizedBox(height: 12),
            const _ReportTemplatesPanel(),
            const SizedBox(height: 12),
            if (assigned.isEmpty)
              const _EmptyWorkState(
                title: 'No work assigned',
                message: 'Your service calls and installations will appear here when Admin assigns them.',
              )
            else
              ...assigned.map(
                (job) => _EmployeeJobCard(job: job, user: widget.user),
              ),
          ] else ...[
            const SizedBox(height: 12),
            _StatsStrip(
              onTap: (_) {},
              values: [
                ('Completed work', '${completed.length}', Icons.task_alt),
                ('Service calls', '$serviceCount', Icons.build_outlined),
                ('Installations', '$installationCount', Icons.print_outlined),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                SizedBox(
                  width: 210,
                  child: DropdownButtonFormField<String>(
                    value: _month,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Work month',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: 'all',
                        child: Text('All dates'),
                      ),
                      ...months.map(
                        (month) => DropdownMenuItem(
                          value: _fieldWorkMonthKey(month),
                          child: Text(_fieldWorkMonthLabel(month)),
                        ),
                      ),
                    ],
                    onChanged: (value) => setState(() {
                      _month = value ?? 'all';
                      _range = null;
                    }),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _chooseRange,
                  icon: const Icon(Icons.date_range_outlined),
                  label: Text(
                    _range == null
                        ? 'Choose date range'
                        : '${_fieldWorkDateLabel(_range!.start)} – ${_fieldWorkDateLabel(_range!.end)}',
                  ),
                ),
                if (_range != null)
                  TextButton.icon(
                    onPressed: () => setState(() => _range = null),
                    icon: const Icon(Icons.clear),
                    label: const Text('Clear dates'),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (completed.isEmpty)
              const _EmptyWorkState(
                title: 'No completed work in this period',
                message: 'Completed service calls and installations will appear here, newest first.',
              )
            else
              ...completed.map((job) => _EmployeeCompletedWorkCard(job: job)),
          ],
        ],
      );
    },
  );
}

class _EmployeeCompletedWorkCard extends StatelessWidget {
  const _EmployeeCompletedWorkCard({required this.job});
  final _WorkOrderRecord job;

  @override
  Widget build(BuildContext context) {
    final data = job.data();
    final report = data['reportData'] is Map
        ? Map<String, dynamic>.from(data['reportData'] as Map)
        : const <String, dynamic>{};
    final values = report['templateValues'] is Map
        ? Map<String, dynamic>.from(report['templateValues'] as Map)
        : const <String, dynamic>{};
    final date = _fieldWorkDate(data);
    final installation = _fieldWorkIsInstallation(data);
    final model = '${data['machineModel'] ?? values['Model'] ?? ''}'.trim();
    final serial =
        '${data['machineSerialNumber'] ?? values['MachineSerialNumber'] ?? ''}'
            .trim();
    final performed =
        '${report['workPerformed'] ?? report['engineerRemarks'] ?? ''}'.trim();
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ExpansionTile(
        leading: Icon(
          installation
              ? Icons.precision_manufacturing_outlined
              : Icons.build_outlined,
        ),
        title: Text(
          '${data['customerName'] ?? 'Customer'} · ${installation ? 'Installation' : 'Service call'}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${date == null ? 'Date not recorded' : _formatTime(date)} · ${data['title'] ?? 'Completed work'}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (model.isNotEmpty || serial.isNotEmpty)
            Text(
              '${model.isEmpty ? 'Machine' : model}${serial.isEmpty ? '' : ' · S/N $serial'}',
            ),
          if ((data['address'] as String? ?? '').isNotEmpty)
            Text('Site · ${data['address']}'),
          if (performed.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('Work performed · $performed'),
          ],
          if ((report['photoPartsReplaced'] as String? ?? '').trim().isNotEmpty)
            Text('Parts replaced · ${report['photoPartsReplaced']}'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              if (data['machineRegistrySynced'] == true &&
                  (data['machineId'] as String? ?? '').isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () => showMachineHistory(
                    context,
                    machineId: data['machineId'] as String,
                    details: data,
                  ),
                  icon: const Icon(Icons.history),
                  label: const Text('Machine history'),
                ),
              if ((data['reportPdfBase64'] as String? ?? '').isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () => _downloadPdf(
                    context,
                    data['reportPdfBase64'] as String,
                    'FieldReport_${job.id}',
                  ),
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Download report'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EmployeeJobCard extends StatelessWidget {
  const _EmployeeJobCard({required this.job, required this.user});
  final _WorkOrderRecord job;
  final User user;

  @override
  Widget build(BuildContext context) {
    final data = job.data();
    final status = data['status'] as String? ?? 'assigned';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    data['title'] as String? ?? 'Work order',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                _StatusChip(text: _statusLabel(status)),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${data['customerName'] ?? 'Customer'} · ${_workTypeLabel(data['workType'] as String? ?? 'service')}',
            ),
            if ((data['address'] as String? ?? '').isNotEmpty)
              Text(
                data['address'] as String,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if ((data['machineSerialNumber'] as String? ?? '').isNotEmpty)
              Text(
                '${data['machineModel'] ?? 'Machine'} · S/N ${data['machineSerialNumber']}',
              ),
            if ((data['location'] as String? ?? '').isNotEmpty)
              Text('Location · ${data['location']}'),
            if ((data['contactPerson'] as String? ?? '').isNotEmpty)
              Text(
                'Contact · ${data['contactPerson']} · ${data['customerPhone'] ?? ''}',
              ),
            Text('Due ${_formatTime(data['dueAt'])}'),
            if ((data['holdReason'] as String? ?? '').isNotEmpty)
              Text(
                'Hold: ${data['holdReason']}',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (!_closed(status))
                  FilledButton.icon(
                    onPressed: () => _openReport(context),
                    icon: const Icon(Icons.edit_note_outlined),
                    label: Text(
                      status == 'completed' ? 'View report' : 'Update work',
                    ),
                  ),
                if (data['machineRegistrySynced'] == true &&
                    (data['machineId'] as String? ?? '').isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () => showMachineHistory(
                      context,
                      machineId: data['machineId'] as String,
                      details: data,
                    ),
                    icon: const Icon(Icons.history),
                    label: const Text('Machine history'),
                  ),
                if ((data['reportPdfBase64'] as String? ?? '').isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () async => _downloadPdf(
                      context,
                      data['reportPdfBase64'] as String,
                      'FieldReport_${job.id}',
                    ),
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('PDF'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openReport(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _EngineerWorkReportPage(
          jobId: job.id,
          jobRef: job.reference,
          job: job.data(),
          user: user,
        ),
      ),
    );
  }
}

class _EngineerWorkReportPage extends StatefulWidget {
  const _EngineerWorkReportPage({
    required this.jobId,
    required this.jobRef,
    required this.job,
    required this.user,
  });
  final String jobId;
  final DocumentReference<Map<String, dynamic>> jobRef;
  final Map<String, dynamic> job;
  final User user;

  @override
  State<_EngineerWorkReportPage> createState() =>
      _EngineerWorkReportPageState();
}

class _EngineerWorkReportPageState extends State<_EngineerWorkReportPage> {
  final _notes = TextEditingController();
  final _signatures = <String, Uint8List>{};
  final _photoParts = TextEditingController();
  final _photoMeter = TextEditingController();
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, bool> _checkboxes = {};
  late final Future<FieldReportTemplate> _templateFuture;
  Uint8List? _signedReportImage;
  String? _signedReportImageName;
  String? _signatureCheckMessage;
  bool _useImageSubmission = false;
  bool _physicalSignPending = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _templateFuture = _prepareTemplate();
  }

  Future<FieldReportTemplate> _prepareTemplate() async {
    final template = await FieldReportTemplate.load(
      widget.job['workType'] as String? ?? 'service',
    );
    final createdAt = _timeValue(widget.job['createdAt']) ?? DateTime.now();
    final engineerName = widget.user.displayName?.trim().isNotEmpty == true
        ? widget.user.displayName!.trim()
        : (widget.user.email ?? widget.user.uid);
    final customerName = '${widget.job['customerName'] ?? ''}';
    final nowText = _dateValue(createdAt);
    final nowTimeText = _clockValue(createdAt);
    final description =
        '${widget.job['description'] ?? widget.job['title'] ?? ''}';
    final prefill = <String, String>{
      'CustomerName': customerName,
      'CustomerAddress': '${widget.job['address'] ?? ''}',
      'FullAddress': '${widget.job['address'] ?? ''}',
      'Telephone': '${widget.job['customerPhone'] ?? ''}',
      'Email': '${widget.job['customerEmail'] ?? ''}',
      'ContactPerson': '${widget.job['contactPerson'] ?? customerName}',
      'ContactPersonName': '${widget.job['contactPerson'] ?? customerName}',
      'ReportDate': nowText,
      'EquipmentInstalledDate': nowText,
      'CallDateDate': nowText,
      'CallDateTime': nowTimeText,
      'CallReason': description,
      'SymptomDescription': description,
      'Model': '${widget.job['machineModel'] ?? widget.job['model'] ?? ''}',
      'MachineSerialNumber':
          '${widget.job['machineSerialNumber'] ?? widget.job['serialNumber'] ?? ''}',
      'EngineerTechnicianName': engineerName,
      'EngineerTechnicianNumber':
          '${widget.job['engineerTechnicianNumber'] ?? ''}',
    };
    for (final field in template.fields) {
      if (field.type == 'checkbox') {
        _checkboxes[field.name] = false;
      } else if (!_isDigitalSignatureField(field.name)) {
        _controllers[field.name] = TextEditingController(
          text: prefill[field.name] ?? '',
        );
      }
    }
    return template;
  }

  @override
  void dispose() {
    _notes.dispose();
    _photoParts.dispose();
    _photoMeter.dispose();
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _setProgress(String status) async {
    final note = _notes.text.trim();
    if (status == 'on_hold' && note.length < 3) {
      _message('Add a short remark before placing this work on hold.');
      return;
    }
    await _writeUpdate({
      'status': status,
      'statusUpdatedByUid': widget.user.uid,
      'statusUpdatedAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
      if (status == 'in_progress' && widget.job['startedAt'] == null)
        'startedAt': FieldValue.serverTimestamp(),
      if (status == 'on_hold') 'holdReason': note,
      if (note.isNotEmpty) 'engineerNotes': note,
    });
  }

  Future<void> _submitReport() async {
    final template = await _templateFuture;
    final values = <String, String>{
      for (final entry in _controllers.entries)
        entry.key: entry.value.text.trim(),
    };
    final customerName = values['CustomerName']?.trim() ?? '';
    final symptom = (values['SymptomDescription'] ?? values['CallReason'] ?? '')
        .trim();
    final action = (values['ActionDescription'] ?? '').trim();
    final isInstallation = template.id.startsWith('installation');
    if (customerName.isEmpty ||
        (!isInstallation && (symptom.isEmpty || action.isEmpty))) {
      _message(
        isInstallation
            ? 'Enter the customer name before completing the installation report.'
            : 'Enter the customer name, symptom, and action taken.',
      );
      return;
    }
    final customerSignature = _signatures['Customer approval'];
    final machineWorkingSignature =
        _signatures['Machine working satisfactorily'];
    final engineerSignature = _signatures['Engineer / technician'];
    final trainingOneSignature = _signatures['Training session 1'];
    final trainingTwoSignature = _signatures['Training session 2'];
    final hasCustomerApprovalSignature = template.fields.any(
      (field) => _customerApprovalSignatureFieldNames.contains(field.name),
    );
    final hasMachineWorkingSignature = template.fields.any(
      (field) => field.name == 'MachineWorkingSignature',
    );
    if (((hasCustomerApprovalSignature && customerSignature == null) ||
            (hasMachineWorkingSignature && machineWorkingSignature == null)) &&
        !_physicalSignPending) {
      _message(
        'Capture the required customer signatures or mark that the physical form will be signed.',
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final engineerName = widget.user.displayName?.trim().isNotEmpty == true
          ? widget.user.displayName!.trim()
          : (widget.user.email ?? widget.user.uid);
      final signatureEncoded = customerSignature == null
          ? ''
          : base64Encode(customerSignature);
      final engineerSignatureEncoded = engineerSignature == null
          ? ''
          : base64Encode(engineerSignature);
      final now = DateTime.now();
      if (!isInstallation) {
        if ((values['CompletedDate'] ?? '').isEmpty) {
          values['CompletedDate'] = _dateValue(now);
        }
        if ((values['CompletedTime'] ?? '').isEmpty) {
          values['CompletedTime'] = _clockValue(now);
        }
      }
      final report = <String, dynamic>{
        'templateId': template.id,
        'templateValues': values,
        'checkboxValues': _checkboxes,
        'problemFound': symptom,
        'workPerformed': action,
        'partsUsed': _partSummary(values),
        'meterReadings': _meterSummary(values),
        'customerName': customerName,
        'customerSignatureBase64': signatureEncoded,
        'machineWorkingSignatureBase64': machineWorkingSignature == null
            ? ''
            : base64Encode(machineWorkingSignature),
        'engineerSignatureBase64': engineerSignatureEncoded,
        'trainingOneSignatureBase64': trainingOneSignature == null
            ? ''
            : base64Encode(trainingOneSignature),
        'trainingTwoSignatureBase64': trainingTwoSignature == null
            ? ''
            : base64Encode(trainingTwoSignature),
        'physicalSignaturePending': _physicalSignPending,
        'engineerName': engineerName,
        'submittedAt': now.toIso8601String(),
      };
      final pdfBytes = await buildFieldReportPdf(
        template: template,
        values: values,
        checkValues: _checkboxes,
        customerSignature: customerSignature,
        machineWorkingSignature: machineWorkingSignature,
        engineerSignature: engineerSignature,
        trainingOneSignature: trainingOneSignature,
        trainingTwoSignature: trainingTwoSignature,
        physicalSignaturePending: _physicalSignPending,
      );
      if (pdfBytes.length > 650000) {
        throw StateError('The generated report is too large to save safely.');
      }
      final saved = await _writeUpdate({
        'status': 'completed',
        'statusUpdatedByUid': widget.user.uid,
        'statusUpdatedAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
        'startedAt': widget.job['startedAt'] ?? FieldValue.serverTimestamp(),
        'reportData': report,
        'reportPdfBase64': base64Encode(pdfBytes),
        'reportSubmittedByUid': widget.user.uid,
        'reportSubmittedAt': FieldValue.serverTimestamp(),
      });
      if (!saved || !mounted) return;
      try {
        await saveAndOfferPdf(
          context,
          name: 'FieldReport_${widget.jobId}',
          bytes: pdfBytes,
        );
      } catch (_) {
        _message(
          'Report submitted. Download the PDF from the completed work order.',
        );
      }
      if (mounted) Navigator.pop(context);
    } catch (error) {
      _message(
        'Could not submit the report: ${error.toString().replaceFirst('Bad state: ', '')}',
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickSignedReportImage(FieldReportTemplate template) async {
    try {
      final result = await FilePicker.pickFiles(type: FileType.image);
      if (result.isEmpty) return;
      final file = result.single;
      final bytes = await file.readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) {
        throw StateError('The selected file is not a readable image.');
      }
      var upright = img.bakeOrientation(decoded);
      if (upright.width > upright.height) {
        upright = img.copyRotate(upright, angle: 90);
      }
      final aspectRatio = upright.width / upright.height;
      if (aspectRatio < 0.42 || aspectRatio > 1.02) {
        throw StateError(
          'Use a clear photo of the complete report page, with the signature section visible.',
        );
      }
      final requiredSignatureFields = template.fields.where(
        (field) =>
            field.type == 'signature' &&
            (field.name == 'CustomerSignatureAndSeal' ||
                field.name == 'CustomerApprovalSignature' ||
                field.name == 'MachineWorkingSignature'),
      );
      final missing = requiredSignatureFields
          .where((field) => !_containsSignatureMark(upright, field, template))
          .map((field) => field.label)
          .toList();
      if (missing.isNotEmpty) {
        setState(() {
          _signedReportImage = null;
          _signedReportImageName = null;
          _signatureCheckMessage =
              'Signature check did not find a clear mark in: ${missing.join(', ')}. Retake the full-page photo with the signature area visible. A stamp is optional.';
        });
        return;
      }
      final maximumSide = math.max(upright.width, upright.height);
      if (maximumSide > 1400) {
        upright = img.copyResize(
          upright,
          width: upright.width > upright.height ? 1400 : null,
          height: upright.height >= upright.width ? 1400 : null,
          interpolation: img.Interpolation.average,
        );
      }
      final normalized = Uint8List.fromList(
        img.encodeJpg(upright, quality: 78),
      );
      if (!mounted) return;
      setState(() {
        _signedReportImage = normalized;
        _signedReportImageName = file.name;
        _signatureCheckMessage = 'Signature area check passed. A stamp is optional. The check detects visible marks only; it does not verify who signed.';
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _signatureCheckMessage = error.toString().replaceFirst(
            'Bad state: ',
            '',
          ),
        );
      }
    }
  }

  bool _containsSignatureMark(
    img.Image image,
    FieldReportTemplateField field,
    FieldReportTemplate template,
  ) {
    final left = (field.left / template.width * image.width).round();
    final top = (field.top / template.height * image.height).round();
    final width = (field.width / template.width * image.width).round();
    final height = (field.height / template.height * image.height).round();
    final insetX = math.max(2, (width * .08).round());
    final insetY = math.max(1, (height * .12).round());
    final x0 = (left + insetX).clamp(0, image.width - 1);
    final y0 = (top + insetY).clamp(0, image.height - 1);
    final x1 = (left + width - insetX).clamp(x0 + 1, image.width);
    final y1 = (top + height - insetY).clamp(y0 + 1, image.height);
    var count = 0;
    var minX = image.width;
    var minY = image.height;
    var maxX = 0;
    var maxY = 0;
    final step = math.max(1, (math.min(x1 - x0, y1 - y0) / 48).floor());
    for (var y = y0; y < y1; y += step) {
      for (var x = x0; x < x1; x += step) {
        final pixel = image.getPixel(x, y);
        final red = pixel.r.toDouble();
        final green = pixel.g.toDouble();
        final blue = pixel.b.toDouble();
        final luminance = (red * .299) + (green * .587) + (blue * .114);
        final spread =
            math.max(red, math.max(green, blue)) -
            math.min(red, math.min(green, blue));
        final inkLike = luminance < 120 || (luminance < 170 && spread > 28);
        if (!inkLike) continue;
        count++;
        minX = math.min(minX, x);
        maxX = math.max(maxX, x);
        minY = math.min(minY, y);
        maxY = math.max(maxY, y);
      }
    }
    return count >= 8 && maxX - minX >= 7 && maxY - minY >= 2;
  }

  Future<void> _submitSignedImage(FieldReportTemplate template) async {
    final imageBytes = _signedReportImage;
    if (imageBytes == null) {
      _message(
        'Upload a signed report image and pass the signature-area check first.',
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final customerName = '${widget.job['customerName'] ?? ''}'.trim();
      if (customerName.isEmpty) {
        throw StateError(
          'This work order has no customer name. Ask the admin to update it.',
        );
      }
      final image = pw.MemoryImage(imageBytes);
      final pdf = pw.Document();
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(8),
          build: (_) =>
              pw.Center(child: pw.Image(image, fit: pw.BoxFit.contain)),
        ),
      );
      final pdfBytes = Uint8List.fromList(await pdf.save());
      if (pdfBytes.length > 650000) {
        throw StateError(
          'The PDF is too large for the portal. Upload a clearer but smaller/compressed photo.',
        );
      }
      final now = DateTime.now();
      final engineerName = widget.user.displayName?.trim().isNotEmpty == true
          ? widget.user.displayName!.trim()
          : (widget.user.email ?? widget.user.uid);
      final report = <String, dynamic>{
        'templateId': template.id,
        'submissionMode': 'signed_report_image',
        'photoPartsReplaced': _photoParts.text.trim(),
        'photoMeterReadings': _photoMeter.text.trim(),
        'templateValues': {
          for (final field in const ['Model', 'MachineSerialNumber'])
            field: _controllers[field]?.text.trim() ?? '',
        },
        'uploadedImageName': _signedReportImageName ?? 'signed_report.jpg',
        'signaturePresenceCheck': {
          'passed': true,
          'stampRequired': false,
          'checkedAt': now.toIso8601String(),
          'requiredAreas': template.fields
              .where(
                (field) =>
                    field.type == 'signature' &&
                    (field.name == 'CustomerSignatureAndSeal' ||
                        field.name == 'CustomerApprovalSignature' ||
                        field.name == 'MachineWorkingSignature'),
              )
              .map((field) => field.name)
              .toList(),
        },
        'customerName': customerName,
        'engineerName': engineerName,
        'engineerRemarks': _notes.text.trim(),
        'submittedAt': now.toIso8601String(),
      };
      final saved = await _writeUpdate({
        'status': 'completed',
        'statusUpdatedByUid': widget.user.uid,
        'statusUpdatedAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
        'startedAt': widget.job['startedAt'] ?? FieldValue.serverTimestamp(),
        'reportData': report,
        'reportPdfBase64': base64Encode(pdfBytes),
        'reportSubmittedByUid': widget.user.uid,
        'reportSubmittedAt': FieldValue.serverTimestamp(),
      });
      if (!saved || !mounted) return;
      try {
        await saveAndOfferPdf(
          context,
          name: 'FieldReport_${widget.jobId}',
          bytes: pdfBytes,
        );
      } catch (_) {
        _message(
          'Report submitted. Download the PDF from the completed work order.',
        );
      }
      if (mounted) Navigator.pop(context);
    } catch (error) {
      _message(
        'Could not submit the report: ${error.toString().replaceFirst('Bad state: ', '')}',
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openSignature(List<String> labels, int start) async {
    for (var index = start; index < labels.length && mounted; index++) {
      final label = labels[index];
      final signature = await Navigator.of(context).push<Uint8List>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => _SignatureScreen(
            label: label,
            hasNext: index < labels.length - 1,
          ),
        ),
      );
      if (signature == null || !mounted) return;
      setState(() => _signatures[label] = signature);
      if (index + 1 < labels.length &&
          _signatures.containsKey(labels[index + 1]))
        return;
    }
  }

  Future<bool> _writeUpdate(Map<String, dynamic> values) async {
    try {
      setState(() => _saving = true);
      final updates = <String, dynamic>{
        if (values['status'] is String) 'status': values['status'],
        if (values['holdReason'] is String) 'holdReason': values['holdReason'],
        if (values['engineerNotes'] is String)
          'engineerNotes': values['engineerNotes'],
        if (values['reportData'] is Map<String, dynamic>)
          'reportData': values['reportData'],
        if (values['reportPdfBase64'] is String)
          'reportPdfBase64': values['reportPdfBase64'],
      };
      await callFsmBackend('updateWorkOrder', {
        'workOrderId': widget.jobId,
        'updates': updates,
      });
      if (mounted && values['status'] != 'completed') {
        _message(
          values['status'] == 'on_hold'
              ? 'Work placed on hold with your remark.'
              : 'Work progress updated.',
        );
      }
      return true;
    } on FirebaseException catch (error) {
      _message(firestoreActionError(error, 'Updating this work order'));
      return false;
    } catch (error) {
      _message('Could not update this work order: $error');
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _message(String text) {
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Widget _buildTemplateForm(FieldReportTemplate template) {
    final grouped = <String, List<FieldReportTemplateField>>{};
    for (final field in template.fields) {
      if (_isDigitalSignatureField(field.name)) continue;
      grouped.putIfAbsent(field.group, () => []).add(field);
    }
    final groups = grouped.entries.toList();
    final hasEngineerSignature = template.fields.any(
      (field) => field.name == 'EngineerTechnicianSignature',
    );
    final hasCustomerApprovalSignature = template.fields.any(
      (field) => _customerApprovalSignatureFieldNames.contains(field.name),
    );
    final hasMachineWorkingSignature = template.fields.any(
      (field) => field.name == 'MachineWorkingSignature',
    );
    final hasTrainingOneSignature = template.fields.any(
      (field) => field.name == 'Training1Signature',
    );
    final hasTrainingTwoSignature = template.fields.any(
      (field) => field.name == 'Training2Signature',
    );

    final signatureLabels = [
      if (hasCustomerApprovalSignature) 'Customer approval',
      if (hasMachineWorkingSignature) 'Machine working satisfactorily',
      if (hasEngineerSignature) 'Engineer / technician',
      if (hasTrainingOneSignature) 'Training session 1',
      if (hasTrainingTwoSignature) 'Training session 2',
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
      children: [
        Text(
          widget.job['title'] as String? ?? 'Work order',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 6),
        Text(
          '${widget.job['customerName'] ?? 'Customer'} · ${widget.job['address'] ?? ''}',
        ),
        const SizedBox(height: 10),
        const _InfoNote(
          text: 'This report follows the supplied service or installation form. Fill the relevant fields; the customer and engineer details already on this work order are filled in for you.',
        ),
        if (widget.job['status'] != 'in_progress') ...[
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _saving ? null : () => _setProgress('in_progress'),
            icon: const Icon(Icons.play_arrow),
            label: const Text('Start work'),
          ),
        ],
        const SizedBox(height: 10),
        ...groups.asMap().entries.map((entry) {
          final index = entry.key;
          final group = entry.value;
          return Card(
            margin: const EdgeInsets.only(bottom: 8),
            clipBehavior: Clip.antiAlias,
            child: ExpansionTile(
              initiallyExpanded:
                  index == 0 || group.key == 'Diagnosis and resolution',
              title: Text(group.key),
              subtitle: Text('${group.value.length} form fields'),
              childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              children: group.value.map(_buildTemplateField).toList(),
            ),
          );
        }),
        if (hasCustomerApprovalSignature ||
            hasMachineWorkingSignature ||
            hasEngineerSignature ||
            hasTrainingOneSignature ||
            hasTrainingTwoSignature) ...[
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Signatures',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  for (var index = 0; index < signatureLabels.length; index++)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        _signatures.containsKey(signatureLabels[index])
                            ? Icons.check_circle_outline
                            : Icons.draw_outlined,
                      ),
                      title: Text(signatureLabels[index]),
                      subtitle: Text(
                        _signatures.containsKey(signatureLabels[index])
                            ? 'Signature saved · Tap to replace'
                            : 'Tap to sign',
                      ),
                      onTap: _saving
                          ? null
                          : () => _openSignature(signatureLabels, index),
                    ),
                  if (hasCustomerApprovalSignature ||
                      hasMachineWorkingSignature)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _physicalSignPending,
                      onChanged: (value) =>
                          setState(() => _physicalSignPending = value == true),
                      title: const Text(
                        'Print for physical customer signature',
                      ),
                      subtitle: const Text(
                        'The generated form will show that the physical signature is pending.',
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        _field(
          _notes,
          'Engineer remarks (required for hold)',
          required: false,
          maxLines: 2,
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: _saving ? null : _submitReport,
          icon: _saving
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.task_alt),
          label: const Text('Complete work and generate report'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _saving ? null : () => _setProgress('on_hold'),
          icon: const Icon(Icons.pause_circle_outline),
          label: const Text('Place on hold with remark'),
        ),
      ],
    );
  }

  Widget _buildSignedImageForm(FieldReportTemplate template) => ListView(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
    children: [
      Text(
        widget.job['title'] as String? ?? 'Work order',
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const SizedBox(height: 6),
      Text(
        '${widget.job['customerName'] ?? 'Customer'} · ${widget.job['address'] ?? ''}',
      ),
      const SizedBox(height: 12),
      const _InfoNote(
        text: 'Upload one clear, cropped photo of the completed report page so it fills the image and the signature areas are visible. The portal checks for visible marks in the required customer signature areas. A stamp is optional. This check does not verify the signer’s identity.',
      ),
      const SizedBox(height: 12),
      OutlinedButton.icon(
        onPressed: _saving ? null : () => _pickSignedReportImage(template),
        icon: const Icon(Icons.add_a_photo_outlined),
        label: Text(
          _signedReportImage == null
              ? 'Choose signed report photo'
              : 'Replace report photo',
        ),
      ),
      if (_signatureCheckMessage != null) ...[
        const SizedBox(height: 8),
        Card(
          color: _signedReportImage == null
              ? Theme.of(context).colorScheme.errorContainer
              : Theme.of(context).colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(_signatureCheckMessage!),
          ),
        ),
      ],
      if (_signedReportImage != null) ...[
        const SizedBox(height: 8),
        Text(_signedReportImageName ?? 'Signed report image'),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.memory(
            _signedReportImage!,
            height: 420,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const SizedBox(
              height: 120,
              child: Center(child: Text('Image preview is unavailable.')),
            ),
          ),
        ),
      ],
      const SizedBox(height: 14),
      if (_controllers['Model'] case final model?)
        _field(model, 'Machine model', required: false),
      if (_controllers['MachineSerialNumber'] case final serial?)
        _field(serial, 'Machine serial number', required: false),
      if (!template.id.startsWith('installation')) ...[
        _field(_photoMeter, 'Meter reading', required: false),
        _field(
          _photoParts,
          'Parts replaced (one per line)',
          required: false,
          maxLines: 4,
        ),
      ],
      _field(
        _notes,
        'Engineer remarks (optional)',
        required: false,
        maxLines: 3,
      ),
      const SizedBox(height: 12),
      FilledButton.icon(
        onPressed: _saving ? null : () => _submitSignedImage(template),
        icon: _saving
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.task_alt),
        label: const Text('Save signed report as PDF and complete work'),
      ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: _saving ? null : () => _setProgress('on_hold'),
        icon: const Icon(Icons.pause_circle_outline),
        label: const Text('Place on hold with remark'),
      ),
    ],
  );

  Widget _submissionModeSelector() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
    child: SegmentedButton<bool>(
      segments: const [
        ButtonSegment(
          value: false,
          icon: Icon(Icons.edit_note_outlined),
          label: Text('Fill in app'),
        ),
        ButtonSegment(
          value: true,
          icon: Icon(Icons.upload_file_outlined),
          label: Text('Upload signed photo'),
        ),
      ],
      selected: {_useImageSubmission},
      onSelectionChanged: _saving
          ? null
          : (selected) => setState(() => _useImageSubmission = selected.first),
    ),
  );

  Widget _buildTemplateField(FieldReportTemplateField field) {
    if (field.type == 'checkbox') {
      return CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        value: _checkboxes[field.name] ?? false,
        title: Text(field.label),
        onChanged: (value) =>
            setState(() => _checkboxes[field.name] = value == true),
      );
    }
    final controller = _controllers[field.name];
    if (controller == null) return const SizedBox.shrink();
    final isDate = _isDateTemplateField(field.name);
    final isTime = _isTimeTemplateField(field.name);
    final picker = isDate
        ? () => _pickTemplateDate(field)
        : isTime
        ? () => _pickTemplateTime(field)
        : null;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: TextField(
        controller: controller,
        readOnly: isDate || isTime,
        onTap: picker,
        maxLength: field.maxLength > 0 ? field.maxLength : null,
        maxLines: field.multiline ? 4 : 1,
        minLines: field.multiline ? 2 : 1,
        keyboardType: field.name == 'Email'
            ? TextInputType.emailAddress
            : field.name == 'Telephone'
            ? TextInputType.phone
            : _looksDecimal(field.name)
            ? const TextInputType.numberWithOptions(decimal: true)
            : _looksNumeric(field.name)
            ? TextInputType.number
            : TextInputType.text,
        decoration: InputDecoration(
          labelText: field.label,
          alignLabelWithHint: field.multiline,
          suffixIcon: isDate || isTime
              ? IconButton(
                  tooltip: isDate ? 'Choose date' : 'Choose time',
                  onPressed: picker,
                  icon: Icon(isDate ? Icons.calendar_month : Icons.schedule),
                )
              : null,
        ),
      ),
    );
  }

  Future<void> _pickTemplateDate(FieldReportTemplateField field) async {
    final controller = _controllers[field.name];
    if (controller == null) return;
    final now = DateTime.now();
    final earliest = DateTime(1900);
    final latest = DateTime(2100, 12, 31);
    var initial = _parseTemplateDate(controller.text) ?? now;
    if (initial.isBefore(earliest)) initial = earliest;
    if (initial.isAfter(latest)) initial = latest;
    final selected = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: earliest,
      lastDate: latest,
    );
    if (selected != null && mounted) controller.text = _dateValue(selected);
  }

  Future<void> _pickTemplateTime(FieldReportTemplateField field) async {
    final controller = _controllers[field.name];
    if (controller == null) return;
    final match = RegExp(r'^(\d{1,2}):(\d{2})$')
        .firstMatch(controller.text.trim());
    final hour = int.tryParse(match?.group(1) ?? '') ?? TimeOfDay.now().hour;
    final minute =
        int.tryParse(match?.group(2) ?? '') ?? TimeOfDay.now().minute;
    final selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: hour.clamp(0, 23).toInt(),
        minute: minute.clamp(0, 59).toInt(),
      ),
    );
    if (selected != null && mounted) {
      controller.text = _clockValue(
        DateTime(2000, 1, 1, selected.hour, selected.minute),
      );
    }
  }

  DateTime? _parseTemplateDate(String value) {
    final parts = value.trim().split('/');
    if (parts.length == 3) {
      final day = int.tryParse(parts[0]);
      final month = int.tryParse(parts[1]);
      var year = int.tryParse(parts[2]);
      if (year != null && year < 100) year += 2000;
      if (day != null && month != null && year != null) {
        return DateTime.tryParse(
          '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}',
        );
      }
    }
    return DateTime.tryParse(value.trim());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Work report'),
      actions: [
        if (_registeredMachine(widget.jobRef, widget.job) case final machine?)
          IconButton(
            tooltip: 'Machine history',
            icon: const Icon(Icons.history),
            onPressed: () => showMachineHistory(
              context,
              machineId: machine.id,
              details: widget.job,
            ),
          ),
      ],
    ),
    body: FutureBuilder<FieldReportTemplate>(
      future: _templateFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('The report form could not load.'));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return Column(
          children: [
            _submissionModeSelector(),
            Expanded(
              child: _useImageSubmission
                  ? _buildSignedImageForm(snapshot.data!)
                  : _buildTemplateForm(snapshot.data!),
            ),
          ],
        );
      },
    ),
  );
}

bool _isDigitalSignatureField(String name) =>
    _customerSignatureFieldNames.contains(name) ||
    name == 'MachineWorkingSignature' ||
    name == 'EngineerTechnicianSignature' ||
    name == 'Training1Signature' ||
    name == 'Training2Signature';

const _customerSignatureFieldNames = <String>{
  'CustomerSignatureAndSeal',
  'CustomerApprovalSignature',
};
const _customerApprovalSignatureFieldNames = _customerSignatureFieldNames;

bool _looksNumeric(String name) =>
    name == 'WarrantyCopyLimit' ||
    name.startsWith('Meter') ||
    name == 'SubTotal' ||
    name == 'ServiceCharge' ||
    name == 'GST' ||
    name == 'BillableTotal' ||
    RegExp(r'SparePart\d+(QuantityRequired|QuantityUsed)$').hasMatch(name);

bool _looksDecimal(String name) =>
    name == 'SubTotal' ||
    name == 'ServiceCharge' ||
    name == 'GST' ||
    name == 'BillableTotal' ||
    RegExp(r'SparePart\d+(UnitPrice|Value)$').hasMatch(name);

String _dateValue(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year.toString().substring(2)}';

String _clockValue(DateTime date) {
  final local = date.toLocal();
  return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

bool _isDateTemplateField(String name) =>
    RegExp(r'Date$', caseSensitive: false).hasMatch(name);

bool _isTimeTemplateField(String name) =>
    RegExp(r'Time$', caseSensitive: false).hasMatch(name);

String _partSummary(Map<String, String> values) => values.entries
    .where(
      (entry) => entry.key.startsWith('SparePart') && entry.value.isNotEmpty,
    )
    .map((entry) => '${entry.key}: ${entry.value}')
    .join('; ');

String _meterSummary(Map<String, String> values) => values.entries
    .where((entry) => entry.key.startsWith('Meter') && entry.value.isNotEmpty)
    .map((entry) => '${entry.key}: ${entry.value}')
    .join('; ');

class _SignatureScreen extends StatefulWidget {
  const _SignatureScreen({required this.label, required this.hasNext});
  final String label;
  final bool hasNext;

  @override
  State<_SignatureScreen> createState() => _SignatureScreenState();
}

class _SignatureScreenState extends State<_SignatureScreen> {
  final _points = <Offset?>[];
  int? _pointer;
  bool _saving = false;
  bool get _hasStroke {
    for (var index = 1; index < _points.length; index++) {
      final before = _points[index - 1];
      final after = _points[index];
      if (before != null && after != null && before != after) return true;
    }
    return false;
  }

  void _addPoint(PointerEvent event, Size size) {
    setState(
      () => _points.add(
        Offset(
          (event.localPosition.dx / size.width).clamp(0, 1).toDouble(),
          (event.localPosition.dy / size.height).clamp(0, 1).toDouble(),
        ),
      ),
    );
  }

  Future<void> _save(Size surfaceSize) async {
    if (!_hasStroke || _saving) return;
    setState(() => _saving = true);
    try {
      final ink = _points.whereType<Offset>().toList();
      final left =
          ink.map((point) => point.dx).reduce(math.min) * surfaceSize.width - 8;
      final top =
          ink.map((point) => point.dy).reduce(math.min) * surfaceSize.height -
          8;
      final right =
          ink.map((point) => point.dx).reduce(math.max) * surfaceSize.width + 8;
      final bottom =
          ink.map((point) => point.dy).reduce(math.max) * surfaceSize.height +
          8;
      final cropped = Size(right - left, bottom - top);
      final scale = math.min(900 / cropped.width, 1.4);
      final size = cropped * scale;
      final normalized = _points
          .map(
            (point) => point == null
                ? null
                : Offset(
                    (point.dx * surfaceSize.width - left) / cropped.width,
                    (point.dy * surfaceSize.height - top) / cropped.height,
                  ),
          )
          .toList();
      final recorder = ui.PictureRecorder();
      _paintSignature(Canvas(recorder), size, normalized);
      final picture = recorder.endRecording();
      final image = await picture.toImage(
        size.width.ceil(),
        size.height.ceil(),
      );
      picture.dispose();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (!mounted) return;
      if (data == null) throw StateError('Signature image was empty.');
      Navigator.of(context).pop(data.buffer.asUint8List());
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save this signature. Try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.label)),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = Size(
              constraints.maxWidth,
              math.min(380, math.max(96, constraints.maxHeight - 108)),
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Sign inside the box.'),
                const SizedBox(height: 10),
                SizedBox.fromSize(
                  size: size,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.precise,
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (event) {
                        if (_pointer != null || _saving) return;
                        _pointer = event.pointer;
                        _addPoint(event, size);
                      },
                      onPointerMove: (event) {
                        if (_pointer == event.pointer && !_saving)
                          _addPoint(event, size);
                      },
                      onPointerUp: _finishStroke,
                      onPointerCancel: _finishStroke,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: CustomPaint(
                          foregroundPainter: _SignaturePainter(
                            List.of(_points),
                          ),
                          child: const ColoredBox(color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: _saving || _points.isEmpty
                          ? null
                          : () => setState(_points.clear),
                      child: const Text('Clear'),
                    ),
                    FilledButton(
                      onPressed: _saving || !_hasStroke
                          ? null
                          : () => _save(size),
                      child: Text(
                        widget.hasNext ? 'Save and next' : 'Save signature',
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    ),
  );

  void _finishStroke(PointerEvent event) {
    if (_pointer != event.pointer) return;
    _pointer = null;
    setState(() => _points.add(null));
  }
}

class _SignaturePainter extends CustomPainter {
  const _SignaturePainter(this.points);
  final List<Offset?> points;

  @override
  void paint(Canvas canvas, Size size) => _paintSignature(canvas, size, points);

  @override
  bool shouldRepaint(covariant _SignaturePainter oldDelegate) =>
      oldDelegate.points != points;
}

void _paintSignature(Canvas canvas, Size size, List<Offset?> points) {
  final path = Path();
  var started = false;
  for (final point in points) {
    if (point == null) {
      started = false;
    } else if (!started) {
      path.moveTo(point.dx * size.width, point.dy * size.height);
      started = true;
    } else {
      path.lineTo(point.dx * size.width, point.dy * size.height);
    }
  }
  canvas.drawPath(
    path,
    Paint()
      ..color = const Color(0xFF171C29)
      ..strokeWidth = 2.8
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke,
  );
}

DocumentReference<Map<String, dynamic>>? _registeredMachine(
  DocumentReference<Map<String, dynamic>> jobRef,
  Map<String, dynamic> job,
) {
  final id = job['machineId'];
  if (job['machineRegistrySynced'] != true || id is! String || id.isEmpty)
    return null;
  return jobRef.firestore.collection('machines').doc(id);
}

class _AdminMachinesView extends StatefulWidget {
  const _AdminMachinesView({required this.administratorUid});
  final String administratorUid;

  @override
  State<_AdminMachinesView> createState() => _AdminMachinesViewState();
}

class _AdminMachinesViewState extends State<_AdminMachinesView> {
  final _search = TextEditingController();
  String _basisFilter = 'all';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _addMachine(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (_) =>
          _AddMachineDialog(administratorUid: widget.administratorUid),
    );
  }

  Future<void> _changeServiceMode(
    BuildContext context,
    _MachineRecord machine,
  ) async {
    final current = machine.data()['serviceMode'] == 'amc' ? 'amc' : 'on_call';
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Machine service arrangement'),
        children: [
          RadioListTile<String>(
            value: 'amc',
            groupValue: current,
            title: const Text('AMC'),
            onChanged: (value) => Navigator.pop(dialogContext, value),
          ),
          RadioListTile<String>(
            value: 'on_call',
            groupValue: current,
            title: const Text('On-call'),
            onChanged: (value) => Navigator.pop(dialogContext, value),
          ),
        ],
      ),
    );
    if (selected == null || selected == current) return;
    try {
      await callFsmBackend('machineLifecycleEvent', {
        'machineId': machine.id,
        'type': 'contract_updated',
        'details': {'serviceMode': selected},
        'reason': 'Administrator changed service agreement',
        'idempotencyKey': DateTime.now().microsecondsSinceEpoch.toRadixString(
          16,
        ),
      });
    } on FirebaseException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              firestoreActionError(error, 'Updating the machine arrangement'),
            ),
          ),
        );
      }
    }
  }

  Future<void> _editDepartment(
    BuildContext context,
    _MachineRecord machine,
  ) async {
    final controller = TextEditingController(
      text: '${machine.data()['department'] ?? ''}',
    );
    final department = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Machine department'),
        content: TextField(
          controller: controller,
          maxLength: 150,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Department (optional)',
            hintText: 'For example, Accounts or IT',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (department == null) return;
    try {
      await callFsmBackend('machineUpsert', {
        'machine': {'id': machine.id, 'department': department},
      });
    } on FirebaseException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              firestoreActionError(error, 'Updating the machine department'),
            ),
          ),
        );
      }
    }
  }

  Future<void> _moveMachineToTrash(
    BuildContext context,
    _MachineRecord machine,
  ) async {
    final data = machine.data();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Move machine to Trash?'),
        content: Text(
          '${data['model'] ?? 'Machine'} · S/N ${data['serialNumber'] ?? machine.id} can be restored for 60 days.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Move to Trash'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await TrashArchiveService.moveToTrash(
        sourceCollection: 'machines',
        sourceId: machine.id,
        itemType: 'machine',
        displayName: data['model'] as String? ?? 'Machine',
        displayDetails:
            '${data['customerName'] ?? 'Customer'} · S/N ${data['serialNumber'] ?? machine.id}',
        administratorUid: widget.administratorUid,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Machine moved to Trash.')),
        );
      }
    } on StateError catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('${error.message}')));
      }
    } on FirebaseException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Could not move this machine to Trash: ${error.message ?? error.code}',
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<_MachineRecord>>(
    stream: _watchMachines(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Center(
          child: Text('Machine register could not be loaded.'),
        );
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final allMachines = snapshot.data!
          .where((machine) => machine.data()['isDeleted'] != true)
          .toList();
      final query = _search.text.trim().toLowerCase();
      final machines = allMachines.where((machine) {
        final data = machine.data();
        final mode = data['serviceMode'] == 'amc' ? 'amc' : 'on_call';
        if (_basisFilter != 'all' && mode != _basisFilter) return false;
        if (query.isEmpty) return true;
        return [
          data['customerName'],
          data['model'],
          data['serialNumber'],
          data['siteAddress'],
          data['location'],
          data['department'],
          data['customerId'],
        ].whereType<Object>().join(' ').toLowerCase().contains(query);
      }).toList();
      final byOrganization = <String, List<_MachineRecord>>{};
      for (final machine in machines) {
        final data = machine.data();
        final name = '${data['customerName'] ?? 'Customer'}'.trim();
        final organizationId = '${data['customerId'] ?? ''}'.trim();
        final key = organizationId.isEmpty
            ? name.toLowerCase()
            : organizationId;
        byOrganization.putIfAbsent(key, () => []).add(machine);
      }
      final organizations = byOrganization.entries.toList()
        ..sort((a, b) {
          final left = '${a.value.first.data()['customerName'] ?? ''}';
          final right = '${b.value.first.data()['customerName'] ?? ''}';
          return left.toLowerCase().compareTo(right.toLowerCase());
        });
      final amcCount = allMachines
          .where((machine) => machine.data()['serviceMode'] == 'amc')
          .length;
      final onCallCount = allMachines.length - amcCount;
      final colorScheme = Theme.of(context).colorScheme;
      final screenWidth = MediaQuery.sizeOf(context).width;
      final metricWidth = screenWidth < 620
          ? (screenWidth - 48) / 2
          : screenWidth < 1000
          ? (screenWidth - 64) / 3
          : 220.0;
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  colorScheme.primaryContainer,
                  colorScheme.secondaryContainer,
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 18,
              runSpacing: 16,
              children: [
                SizedBox(
                  width: screenWidth - 80 < 650 ? screenWidth - 80 : 650,
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 26,
                        backgroundColor: colorScheme.primary,
                        foregroundColor: colorScheme.onPrimary,
                        child: const Icon(Icons.precision_manufacturing),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'ASSET REGISTER',
                              style: Theme.of(context).textTheme.labelMedium
                                  ?.copyWith(
                                    letterSpacing: 1.2,
                                    fontWeight: FontWeight.w800,
                                  ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Machines by customer',
                              style: Theme.of(context).textTheme.headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(height: 3),
                            const Text(
                              'Explore assets, service coverage and each machine’s repair history.',
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                FilledButton.icon(
                  onPressed: () => _addMachine(context),
                  icon: const Icon(Icons.add),
                  label: const Text('Add machine'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _MachineMetricCard(
                width: metricWidth,
                label: 'Registered machines',
                value: '${allMachines.length}',
                icon: Icons.devices_other_outlined,
                selected: _basisFilter == 'all',
                onTap: () => setState(() => _basisFilter = 'all'),
              ),
              _MachineMetricCard(
                width: metricWidth,
                label: 'Customer organizations',
                value: '${byOrganization.length}',
                icon: Icons.apartment_outlined,
                onTap: () => setState(() => _basisFilter = 'all'),
              ),
              _MachineMetricCard(
                width: metricWidth,
                label: 'Under AMC',
                value: '$amcCount',
                icon: Icons.event_repeat_outlined,
                selected: _basisFilter == 'amc',
                onTap: () => setState(() => _basisFilter = 'amc'),
              ),
              _MachineMetricCard(
                width: metricWidth,
                label: 'On-call service',
                value: '$onCallCount',
                icon: Icons.build_circle_outlined,
                selected: _basisFilter == 'on_call',
                onTap: () => setState(() => _basisFilter = 'on_call'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText: 'Search customer, model, serial number or site',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear search',
                              onPressed: () {
                                _search.clear();
                                setState(() {});
                              },
                              icon: const Icon(Icons.close),
                            ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      filled: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'SERVICE PLAN',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          letterSpacing: 1,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      ChoiceChip(
                        label: const Text('All machines'),
                        selected: _basisFilter == 'all',
                        onSelected: (_) => setState(() => _basisFilter = 'all'),
                      ),
                      ChoiceChip(
                        avatar: const Icon(
                          Icons.event_repeat_outlined,
                          size: 17,
                        ),
                        label: const Text('AMC'),
                        selected: _basisFilter == 'amc',
                        onSelected: (_) => setState(() => _basisFilter = 'amc'),
                      ),
                      ChoiceChip(
                        avatar: const Icon(Icons.build_outlined, size: 17),
                        label: const Text('On-call'),
                        selected: _basisFilter == 'on_call',
                        onSelected: (_) =>
                            setState(() => _basisFilter = 'on_call'),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${machines.length} machine${machines.length == 1 ? '' : 's'} · ${organizations.length} organization${organizations.length == 1 ? '' : 's'}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (machines.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 36),
              child: _EmptyWorkState(
                title: allMachines.isEmpty
                    ? 'Your machine register is ready'
                    : 'No machines match this view',
                message: allMachines.isEmpty
                    ? 'Add a customer machine or complete a service report. Incoming service calls and engineer reports are also linked to this register.'
                    : 'Clear the search or choose another service plan to see more machines.',
              ),
            ),
          for (final organization in organizations)
            Builder(
              builder: (context) {
                final assets = organization.value.toList()
                  ..sort((a, b) {
                    final left = '${a.data()['serialNumber'] ?? ''}'.trim();
                    final right = '${b.data()['serialNumber'] ?? ''}'.trim();
                    if (left.isEmpty != right.isEmpty) {
                      return left.isEmpty ? 1 : -1;
                    }
                    final serialOrder = left.toLowerCase().compareTo(
                      right.toLowerCase(),
                    );
                    return serialOrder != 0
                        ? serialOrder
                        : '${a.data()['model'] ?? ''}'.toLowerCase().compareTo(
                            '${b.data()['model'] ?? ''}'.toLowerCase(),
                          );
                  });
                final name =
                    '${assets.first.data()['customerName'] ?? 'Customer'}';
                final amc = assets
                    .where((asset) => asset.data()['serviceMode'] == 'amc')
                    .length;
                final address =
                    '${assets.first.data()['siteAddress'] ?? assets.first.data()['location'] ?? ''}'
                        .trim();
                return Card(
                  margin: const EdgeInsets.only(top: 12),
                  clipBehavior: Clip.antiAlias,
                  child: ExpansionTile(
                    key: PageStorageKey('machine-org-${organization.key}'),
                    initiallyExpanded: organizations.length == 1,
                    tilePadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 5,
                    ),
                    childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    leading: CircleAvatar(
                      backgroundColor: colorScheme.secondaryContainer,
                      foregroundColor: colorScheme.onSecondaryContainer,
                      child: const Icon(Icons.apartment_outlined),
                    ),
                    title: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Wrap(
                        spacing: 7,
                        runSpacing: 4,
                        children: [
                          _MachineTag(
                            icon: Icons.devices_other_outlined,
                            label:
                                '${assets.length} machine${assets.length == 1 ? '' : 's'}',
                          ),
                          if (amc > 0)
                            _MachineTag(
                              icon: Icons.event_repeat_outlined,
                              label: '$amc AMC',
                            ),
                          if (assets.length - amc > 0)
                            _MachineTag(
                              icon: Icons.build_outlined,
                              label: '${assets.length - amc} on-call',
                            ),
                          if (address.isNotEmpty)
                            _MachineTag(
                              icon: Icons.place_outlined,
                              label: address,
                            ),
                        ],
                      ),
                    ),
                    children: [
                      for (final machine in assets)
                        _MachineAssetCard(
                          machine: machine,
                          onEditDepartment: () =>
                              _editDepartment(context, machine),
                          onHistory: () => showMachineHistory(
                            context,
                            machineId: machine.id,
                            details: machine.data(),
                          ),
                          onChangePlan: () =>
                              _changeServiceMode(context, machine),
                          onDownloadQr: () => _downloadQrLabel(
                            context,
                            machine.id,
                            machine.data(),
                          ),
                          onTrash: () => _moveMachineToTrash(context, machine),
                        ),
                    ],
                  ),
                );
              },
            ),
        ],
      );
    },
  );
}

class _MachineMetricCard extends StatelessWidget {
  const _MachineMetricCard({
    required this.width,
    required this.label,
    required this.value,
    required this.icon,
    required this.onTap,
    this.selected = false,
  });

  final double width;
  final String label;
  final String value;
  final IconData icon;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: Card(
        margin: EdgeInsets.zero,
        color: selected ? scheme.primaryContainer : null,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: selected
                      ? scheme.primary.withValues(alpha: .12)
                      : scheme.surfaceContainerHighest,
                  foregroundColor: scheme.primary,
                  child: Icon(icon),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        value,
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(fontWeight: FontWeight.w900),
                      ),
                      Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: scheme.outline),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MachineTag extends StatelessWidget {
  const _MachineTag({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(maxWidth: 280),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(99),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14),
        const SizedBox(width: 4),
        Flexible(
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    ),
  );
}

class _MachineAssetCard extends StatelessWidget {
  const _MachineAssetCard({
    required this.machine,
    required this.onEditDepartment,
    required this.onHistory,
    required this.onChangePlan,
    required this.onDownloadQr,
    required this.onTrash,
  });

  final _MachineRecord machine;
  final VoidCallback onEditDepartment;
  final VoidCallback onHistory;
  final VoidCallback onChangePlan;
  final VoidCallback onDownloadQr;
  final VoidCallback onTrash;

  @override
  Widget build(BuildContext context) {
    final data = machine.data();
    final scheme = Theme.of(context).colorScheme;
    final model = '${data['model'] ?? ''}'.trim();
    final serial = '${data['serialNumber'] ?? ''}'.trim();
    final address =
        '${data['siteAddress'] ?? data['location'] ?? 'Site not recorded'}'
            .trim();
    final isAmc = data['serviceMode'] == 'amc';
    final serviceColor = isAmc ? scheme.tertiary : scheme.primary;
    return Card(
      margin: const EdgeInsets.only(top: 8),
      color: scheme.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onHistory,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: scheme.primaryContainer,
                foregroundColor: scheme.onPrimaryContainer,
                child: const Icon(Icons.print_outlined),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      model.isEmpty ? 'Machine model not recorded' : model,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 5,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          serial.isEmpty
                              ? 'Serial not recorded'
                              : 'S/N $serial',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: serviceColor.withValues(alpha: .12),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            isAmc ? 'AMC COVER' : 'ON-CALL',
                            style: TextStyle(
                              color: serviceColor,
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              letterSpacing: .5,
                            ),
                          ),
                        ),
                        Text(
                          address,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        if ('${data['department'] ?? ''}'.trim().isNotEmpty)
                          _MachineTag(
                            icon: Icons.business_center_outlined,
                            label: 'Department · ${data['department']}',
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              TextButton.icon(
                onPressed: onHistory,
                icon: const Icon(Icons.history, size: 18),
                label: const Text('History'),
              ),
              PopupMenuButton<String>(
                tooltip: 'Machine actions',
                onSelected: (action) {
                  if (action == 'department') onEditDepartment();
                  if (action == 'basis') onChangePlan();
                  if (action == 'qr') onDownloadQr();
                  if (action == 'trash') onTrash();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'department',
                    child: ListTile(
                      leading: Icon(Icons.business_center_outlined),
                      title: Text('Edit department'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  PopupMenuItem(
                    value: 'basis',
                    child: ListTile(
                      leading: Icon(Icons.swap_horiz),
                      title: Text('Change service plan'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  PopupMenuItem(
                    value: 'qr',
                    child: ListTile(
                      leading: Icon(Icons.qr_code_2),
                      title: Text('Download QR label'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                  PopupMenuItem(
                    value: 'trash',
                    child: ListTile(
                      leading: Icon(Icons.delete_outline),
                      title: Text('Move to Trash'),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddMachineDialog extends StatefulWidget {
  const _AddMachineDialog({required this.administratorUid});
  final String administratorUid;

  @override
  State<_AddMachineDialog> createState() => _AddMachineDialogState();
}

class _AddMachineDialogState extends State<_AddMachineDialog> {
  final _customer = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _address = TextEditingController();
  final _department = TextEditingController();
  final _model = TextEditingController();
  final _serial = TextEditingController();
  String _serviceMode = 'on_call';
  bool _saving = false;

  @override
  void dispose() {
    _customer.dispose();
    _phone.dispose();
    _email.dispose();
    _address.dispose();
    _department.dispose();
    _model.dispose();
    _serial.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_customer.text.trim().isEmpty || _address.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Enter the organization name and installed site address.',
          ),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    final db = FirebaseFirestore.instance;
    try {
      final customerId = await upsertCustomerRecord(
        database: db,
        administratorUid: widget.administratorUid,
        matchOrganizationSite: true,
        customer: {
          'name': _customer.text.trim(),
          'phone': _phone.text.trim(),
          'email': _email.text.trim(),
          'siteAddress': _address.text.trim(),
        },
      );
      final machineRef = await registerMachine(
        database: db,
        customerId: customerId,
        administratorUid: widget.administratorUid,
        preferredId: 'manual_${DateTime.now().microsecondsSinceEpoch}',
        details: {
          'customerName': _customer.text.trim(),
          'siteAddress': _address.text.trim(),
          if (_department.text.trim().isNotEmpty)
            'department': _department.text.trim(),
          if (_model.text.trim().isNotEmpty) 'model': _model.text.trim(),
          if (_serial.text.trim().isNotEmpty)
            'serialNumber': _serial.text.trim(),
          'serviceMode': _serviceMode,
        },
      );
      if (mounted) {
        await _downloadQrLabel(context, machineRef.id, {
          'model': _model.text.trim(),
          'customerName': _customer.text.trim(),
          'serialNumber': _serial.text.trim(),
        });
        if (mounted) Navigator.pop(context);
      }
    } on StateError catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
    } on FirebaseException catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              firestoreActionError(error, 'Saving the machine record'),
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add customer machine'),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _field(_customer, 'Customer name'),
            _field(_phone, 'Phone', required: false),
            _field(_email, 'Email', required: false),
            _field(_address, 'Installed site address'),
            _field(_department, 'Department', required: false),
            _field(_model, 'Machine model', required: false),
            _field(_serial, 'Serial number', required: false),
            DropdownButtonFormField<String>(
              value: _serviceMode,
              decoration: const InputDecoration(
                labelText: 'Service arrangement',
              ),
              items: const [
                DropdownMenuItem(value: 'amc', child: Text('AMC')),
                DropdownMenuItem(value: 'on_call', child: Text('On-call')),
              ],
              onChanged: (value) =>
                  setState(() => _serviceMode = value ?? 'on_call'),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton.icon(
        onPressed: _saving ? null : _save,
        icon: const Icon(Icons.qr_code_2),
        label: const Text('Save and make QR label'),
      ),
    ],
  );
}

Future<void> _downloadQrLabel(
  BuildContext context,
  String machineId,
  Map<String, dynamic> machine,
) async {
  final qrUrl = 'https://echelbee.in/?machine=$machineId#service-call';
  final pdf = pw.Document();
  pdf.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a6,
      margin: const pw.EdgeInsets.all(18),
      build: (_) => pw.Center(
        child: pw.Column(
          mainAxisAlignment: pw.MainAxisAlignment.center,
          children: [
            pw.Text(
              'ECH EL BEE SERVICE',
              style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              '${machine['model'] ?? 'Machine'} · S/N ${machine['serialNumber'] ?? machineId}',
              textAlign: pw.TextAlign.center,
              style: const pw.TextStyle(fontSize: 9),
            ),
            pw.SizedBox(height: 12),
            pw.BarcodeWidget(
              barcode: pw.Barcode.qrCode(),
              data: qrUrl,
              width: 155,
              height: 155,
            ),
            pw.SizedBox(height: 8),
            pw.Text(
              'Scan to request service',
              style: const pw.TextStyle(fontSize: 10),
            ),
            pw.Text(
              '${machine['customerName'] ?? ''}',
              style: const pw.TextStyle(fontSize: 8),
            ),
          ],
        ),
      ),
    ),
  );
  try {
    final bytes = await pdf.save();
    if (!context.mounted) return;
    await saveAndOfferPdf(context, name: 'Machine_QR_$machineId', bytes: bytes);
    if (context.mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Printable QR label saved to Downloads.')),
      );
  } catch (_) {
    if (context.mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save the QR label.')),
      );
  }
}

Future<void> _downloadPdf(
  BuildContext context,
  String base64Content,
  String filename,
) async {
  await saveAndOfferPdf(
    context,
    name: filename,
    bytes: Uint8List.fromList(base64Decode(base64Content)),
  );
}

class _ReportTemplatesPanel extends StatelessWidget {
  const _ReportTemplatesPanel();

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Blank report forms',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          const Text(
            'Download the original fillable forms for printing or offline use.',
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => _downloadAssetPdf(
                  context,
                  'assets/report_templates/service_call_blank_fillable.pdf',
                  'Service_Call_Report_Blank',
                ),
                icon: const Icon(Icons.download_outlined),
                label: const Text('Service call form'),
              ),
              OutlinedButton.icon(
                onPressed: () => _downloadAssetPdf(
                  context,
                  'assets/report_templates/installation_blank_fillable.pdf',
                  'Installation_Report_Blank',
                ),
                icon: const Icon(Icons.download_outlined),
                label: const Text('Installation form'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

Future<void> _downloadAssetPdf(
  BuildContext context,
  String assetPath,
  String filename,
) async {
  try {
    final asset = await rootBundle.load(assetPath);
    if (!context.mounted) return;
    await saveAndOfferPdf(
      context,
      name: filename,
      bytes: asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes),
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$filename.pdf saved to Downloads.')),
      );
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('The report form could not be downloaded.'),
        ),
      );
    }
  }
}

class _StatsStrip extends StatelessWidget {
  const _StatsStrip({required this.values, this.onTap});
  final List<(String, String, IconData)> values;
  final ValueChanged<String>? onTap;

  @override
  Widget build(BuildContext context) => Row(
    children: values
        .map(
          (item) => Expanded(
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap == null ? null : () => onTap!(item.$1),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        item.$3,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        item.$2,
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      Text(
                        item.$1,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        )
        .toList(),
  );
}

class _InfoNote extends StatelessWidget {
  const _InfoNote({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.secondaryContainer,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: Theme.of(context).colorScheme.onSecondaryContainer,
      ),
    ),
  );
}

class _EmptyWorkState extends StatelessWidget {
  const _EmptyWorkState({required this.title, required this.message});
  final String title;
  final String message;
  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.assignment_outlined,
          size: 42,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(height: 10),
        Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(message, textAlign: TextAlign.center),
      ],
    ),
  );
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Chip(
    label: Text(
      text,
      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
    ),
    visualDensity: VisualDensity.compact,
    padding: EdgeInsets.zero,
  );
}

class _DetailLine extends StatelessWidget {
  const _DetailLine(this.label, this.value);
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 132,
          child: Text(label, style: Theme.of(context).textTheme.bodySmall),
        ),
        Expanded(child: Text(value)),
      ],
    ),
  );
}

bool _closed(Object? status) =>
    const {'completed', 'closed', 'cancelled'}.contains(status);

String _workTypeLabel(String value) =>
    value == 'installation' ? 'Installation' : 'Service call';

String _statusLabel(String value) => switch (value) {
  'unassigned' => 'Awaiting assignment',
  'assigned' => 'Assigned',
  'in_progress' => 'In progress',
  'on_hold' => 'On hold',
  'completed' => 'Completed',
  'closed' => 'Closed',
  'cancelled' => 'Cancelled',
  _ => value,
};

List<(String, String)> _fieldReportSummary(Map<String, dynamic> report) {
  final values = report['templateValues'] is Map
      ? Map<String, dynamic>.from(report['templateValues'] as Map)
      : const <String, dynamic>{};
  final lines = <(String, String)>[];
  void add(String label, Object? value) {
    final text = value?.toString().trim() ?? '';
    if (text.isNotEmpty) {
      lines.add((
        label,
        text.length > 240 ? '${text.substring(0, 239)}…' : text,
      ));
    }
  }

  add('Customer', values['CustomerName'] ?? report['customerName']);
  add(
    'Problem / symptom',
    values['SymptomDescription'] ??
        values['CallReason'] ??
        report['problemFound'],
  );
  add('Cause', values['CauseDescription']);
  add('Work performed', values['ActionDescription'] ?? report['workPerformed']);
  add('Machine model', values['Model']);
  add('Machine serial', values['MachineSerialNumber']);
  add('Engineer', values['EngineerTechnicianName'] ?? report['engineerName']);
  add('Parts recorded', report['partsUsed']);
  add('Meter readings', report['meterReadings']);
  if (report['physicalSignaturePending'] == true) {
    add('Customer signature', 'Physical signature copy pending');
  } else if ((report['customerSignatureBase64'] as String? ?? '').isNotEmpty) {
    add('Customer signature', 'Captured');
  }
  add('Submitted', report['submittedAt']);
  return lines;
}

DateTime? _timeValue(Object? value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is String) return DateTime.tryParse(value);
  if (value is Map && value['__fsmFirestoreType'] == 'timestamp') {
    return DateTime.tryParse('${value['value'] ?? ''}');
  }
  return null;
}

String _formatTime(Object? value) {
  final date = _timeValue(value);
  if (date == null) return 'Not set';
  final local = date.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(local.day)}/${two(local.month)}/${local.year} ${two(local.hour)}:${two(local.minute)}';
}

Future<Set<String>> _primaryUsersOnApprovedLeave(DateTime date) async {
  String two(int value) => value.toString().padLeft(2, '0');
  final dayKey = '${date.year}-${two(date.month)}-${two(date.day)}';
  final requests = await const PrimaryDataStore().query(
    collectionPath: 'leaveRequests',
    filters: const [
      {'field': 'status', 'operator': '==', 'value': 'approved'},
    ],
    limit: 500,
  );
  return {
    for (final request in requests)
      if (((request['data'] as Map?)?['userId']) is String &&
          ((request['data'] as Map?)?['startDate']) is String &&
          ((request['data'] as Map?)?['endDate']) is String &&
          (((request['data'] as Map)['startDate']) as String).compareTo(
                dayKey,
              ) <=
              0 &&
          (((request['data'] as Map)['endDate']) as String).compareTo(dayKey) >=
              0)
        ((request['data'] as Map)['userId']) as String,
  };
}

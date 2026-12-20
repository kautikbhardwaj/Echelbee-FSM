import 'pdf_download.dart';

import 'dart:async';
import 'dart:typed_data';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'fsm_backend.dart';
import 'primary_data_store.dart';
import 'workflow_portal.dart';
import 'workflow_insights.dart';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:excel/excel.dart' show Excel, TextCellValue;
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:url_launcher/url_launcher.dart';

import 'firestore_error_messages.dart';
import 'attendance_policy.dart';
import 'attendance_archive.dart';
import 'employee_lifecycle.dart';
import 'payroll_center.dart';
import 'payroll_payslip.dart';
import 'sales_center.dart';
import 'marketing_dashboard.dart';
import 'trash_center.dart';
import 'location_fetch_requests.dart';
import 'location_policy.dart';

typedef AdminTabCallback = void Function(int index);

class AdminOverviewPage extends StatefulWidget {
  const AdminOverviewPage({
    super.key,
    required this.administratorName,
    required this.onOpenTab,
    required this.onOpenAttendance,
    required this.onOpenFieldOperations,
    required this.onOpenSalesCenter,
    required this.onOpenNotifications,
  });

  final String administratorName;
  final AdminTabCallback onOpenTab;
  final VoidCallback onOpenAttendance;
  final ValueChanged<String> onOpenFieldOperations;
  final VoidCallback onOpenSalesCenter;
  final VoidCallback onOpenNotifications;

  @override
  State<AdminOverviewPage> createState() => _AdminOverviewPageState();
}

class _AdminOverviewPageState extends State<AdminOverviewPage> {
  bool _workspaceHome = false;
  late Future<_AdminDashboardData> _data;
  _AdminDashboardData? _lastGoodData;
  Timer? _refreshTimer;
  String _loadedDay = '';

  @override
  void initState() {
    super.initState();
    _loadedDay = _todayKey();
    _data = _load();
    _refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      final day = _todayKey();
      if (day != _loadedDay) _loadedDay = day;
      _refresh();
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  Future<_AdminDashboardData> _load() async {
    final store = const PrimaryDataStore();
    final results = await Future.wait([
      _dashboardDocuments(store, 'users'),
      _dashboardDocuments(
        store,
        'attendance',
        filters: [
          {'field': 'workDate', 'operator': '==', 'value': _todayKey()},
        ],
        supplementFromFirestore: true,
      ),
      _dashboardDocuments(
        store,
        'leaveRequests',
        filters: [
          {'field': 'status', 'operator': '==', 'value': 'pending'},
        ],
      ),
      _dashboardDocuments(
        store,
        'lateArrivalPenaltyRequests',
        filters: [
          {'field': 'status', 'operator': '==', 'value': 'pending'},
        ],
      ),
    ]);
    final users = results[0];
    final attendance = results[1];
    final leave = results[2];
    int? supportAlertCount;
    try {
      supportAlertCount = (await _allPrimaryDocuments(
        store,
        'supportAlerts',
        filters: [
          {'field': 'status', 'operator': '==', 'value': 'open'},
        ],
      )).length;
    } catch (_) {
      // Keep the core dashboard available if the optional alert list is down.
    }
    final employees = users.where((doc) {
      final data = doc['data'] as Map<String, dynamic>? ?? const {};
      return currentEmployee(data) && data['accountStatus'] == 'active';
    }).toList();
    final checkIns = <String>{};
    final checkOuts = <String>{};
    for (final event in attendance) {
      final data = event['data'] as Map<String, dynamic>? ?? const {};
      if (data['voided'] == true) continue;
      final uid = data['userId'] as String?;
      if (uid == null) continue;
      if (data['eventType'] == 'checkIn') checkIns.add(uid);
      if (data['eventType'] == 'checkOut') checkOuts.add(uid);
    }
    final dashboard = _AdminDashboardData(
      employees: employees.length,
      checkedIn: checkIns.length,
      stillCheckedIn: checkIns.difference(checkOuts).length,
      pendingLeave: leave.length,
      pendingLatePenalties: results[3].length,
      supportAlerts: supportAlertCount ?? 0,
      supportAlertsAvailable: supportAlertCount != null,
    );
    _lastGoodData = dashboard;
    return dashboard;
  }

  void _refresh() => setState(() {
    _data = _load();
  });

  @override
  Widget build(BuildContext context) => FutureBuilder<_AdminDashboardData>(
    future: _data,
    builder: (context, snapshot) {
      final data = snapshot.data ?? _lastGoodData;
      return RefreshIndicator(
        onRefresh: () async => _refresh(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.insights_outlined),
                    label: Text('Insights'),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.apps_outlined),
                    label: Text('Workspace'),
                  ),
                ],
                selected: {_workspaceHome},
                onSelectionChanged: (selection) =>
                    setState(() => _workspaceHome = selection.first),
              ),
            ),
            const SizedBox(height: 10),
            if (_workspaceHome) ...[
              _DashboardHero(
                administratorName: widget.administratorName,
                date: _todayKey(),
                onRefresh: _refresh,
                onOpenAttendance: widget.onOpenAttendance,
                onOpenFieldWork: () => widget.onOpenFieldOperations('All'),
                employeeCount: data?.employees,
                checkedIn: data?.checkedIn,
              ),
              const SizedBox(height: 14),
              _AdminWorkspaceLauncher(onOpenTab: widget.onOpenTab),
              const SizedBox(height: 14),
              if (data != null)
                LayoutBuilder(
                  builder: (context, constraints) {
                    final hrm = _AdminHrmSummary(
                      data: data,
                      onOpenTab: widget.onOpenTab,
                      onOpenAttendance: widget.onOpenAttendance,
                      onOpenNotifications: widget.onOpenNotifications,
                    );
                    final fieldWork = _AdminFieldWorkSummary(
                      onOpen: widget.onOpenFieldOperations,
                    );
                    if (constraints.maxWidth < 980) {
                      return Column(
                        children: [hrm, const SizedBox(height: 14), fieldWork],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: hrm),
                        const SizedBox(width: 14),
                        Expanded(child: fieldWork),
                      ],
                    );
                  },
                ),
              if (data == null && !snapshot.hasError)
                const Center(child: CircularProgressIndicator()),
              if (snapshot.hasError && data == null)
                _AdminNotice(
                  text: snapshot.error is FirebaseException
                      ? firestoreActionError(
                          snapshot.error as FirebaseException,
                          'Loading dashboard data',
                        )
                      : 'Dashboard data could not be loaded. Check your connection and Admin access.',
                  isError: true,
                ),
            ] else ...[
              LayoutBuilder(
                builder: (context, constraints) {
                  final hero = _DashboardHero(
                    administratorName: widget.administratorName,
                    date: _todayKey(),
                    onRefresh: _refresh,
                    onOpenAttendance: widget.onOpenAttendance,
                    onOpenFieldWork: () => widget.onOpenFieldOperations('All'),
                    employeeCount: data?.employees,
                    checkedIn: data?.checkedIn,
                  );
                  final marketing = AdminMarketingSummary(
                    onOpen: widget.onOpenSalesCenter,
                    administratorUid:
                        FirebaseAuth.instance.currentUser?.uid ?? '',
                  );
                  final sales = AdminSalesSummary(
                    onOpen: widget.onOpenSalesCenter,
                  );
                  if (constraints.maxWidth < 1500) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        hero,
                        const SizedBox(height: 8),
                        _AdminQuickTools(onOpenTab: widget.onOpenTab),
                        const SizedBox(height: 8),
                        marketing,
                        sales,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 2,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            hero,
                            const SizedBox(height: 8),
                            _AdminQuickTools(onOpenTab: widget.onOpenTab),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            marketing,
                            const SizedBox(height: 8),
                            sales,
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
              if (snapshot.hasError && data == null) ...[
                _AdminNotice(
                  text: snapshot.error is FirebaseException
                      ? firestoreActionError(
                          snapshot.error as FirebaseException,
                          'Loading dashboard data',
                        )
                      : 'Dashboard data could not be loaded. Check your connection and Admin access.',
                  isError: true,
                ),
                const SizedBox(height: 12),
              ],
              if (data == null && !snapshot.hasError) ...[
                const SizedBox(height: 28),
                const Center(child: CircularProgressIndicator()),
              ],
              if (data != null) ...[
                StreamBuilder<List<Map<String, dynamic>>>(
                  stream: const PrimaryDataStore().watchQuery(
                    collectionPath: 'lateArrivalPenaltyRequests',
                    filters: [
                      {'field': 'status', 'operator': '==', 'value': 'pending'},
                    ],
                  ),
                  builder: (context, pendingSnapshot) {
                    final count = pendingSnapshot.data?.length ?? 0;
                    if (count == 0) return const SizedBox.shrink();
                    return Card(
                      color: Theme.of(context).colorScheme.tertiaryContainer,
                      child: ListTile(
                        leading: const Icon(Icons.rule_folder_outlined),
                        title: Text(
                          '$count late-arrival deduction(s) need review',
                        ),
                        subtitle: const Text(
                          'No leave or payroll deduction is applied until you approve.',
                        ),
                        trailing: const Icon(Icons.arrow_forward),
                        onTap: () => widget.onOpenTab(2),
                      ),
                    );
                  },
                ),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final hrm = _AdminHrmSummary(
                      data: data,
                      onOpenTab: widget.onOpenTab,
                      onOpenAttendance: widget.onOpenAttendance,
                      onOpenNotifications: widget.onOpenNotifications,
                    );
                    final fieldWork = _AdminFieldWorkSummary(
                      onOpen: widget.onOpenFieldOperations,
                    );
                    if (constraints.maxWidth < 980) {
                      return Column(
                        children: [hrm, const SizedBox(height: 14), fieldWork],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: hrm),
                        const SizedBox(width: 14),
                        Expanded(child: fieldWork),
                      ],
                    );
                  },
                ),
                if (!data.supportAlertsAvailable) ...[
                  const SizedBox(height: 8),
                  const _AdminNotice(
                    text: 'Support alert counts are unavailable until the updated Firestore rules are published.',
                  ),
                ],
              ],
            ],
          ],
        ),
      );
    },
  );
}

Future<List<Map<String, dynamic>>> _allPrimaryDocuments(
  PrimaryDataStore store,
  String collectionPath, {
  List<Map<String, dynamic>> filters = const [],
}) async {
  final rows = <Map<String, dynamic>>[];
  var offset = 0;
  while (true) {
    final page = await store.query(
      collectionPath: collectionPath,
      filters: filters,
      limit: 500,
      offset: offset,
    );
    rows.addAll(page);
    if (page.length < 500) return rows;
    offset += page.length;
  }
}

Future<List<Map<String, dynamic>>> _dashboardDocuments(
  PrimaryDataStore store,
  String collectionPath, {
  List<Map<String, dynamic>> filters = const [],
  bool supplementFromFirestore = false,
}) async {
  List<Map<String, dynamic>> primary;
  try {
    primary = await _allPrimaryDocuments(
      store,
      collectionPath,
      filters: filters,
    );
  } catch (_) {
    return _firestoreDashboardDocuments(collectionPath, filters);
  }
  if (!supplementFromFirestore) return primary;

  try {
    final fallback = await _firestoreDashboardDocuments(
      collectionPath,
      filters,
    );
    // Attendance is written directly to Firestore by the app. Prefer that
    // source for same-day punch counts; MilesWeb may receive its mirror later.
    final byPath = <String, Map<String, dynamic>>{
      for (final row in primary) '${row['path']}': row,
      for (final row in fallback) '${row['path']}': row,
    };
    return byPath.values.toList(growable: false);
  } catch (_) {
    return primary;
  }
}

Future<List<Map<String, dynamic>>> _firestoreDashboardDocuments(
  String collectionPath,
  List<Map<String, dynamic>> filters,
) async {
  Query<Map<String, dynamic>> query = FirebaseFirestore.instance.collection(
    collectionPath,
  );
  for (final filter in filters) {
    if (filter['operator'] != '==') {
      throw ArgumentError('Dashboard fallback supports equality filters only.');
    }
    query = query.where(filter['field'] as String, isEqualTo: filter['value']);
  }
  final rows = <Map<String, dynamic>>[];
  DocumentSnapshot<Map<String, dynamic>>? cursor;
  while (true) {
    var pageQuery = query.orderBy(FieldPath.documentId).limit(500);
    if (cursor != null) pageQuery = pageQuery.startAfterDocument(cursor);
    final page = await pageQuery.get();
    rows.addAll(
      page.docs.map(
        (doc) => {
          'id': doc.id,
          'path': '$collectionPath/${doc.id}',
          'data': doc.data(),
        },
      ),
    );
    if (page.docs.length < 500) return rows;
    cursor = page.docs.last;
  }
}

class _AdminDashboardData {
  const _AdminDashboardData({
    required this.employees,
    required this.checkedIn,
    required this.stillCheckedIn,
    required this.pendingLeave,
    required this.pendingLatePenalties,
    required this.supportAlerts,
    required this.supportAlertsAvailable,
  });

  final int employees;
  final int checkedIn;
  final int stillCheckedIn;
  final int pendingLeave;
  final int pendingLatePenalties;
  final int supportAlerts;
  final bool supportAlertsAvailable;
}

class _AdminQuickTools extends StatelessWidget {
  const _AdminQuickTools({required this.onOpenTab});
  final AdminTabCallback onOpenTab;

  static const _tools = <(String, IconData, int)>[
    ('Attendance approval', Icons.approval_outlined, 9),
    ('Machines', Icons.print_outlined, 8),
    ('Team location', Icons.location_searching_outlined, 6),
    ('Communications', Icons.forum_outlined, 5),
    ('Payroll', Icons.payments_outlined, 7),
    ('Leave requests', Icons.event_note_outlined, 2),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (title, icon, tab) in _tools)
          ActionChip(
            avatar: Icon(icon, size: 17, color: scheme.primary),
            label: Text(title),
            visualDensity: VisualDensity.compact,
            onPressed: () => onOpenTab(tab),
          ),
      ],
    );
  }
}

class _AdminWorkspaceLauncher extends StatelessWidget {
  const _AdminWorkspaceLauncher({required this.onOpenTab});

  final AdminTabCallback onOpenTab;

  static const _items = <(String, String, IconData, int)>[
    ('Dashboard', 'Today at a glance', Icons.dashboard_outlined, 0),
    ('Employees', 'Team and attendance', Icons.people_outline, 1),
    ('Leave', 'Requests and balances', Icons.event_note_outlined, 2),
    ('Field Work', 'Service and installation', Icons.handyman_outlined, 3),
    ('Sales', 'Leads, tenders and quotes', Icons.auto_graph_rounded, 4),
    ('Communications', 'Calls and messages', Icons.forum_outlined, 5),
    (
      'Location Tracking',
      'Team location and routes',
      Icons.location_searching_outlined,
      6,
    ),
    ('More', 'Payroll and administration', Icons.grid_view_rounded, 7),
    ('Machines', 'Customer machine records', Icons.print_outlined, 8),
    (
      'Attendance approval',
      'Review and regularize',
      Icons.approval_outlined,
      9,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Your workspace',
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              'Open any area directly',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 1100
                    ? 5
                    : constraints.maxWidth >= 680
                    ? 4
                    : constraints.maxWidth >= 430
                    ? 3
                    : 2;
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: _items.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                    mainAxisExtent: 98,
                  ),
                  itemBuilder: (context, index) {
                    final (title, subtitle, icon, tab) = _items[index];
                    return Material(
                      color: scheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(16),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => onOpenTab(tab),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Icon(icon, color: scheme.primary, size: 22),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _AdminHrmSummary extends StatelessWidget {
  const _AdminHrmSummary({
    required this.data,
    required this.onOpenTab,
    required this.onOpenAttendance,
    required this.onOpenNotifications,
  });

  final _AdminDashboardData data;
  final AdminTabCallback onOpenTab;
  final VoidCallback onOpenAttendance;
  final VoidCallback onOpenNotifications;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final metrics = <(String, String, IconData, VoidCallback)>[
      (
        'Active employees',
        '${data.employees}',
        Icons.people_outline,
        () => onOpenTab(1),
      ),
      ('Punched in today', '${data.checkedIn}', Icons.login, onOpenAttendance),
      (
        'Still punched in',
        '${data.stillCheckedIn}',
        Icons.timelapse,
        onOpenAttendance,
      ),
      (
        'Leave to review',
        '${data.pendingLeave}',
        Icons.event_note_outlined,
        () => onOpenTab(2),
      ),
      (
        'Late penalties to review',
        '${data.pendingLatePenalties}',
        Icons.rule_folder_outlined,
        () => onOpenTab(2),
      ),
      (
        'Support alerts',
        data.supportAlertsAvailable ? '${data.supportAlerts}' : '—',
        Icons.support_agent_outlined,
        onOpenNotifications,
      ),
    ];

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.tertiaryContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    Icons.groups_2_outlined,
                    color: scheme.onTertiaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Employees & HRM',
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      Text(
                        'Team, attendance and leave',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                IconButton.filledTonal(
                  onPressed: () => onOpenTab(1),
                  tooltip: 'Open Employees',
                  icon: const Icon(Icons.arrow_forward_rounded),
                ),
              ],
            ),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 560 ? 3 : 2;
                const gap = 8.0;
                final width =
                    (constraints.maxWidth - gap * (columns - 1)) / columns;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: metrics.map((metric) {
                    return SizedBox(
                      width: width,
                      child: Material(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(13),
                        child: InkWell(
                          onTap: metric.$4,
                          borderRadius: BorderRadius.circular(13),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  metric.$3,
                                  size: 18,
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    metric.$1,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelMedium,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  metric.$2,
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _AdminFieldWorkSummary extends StatelessWidget {
  const _AdminFieldWorkSummary({required this.onOpen});

  final ValueChanged<String> onOpen;

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance.collection('serviceCalls').snapshots(),
    builder: (context, snapshot) {
      final scheme = Theme.of(context).colorScheme;
      final jobs =
          snapshot.data?.docs
              .where((job) => job.data()['isDeleted'] != true)
              .toList() ??
          const [];
      bool isClosed(String status) =>
          const {'completed', 'closed', 'cancelled'}.contains(status);
      bool isAssigned(Map<String, dynamic> data) {
        final assigned = data['assignedEngineerUids'];
        return (assigned is List && assigned.isNotEmpty) ||
            ((data['assignedToUid'] as String?)?.trim().isNotEmpty ?? false);
      }

      DateTime? dueDate(Object? value) => switch (value) {
        Timestamp timestamp => timestamp.toDate(),
        DateTime date => date,
        _ => null,
      };

      final openJobs = jobs.where((job) {
        final status = job.data()['status'] as String? ?? 'unassigned';
        return !isClosed(status);
      }).toList();
      final overdueJobs = openJobs.where((job) {
        final due = dueDate(job.data()['dueAt']);
        return due != null && due.isBefore(DateTime.now());
      });
      int countStatus(String status) =>
          jobs.where((job) => job.data()['status'] == status).length;
      final stats = <(String, int, IconData)>[
        ('All work orders', jobs.length, Icons.assignment_outlined),
        ('Open', openJobs.length, Icons.work_outline),
        (
          'Awaiting assignment',
          openJobs.where((job) {
            final data = job.data();
            return (data['status'] as String? ?? 'unassigned') ==
                    'unassigned' ||
                !isAssigned(data);
          }).length,
          Icons.person_search_outlined,
        ),
        ('Assigned', countStatus('assigned'), Icons.assignment_ind_outlined),
        ('In progress', countStatus('in_progress'), Icons.engineering_outlined),
        ('Overdue', overdueJobs.length, Icons.timer_off_outlined),
        ('On hold', countStatus('on_hold'), Icons.pause_circle_outline),
        (
          'Completed',
          countStatus('completed') + countStatus('closed'),
          Icons.task_alt_outlined,
        ),
        (
          'Service calls',
          jobs.where((job) => job.data()['workType'] == 'service').length,
          Icons.build_outlined,
        ),
        (
          'Installations',
          jobs.where((job) => job.data()['workType'] == 'installation').length,
          Icons.precision_manufacturing_outlined,
        ),
      ];

      return Card(
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 520;
                  return Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          Icons.handyman_outlined,
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Field Work',
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                            Text(
                              'Service calls and installations · live overview',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      if (compact)
                        IconButton.filledTonal(
                          onPressed: () => onOpen('All'),
                          tooltip: 'Open Field Work',
                          icon: const Icon(Icons.arrow_forward_rounded),
                        )
                      else
                        FilledButton.tonalIcon(
                          onPressed: () => onOpen('All'),
                          icon: const Icon(Icons.arrow_forward_rounded),
                          label: const Text('Open Field Work'),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 14),
              if (snapshot.hasError)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.errorContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    snapshot.error is FirebaseException
                        ? firestoreActionError(
                            snapshot.error as FirebaseException,
                            'Loading Field Work statistics',
                          )
                        : 'Field Work statistics could not be loaded. Check Firestore access.',
                    style: TextStyle(color: scheme.onErrorContainer),
                  ),
                )
              else if (!snapshot.hasData)
                const LinearProgressIndicator()
              else
                LayoutBuilder(
                  builder: (context, constraints) {
                    final columns = constraints.maxWidth >= 1100
                        ? 5
                        : constraints.maxWidth >= 640
                        ? 4
                        : 2;
                    final spacing = 8.0;
                    final width =
                        (constraints.maxWidth - spacing * (columns - 1)) /
                        columns;
                    return Wrap(
                      spacing: spacing,
                      runSpacing: spacing,
                      children: stats
                          .map(
                            (stat) => SizedBox(
                              width: width,
                              child: Material(
                                color: scheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(13),
                                child: InkWell(
                                  onTap: () => onOpen(
                                    stat.$1 == 'All work orders'
                                        ? 'All'
                                        : stat.$1,
                                  ),
                                  borderRadius: BorderRadius.circular(13),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 11,
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          stat.$3,
                                          size: 18,
                                          color: scheme.primary,
                                        ),
                                        const SizedBox(width: 7),
                                        Expanded(
                                          child: Text(
                                            stat.$1,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelMedium,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          '${stat.$2}',
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w800,
                                              ),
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
                  },
                ),
            ],
          ),
        ),
      );
    },
  );
}

class _DashboardHero extends StatelessWidget {
  const _DashboardHero({
    required this.administratorName,
    required this.date,
    required this.onRefresh,
    required this.onOpenAttendance,
    required this.onOpenFieldWork,
    required this.employeeCount,
    required this.checkedIn,
  });
  final String administratorName;
  final String date;
  final VoidCallback onRefresh;
  final VoidCallback onOpenAttendance;
  final VoidCallback onOpenFieldWork;
  final int? employeeCount;
  final int? checkedIn;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final gradient = isDark
        ? [scheme.surfaceContainerHighest, scheme.surface]
        : [scheme.primary, scheme.tertiary];
    final foreground = isDark ? scheme.onSurface : scheme.onPrimary;
    final mutedForeground = foreground.withValues(alpha: .78);
    final firstName = administratorName.trim().split(RegExp(r'\s+')).first;
    final total = employeeCount;
    final present = checkedIn;
    final attendanceRate = total == null || total == 0 || present == null
        ? null
        : (present * 100 / total).round().clamp(0, 100);
    final dateValue = DateTime.tryParse(date);
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final dateLabel = dateValue == null
        ? date
        : '${weekdays[dateValue.weekday - 1]}, ${dateValue.day} ${months[dateValue.month - 1]}';

    Widget pulseCard() => Container(
      width: 200,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: foreground.withValues(alpha: .09),
        border: Border.all(color: foreground.withValues(alpha: .16)),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Today’s team pulse',
                  style: TextStyle(color: mutedForeground, fontSize: 12),
                ),
              ),
              Icon(Icons.circle, size: 8, color: mutedForeground),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                attendanceRate == null ? '—' : '$attendanceRate%',
                style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w700,
                  height: 1,
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  'checked in',
                  style: TextStyle(color: mutedForeground, fontSize: 11),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: LinearProgressIndicator(
              value: attendanceRate == null ? null : attendanceRate / 100,
              minHeight: 6,
              backgroundColor: foreground.withValues(alpha: .16),
              color: foreground.withValues(alpha: .9),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            total == null || present == null
                ? 'Loading today’s attendance…'
                : '$present of $total active employees are checked in.',
            style: TextStyle(color: mutedForeground, fontSize: 11, height: 1.5),
          ),
        ],
      ),
    );

    return Container(
      clipBehavior: Clip.antiAlias,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gradient,
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: isDark
            ? const []
            : [
                BoxShadow(
                  color: scheme.primary.withValues(alpha: .14),
                  blurRadius: 28,
                  offset: const Offset(0, 12),
                ),
              ],
      ),
      child: Stack(
        children: [
          Positioned(
            right: 190,
            top: -100,
            child: IgnorePointer(
              child: Container(
                width: 260,
                height: 260,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: foreground.withValues(alpha: .08)),
                ),
              ),
            ),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 960;
              final actions = Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: onOpenAttendance,
                    icon: const Icon(Icons.fact_check_outlined, size: 17),
                    label: const Text('Review attendance'),
                    style: FilledButton.styleFrom(
                      backgroundColor: foreground,
                      foregroundColor: scheme.primary,
                      minimumSize: const Size(0, 36),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: onOpenFieldWork,
                    icon: const Icon(Icons.build_outlined, size: 17),
                    label: const Text('Open field work'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: foreground,
                      side: BorderSide(color: foreground.withValues(alpha: .3)),
                      minimumSize: const Size(0, 36),
                    ),
                  ),
                ],
              );
              final details = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: foreground.withValues(alpha: .18),
                      ),
                      borderRadius: BorderRadius.circular(30),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.auto_awesome, size: 14, color: foreground),
                        const SizedBox(width: 7),
                        Text(
                          dateLabel,
                          style: TextStyle(
                            color: foreground,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    'Good ${DateTime.now().hour < 12
                        ? 'morning'
                        : DateTime.now().hour < 17
                        ? 'afternoon'
                        : 'evening'}, $firstName.',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      color: foreground,
                      fontWeight: FontWeight.w600,
                      height: 1.08,
                    ),
                  ),
                  const SizedBox(height: 4),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Text(
                      'Your people and service operations, in one clear view. Review what needs attention and keep today moving.',
                      style: TextStyle(
                        color: mutedForeground,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ),
                  if (compact) ...[const SizedBox(height: 12), actions],
                ],
              );

              if (compact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [details, const SizedBox(height: 12), pulseCard()],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: details),
                  const SizedBox(width: 16),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 380),
                    child: actions,
                  ),
                  const SizedBox(width: 16),
                  pulseCard(),
                  const SizedBox(width: 8),
                  Align(
                    alignment: Alignment.topRight,
                    child: IconButton.filledTonal(
                      onPressed: onRefresh,
                      tooltip: 'Refresh dashboard',
                      icon: const Icon(Icons.refresh),
                      style: IconButton.styleFrom(
                        backgroundColor: foreground.withValues(alpha: .14),
                        foregroundColor: foreground,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
          if (MediaQuery.sizeOf(context).width < 680)
            Positioned(
              right: 0,
              top: 0,
              child: IconButton.filledTonal(
                onPressed: onRefresh,
                tooltip: 'Refresh dashboard',
                icon: const Icon(Icons.refresh),
                style: IconButton.styleFrom(
                  backgroundColor: foreground.withValues(alpha: .14),
                  foregroundColor: foreground,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class AdminAttendancePage extends StatefulWidget {
  const AdminAttendancePage({super.key, required this.administratorUid});
  final String administratorUid;

  @override
  State<AdminAttendancePage> createState() => _AdminAttendancePageState();
}

class _AdminAttendancePageState extends State<AdminAttendancePage> {
  DateTime _day = indiaBusinessTime(DateTime.now());
  late Future<_AdminAttendanceData> _data;

  @override
  void initState() {
    super.initState();
    _data = _load();
  }

  String get _date => _keyFromDate(_day);

  Future<_AdminAttendanceData> _load() async {
    final db = FirebaseFirestore.instance;
    final results = await Future.wait([
      db.collection('users').get(),
      db.collection('attendance').where('workDate', isEqualTo: _date).get(),
      db.collection('attendanceDays').where('workDate', isEqualTo: _date).get(),
      db
          .collection('attendanceViolationReviews')
          .where('date', isEqualTo: _date)
          .get(),
      db
          .collection('leaveRequests')
          .where('status', isEqualTo: 'approved')
          .get(),
    ]);
    final users = results[0];
    final events = results[1];
    final summaries = results[2];
    final reviews = results[3];
    final leaveRequests = results[4];
    final employeeDocs = users.docs.where((doc) => currentEmployee(doc.data()));
    final profiles = {for (final doc in employeeDocs) doc.id: doc.data()};
    final eventGroups = <String, List<Map<String, dynamic>>>{};
    for (final doc in events.docs) {
      final data = doc.data();
      if (data['voided'] == true) continue;
      final uid = data['userId'] as String?;
      if (uid == null || !profiles.containsKey(uid)) continue;
      eventGroups.putIfAbsent(uid, () => []).add(data);
    }
    final byUser = <String, Map<String, dynamic>>{};
    for (final doc in summaries.docs) {
      final data = doc.data();
      final uid = data['userId'] as String?;
      if (uid != null) byUser[uid] = data;
    }
    final regularizedUsers = <String>{};
    for (final doc in reviews.docs) {
      final data = doc.data();
      final uid = data['userId'] as String?;
      if (uid != null &&
          const {'regularize', 'approve_present'}.contains(data['decision'])) {
        regularizedUsers.add(uid);
      }
    }
    final approvedLeaveByUser = <String, List<String>>{};
    for (final doc in leaveRequests.docs) {
      final data = doc.data();
      final uid = data['userId'] as String?;
      final start = data['startDate'] as String?;
      final end = data['endDate'] as String?;
      if (uid == null ||
          !profiles.containsKey(uid) ||
          start == null ||
          end == null ||
          _date.compareTo(start) < 0 ||
          _date.compareTo(end) > 0)
        continue;
      final portion = data['leavePortion'] as String? ?? 'full';
      final label =
          '${data['leaveType'] ?? 'Leave'}${portion == 'full' ? '' : ' · ${portion.replaceAll('_', ' ')}'}';
      approvedLeaveByUser.putIfAbsent(uid, () => []).add(label);
    }
    final rows =
        profiles.entries.map((entry) {
          final ownEvents = eventGroups[entry.key] ?? const [];
          Timestamp? checkIn;
          Timestamp? checkOut;
          Map<String, dynamic>? checkInEvent;
          Map<String, dynamic>? checkOutEvent;
          for (final event in ownEvents) {
            final time = event['eventAt'];
            if (event['eventType'] == 'checkIn') {
              checkInEvent = event;
              if (time is Timestamp) checkIn = time;
            }
            if (event['eventType'] == 'checkOut') {
              checkOutEvent = event;
              if (time is Timestamp) checkOut = time;
            }
          }
          return _AdminAttendanceRow(
            uid: entry.key,
            name: entry.value['fullName'] as String? ?? 'Employee',
            employeeId: entry.value['employeeId'] as String? ?? '',
            checkIn: checkIn,
            checkOut: checkOut,
            checkInEvent: checkInEvent,
            checkOutEvent: checkOutEvent,
            summary: regularizedUsers.contains(entry.key)
                ? <String, dynamic>{
                    ...?byUser[entry.key],
                    'attendanceStatus': 'regularized',
                    'lateArrival': false,
                    'earlyDeparture': false,
                    'attendanceRegularized': true,
                    if (approvedLeaveByUser[entry.key]?.isNotEmpty == true)
                      'approvedLeaveLabel': approvedLeaveByUser[entry.key]!
                          .join(' + '),
                  }
                : <String, dynamic>{
                    ...?byUser[entry.key],
                    if (approvedLeaveByUser[entry.key]?.isNotEmpty == true)
                      'approvedLeaveLabel': approvedLeaveByUser[entry.key]!
                          .join(' + '),
                    if (approvedLeaveByUser[entry.key]?.isNotEmpty == true &&
                        byUser[entry.key] == null)
                      'attendanceStatus': 'approved leave',
                  },
            workDate: _date,
          );
        }).toList()..sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
    return _AdminAttendanceData(
      rows: rows,
      hasMissingSummary: rows.any(
        (row) =>
            (row.checkIn != null || row.checkOut != null) &&
            row.summary == null,
      ),
    );
  }

  Future<void> _chooseDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 30)),
    );
    if (picked == null) return;
    setState(() {
      _day = picked;
      _data = _load();
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_AdminAttendanceData>(
    future: _data,
    builder: (context, snapshot) {
      final rows = snapshot.data?.rows ?? const <_AdminAttendanceRow>[];
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Attendance',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: _chooseDate,
                  icon: const Icon(Icons.calendar_month_outlined),
                  label: Text(_date),
                ),
                IconButton(
                  tooltip: 'Clear an employee punch',
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => AdminAttendanceClearPage(),
                    ),
                  ),
                  icon: const Icon(Icons.backspace_outlined),
                ),
              ],
            ),
          ),
          if (!snapshot.hasData && !snapshot.hasError)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (snapshot.hasError)
            const Expanded(
              child: Center(
                child: Text('Attendance records could not be loaded.'),
              ),
            )
          else
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 20),
                children: [
                  _AttendanceChangeRequestsPanel(
                    administratorUid: widget.administratorUid,
                    onRequestReviewed: () => setState(() {
                      _data = _load();
                    }),
                  ),
                  if (snapshot.data!.hasMissingSummary)
                    const _AdminNotice(
                      text: 'Some punch statuses are estimated from recorded times because the attendance processor is not deployed. These estimates are read-only; the server processor is required for authoritative summaries.',
                    ),
                  const SizedBox(height: 8),
                  if (rows.isEmpty)
                    const _AdminNotice(
                      text: 'No active employee accounts are available.',
                    )
                  else
                    ...rows.map((row) => _AttendanceAdminCard(row: row)),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class _AttendanceChangeRequestsPanel extends StatelessWidget {
  const _AttendanceChangeRequestsPanel({
    required this.administratorUid,
    required this.onRequestReviewed,
  });
  final String administratorUid;
  final VoidCallback onRequestReviewed;

  Future<void> _review(
    BuildContext context,
    DocumentSnapshot<Map<String, dynamic>> request,
    bool approve,
  ) async {
    try {
      if (!approve) {
        await request.reference.update({
          'status': 'rejected',
          'reviewedByUid': administratorUid,
          'reviewedAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } else {
        await FirebaseFirestore.instance.runTransaction((transaction) async {
          final requestSnapshot = await transaction.get(request.reference);
          final data = requestSnapshot.data();
          if (data == null || data['status'] != 'pending') {
            throw StateError('This request has already been reviewed.');
          }
          final uid = data['userId'] as String;
          final date = data['workDate'] as String;
          final eventType = data['eventType'] as String;
          if (data['requestType'] != 'clear') {
            final employeeSnapshot = await transaction.get(
              FirebaseFirestore.instance.collection('users').doc(uid),
            );
            final employee = employeeSnapshot.data();
            final requestedDate = DateTime.tryParse(date);
            if (employee == null ||
                requestedDate == null ||
                !employeeAttendanceDateAllowed(
                  requestedDate,
                  employeeJoiningDate(employee),
                )) {
              throw StateError(
                'The requested attendance date is invalid or before the employee date of joining.',
              );
            }
          }
          final direction = eventType == 'checkIn' ? 'in' : 'out';
          final attendanceRef = FirebaseFirestore.instance
              .collection('attendance')
              .doc('${uid}_${date}_$direction');
          final existing = await transaction.get(attendanceRef);
          if (data['requestType'] == 'clear') {
            if (!existing.exists || existing.data()?['voided'] == true) {
              throw StateError(
                'The punch is already cleared or could not be found.',
              );
            }
            await archiveAttendancePunch(
              transaction,
              existing,
              actorUid: administratorUid,
              clearRequestId: request.id,
            );
            transaction.delete(attendanceRef);
          } else {
            final eventAt = data['requestedEventAt'] as Timestamp;
            if (existing.exists && existing.data()?['voided'] != true) {
              throw StateError(
                'An attendance entry already exists for that date and action.',
              );
            }
            if (existing.exists) {
              await archiveAttendancePunch(
                transaction,
                existing,
                actorUid: administratorUid,
                clearRequestId:
                    existing.data()?['voidRequestId'] as String? ??
                    'legacy_clear',
              );
            }
            transaction.set(attendanceRef, {
              'userId': uid,
              'eventType': eventType,
              'workDate': date,
              'eventAt': eventAt,
              'createdAt': FieldValue.serverTimestamp(),
              'source': 'admin_approved_request',
              'approvalRequestId': request.id,
            });
          }
          transaction.update(request.reference, {
            'status': 'approved',
            'reviewedByUid': administratorUid,
            'reviewedAt': FieldValue.serverTimestamp(),
            'updatedAt': FieldValue.serverTimestamp(),
          });
        });
      }
      if (context.mounted) {
        onRequestReviewed();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              approve
                  ? (request.data()?['requestType'] == 'clear'
                        ? 'Attendance punch cleared.'
                        : 'Past attendance approved.')
                  : 'Request rejected.',
            ),
          ),
        );
      }
    } on FirebaseException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              firestoreActionError(error, 'Reviewing the attendance request'),
            ),
          ),
        );
      }
    } on StateError catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection('attendanceChangeRequests')
        .where('status', isEqualTo: 'pending')
        .snapshots(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const _AdminNotice(
          text: 'Past attendance requests could not be loaded.',
        );
      }
      final docs = snapshot.data?.docs ?? [];
      return Card(
        child: ExpansionTile(
          title: Text('Past attendance requests (${docs.length})'),
          children: [
            if (!snapshot.hasData)
              const Padding(
                padding: EdgeInsets.all(16),
                child: CircularProgressIndicator(),
              )
            else if (docs.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('No requests are waiting for review.'),
              )
            else
              ...docs.map((doc) {
                final data = doc.data();
                final requestedAt = data['requestedEventAt'];
                final eventTime = requestedAt is Timestamp
                    ? requestedAt.toDate().toLocal().toString().substring(0, 16)
                    : '—';
                return ListTile(
                  title: Text(
                    '${data['employeeName'] ?? 'Employee'} · ${data['requestType'] == 'clear' ? 'Clear ' : ''}${data['eventType'] == 'checkIn' ? 'Check-in' : 'Check-out'}',
                  ),
                  subtitle: Text(
                    '${data['workDate'] ?? '—'}${data['requestType'] == 'clear' ? '' : ' at $eventTime'}\n${data['reason'] ?? ''}',
                  ),
                  isThreeLine: true,
                  trailing: Wrap(
                    children: [
                      IconButton(
                        tooltip: 'Reject request',
                        onPressed: () => _review(context, doc, false),
                        icon: const Icon(Icons.close, color: Colors.red),
                      ),
                      IconButton(
                        tooltip: 'Approve request',
                        onPressed: () => _review(context, doc, true),
                        icon: Icon(
                          Icons.check_circle,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      );
    },
  );
}

class AdminAttendanceClearPage extends StatefulWidget {
  const AdminAttendanceClearPage({super.key});

  @override
  State<AdminAttendanceClearPage> createState() =>
      _AdminAttendanceClearPageState();
}

class _AdminAttendanceClearPageState extends State<AdminAttendanceClearPage> {
  String? _employeeUid;
  DateTime _day = indiaBusinessTime(DateTime.now());
  bool _saving = false;

  String get _date => _keyFromDate(_day);

  Future<void> _chooseDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 30)),
    );
    if (picked != null) setState(() => _day = picked);
  }

  Future<void> _clear(
    BuildContext context,
    DocumentSnapshot<Map<String, dynamic>> punch,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clear this punch?'),
        content: const Text(
          'The punch will stop counting in attendance. Its original record will remain available for Admin audit.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Clear punch'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _saving = true);
    try {
      final adminUid = FirebaseAuth.instance.currentUser?.uid;
      if (adminUid == null)
        throw StateError('Sign in as an administrator to clear a punch.');
      await punch.reference.firestore.runTransaction((transaction) async {
        final latest = await transaction.get(punch.reference);
        if (!latest.exists ||
            latest.data()?['eventAt'] != punch.data()?['eventAt']) {
          throw StateError('This punch changed. Refresh before clearing it.');
        }
        await archiveAttendancePunch(
          transaction,
          latest,
          actorUid: adminUid,
          clearRequestId: 'admin_manual',
        );
        transaction.delete(punch.reference);
      });
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Punch cleared. The source record was retained.'),
          ),
        );
    } on StateError catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } on FirebaseException catch (error) {
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(firestoreActionError(error, 'Clearing this punch')),
          ),
        );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Clear attendance punches')),
    body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('users').get().asStream(),
      builder: (context, usersSnapshot) {
        if (usersSnapshot.hasError)
          return const Center(
            child: Text('Employee list could not be loaded.'),
          );
        if (!usersSnapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final employees =
            usersSnapshot.data!.docs
                .where((doc) => currentEmployee(doc.data()))
                .toList()
              ..sort(
                (a, b) => '${a.data()['fullName'] ?? ''}'
                    .toLowerCase()
                    .compareTo('${b.data()['fullName'] ?? ''}'.toLowerCase()),
              );
        if (_employeeUid == null && employees.isNotEmpty)
          _employeeUid = employees.first.id;
        final validUid = employees.any((doc) => doc.id == _employeeUid)
            ? _employeeUid
            : null;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const _AdminNotice(
              text: 'Choose an employee and work date. Clearing a punch frees its attendance slot and saves the original in Cleared punches.',
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: validUid,
              decoration: const InputDecoration(labelText: 'Employee'),
              items: employees
                  .map(
                    (doc) => DropdownMenuItem(
                      value: doc.id,
                      child: Text(
                        '${doc.data()['fullName'] ?? 'Employee'} · ${doc.data()['employeeId'] ?? doc.data()['username'] ?? 'Not recorded'}',
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (value) => setState(() => _employeeUid = value),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _chooseDate,
                icon: const Icon(Icons.calendar_month_outlined),
                label: Text(_date),
              ),
            ),
            if (validUid == null)
              const _AdminNotice(text: 'No employee accounts are available.')
            else
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: FirebaseFirestore.instance
                    .collection('attendance')
                    .where('userId', isEqualTo: validUid)
                    .where('workDate', isEqualTo: _date)
                    .snapshots(),
                builder: (context, punchSnapshot) {
                  if (punchSnapshot.hasError)
                    return const _AdminNotice(
                      text: 'Punches could not be loaded.',
                    );
                  if (!punchSnapshot.hasData)
                    return const Center(child: CircularProgressIndicator());
                  final punches = punchSnapshot.data!.docs
                      .where((doc) => doc.data()['voided'] != true)
                      .toList();
                  if (punches.isEmpty)
                    return const _AdminNotice(
                      text: 'No uncleared punches found for this employee and date.',
                    );
                  return Column(
                    children: punches.map((doc) {
                      final row = doc.data();
                      final event = row['eventAt'];
                      final time = event is Timestamp
                          ? event.toDate().toLocal().toString().substring(0, 16)
                          : '—';
                      return Card(
                        child: ListTile(
                          leading: Icon(
                            row['eventType'] == 'checkIn'
                                ? Icons.login
                                : Icons.logout,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          title: Text(
                            row['eventType'] == 'checkIn'
                                ? 'Check-in · $time'
                                : 'Check-out · $time',
                          ),
                          subtitle: Text(
                            'Punch date ${row['workDate'] ?? _date}',
                          ),
                          trailing: TextButton(
                            onPressed: _saving
                                ? null
                                : () => _clear(context, doc),
                            child: const Text('Clear'),
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
            if (validUid != null)
              _ClearedAttendanceHistory(employeeUid: validUid, workDate: _date),
          ],
        );
      },
    ),
  );
}

class _ClearedAttendanceHistory extends StatelessWidget {
  const _ClearedAttendanceHistory({
    required this.employeeUid,
    required this.workDate,
  });

  final String employeeUid;
  final String workDate;

  static String _time(Object? value) {
    if (value is! Timestamp) return 'Time unavailable';
    return value.toDate().toLocal().toString().substring(0, 16);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('attendanceArchives')
          .where('userId', isEqualTo: employeeUid)
          .where('workDate', isEqualTo: workDate)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const _AdminNotice(
            text: 'Cleared punches could not be loaded.',
          );
        }
        final entries = [
          for (final record in snapshot.data?.docs ?? [])
            ...[
              ...record.data()['history'] as List,
              record.data()['latest'],
            ].whereType<Map>(),
        ];
        if (entries.isEmpty) return const SizedBox.shrink();
        return ExpansionTile(
          title: Text('Cleared punches (${entries.length})'),
          children: [
            for (final entry in entries.reversed)
              ListTile(
                title: Text(
                  '${entry['punch']['eventType'] == 'checkIn' ? 'Check-in' : 'Check-out'} · ${_time(entry['punch']['eventAt'])}',
                ),
                subtitle: Text(
                  'Cleared ${_time(entry['punch']['voidedAt'] ?? entry['archivedAt'])}',
                ),
              ),
          ],
        );
      },
    );
  }
}

class _AdminAttendanceData {
  const _AdminAttendanceData({
    required this.rows,
    required this.hasMissingSummary,
  });
  final List<_AdminAttendanceRow> rows;
  final bool hasMissingSummary;
}

class _AdminAttendanceRow {
  const _AdminAttendanceRow({
    required this.uid,
    required this.name,
    required this.employeeId,
    required this.checkIn,
    required this.checkOut,
    required this.checkInEvent,
    required this.checkOutEvent,
    required this.summary,
    required this.workDate,
  });

  final String uid;
  final String name;
  final String employeeId;
  final Timestamp? checkIn;
  final Timestamp? checkOut;
  final Map<String, dynamic>? checkInEvent;
  final Map<String, dynamic>? checkOutEvent;
  final Map<String, dynamic>? summary;
  final String workDate;
}

class _AttendanceAdminCard extends StatelessWidget {
  const _AttendanceAdminCard({required this.row});
  final _AdminAttendanceRow row;

  @override
  Widget build(BuildContext context) {
    final result = row.summary?['attendanceStatus'] as String?;
    final hasPunch = row.checkIn != null || row.checkOut != null;
    final fallback = hasPunch && result == null;
    final classification = fallback
        ? classifyAttendanceForAdmin(
            checkIn: row.checkIn?.toDate(),
            checkOut: row.checkOut?.toDate(),
            expectedWorkDate: row.workDate,
            now: DateTime.now(),
          )
        : null;
    final status = result != null
        ? result.replaceAll('_', ' ')
        : !hasPunch
        ? 'No punches'
        : switch (classification) {
            AttendanceClassification.inProgress => 'In progress',
            AttendanceClassification.incomplete => 'Incomplete',
            AttendanceClassification.present => 'Present',
            AttendanceClassification.fullDay => 'Full day',
            AttendanceClassification.halfDay => 'Half day',
            AttendanceClassification.weeklyOff => 'Weekly off',
            AttendanceClassification.reviewRequired => 'Review required',
            null => 'Review required',
          };
    final leaveLabel = row.summary?['approvedLeaveLabel'] as String?;
    final lateArrival =
        row.summary?['lateArrival'] == true ||
        (fallback && isLateWeekdayPunchIn(row.checkIn?.toDate()));
    final earlyDeparture =
        row.summary?['earlyDeparture'] == true ||
        (fallback && isEarlyWeekdayPunchOut(row.checkOut?.toDate()));
    String? coordinates(Map<String, dynamic>? event) {
      final latitude = event?['latitude'];
      final longitude = event?['longitude'];
      if (latitude is! num || longitude is! num) return null;
      return '${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}';
    }

    final checkInCoordinates = coordinates(row.checkInEvent);
    final checkOutCoordinates = coordinates(row.checkOutEvent);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    row.name,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
                _StatusChip(label: status),
              ],
            ),
            if (row.employeeId.isNotEmpty)
              Text(
                'ID ${row.employeeId}',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            if (leaveLabel != null)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  'Approved leave · $leaveLabel',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            if (fallback)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  'Provisional from punch times',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 11,
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: Text('In  ${_time(row.checkIn)}')),
                Expanded(child: Text('Out  ${_time(row.checkOut)}')),
              ],
            ),
            if (row.checkIn != null || row.checkOut != null) ...[
              const SizedBox(height: 6),
              if (row.checkIn != null)
                Text(
                  'Check-in location · ${checkInCoordinates ?? 'Not captured'}',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              if (row.checkOut != null)
                Text(
                  'Check-out location · ${checkOutCoordinates ?? 'Not captured'}',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
            ],
            if (lateArrival || earlyDeparture)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  [
                    if (lateArrival) 'Late arrival',
                    if (earlyDeparture) 'Early departure',
                  ].join(' · '),
                  style: const TextStyle(
                    color: Color(0xFF9A4A2B),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

DateTime _leaveCreatedAt(dynamic value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is String) return DateTime.tryParse(value) ?? DateTime(1970);
  if (value is Map && value['value'] is String) {
    return DateTime.tryParse(value['value'] as String) ?? DateTime(1970);
  }
  return DateTime(1970);
}

class LeaveApprovalsPage extends StatelessWidget {
  const LeaveApprovalsPage({super.key, required this.administratorUid});
  final String administratorUid;

  Future<void> _decide(
    BuildContext context,
    String requestId,
    String decision,
  ) async {
    final remarks = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(switch (decision) {
          'approved' => 'Approve leave?',
          'rejected' => 'Reject leave?',
          'held' => 'Put leave on hold?',
          _ => 'Cancel leave?',
        }),
        content: TextField(
          controller: remarks,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Reviewer remarks (optional)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await callFsmBackend('reviewLeaveRequest', {
        'id': requestId,
        'status': decision,
        'reason': remarks.text.trim(),
      });
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Leave request $decision.')));
      }
    } on FirebaseException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(firestoreActionError(error, 'Updating this leave')),
          ),
        );
      }
    } finally {
      remarks.dispose();
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Leave requests',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => LateArrivalPenaltyApprovalsPage(
                    administratorUid: administratorUid,
                  ),
                ),
              ),
              icon: const Icon(Icons.rule_folder_outlined),
              label: const Text('Late arrival reviews'),
            ),
          ],
        ),
      ),
      Expanded(
        child: StreamBuilder<List<Map<String, dynamic>>>(
          stream: const PrimaryDataStore().watchQuery(
            collectionPath: 'leaveRequests',
            limit: 500,
          ),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Center(
                child: Text('Leave requests could not be loaded.'),
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final documents = [...snapshot.data!]
              ..sort(
                (a, b) =>
                    _leaveCreatedAt(b['data']?['createdAt'])
                        .compareTo(_leaveCreatedAt(a['data']?['createdAt'])),
              );
            if (documents.isEmpty) {
              return const _AdminNotice(
                text: 'There are no leave requests awaiting review.',
              );
            }
            return ListView(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 22),
              children: documents.map((doc) {
                final requestId = doc['id'] as String? ?? '';
                final data = Map<String, dynamic>.from(
                  (doc['data'] as Map?) ?? const {},
                );
                final status = data['status'] as String? ?? 'pending';
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          data['employeeName'] as String? ?? 'Employee',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${data['leaveType'] ?? 'Leave'} · ${data['startDate'] ?? '—'} to ${data['endDate'] ?? '—'}',
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Status: ${status.toUpperCase()}',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          data['reason'] as String? ?? '',
                          style: TextStyle(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            if (status == 'pending' || status == 'held')
                              FilledButton(
                                onPressed: () =>
                                    _decide(context, requestId, 'approved'),
                                child: Text(
                                  status == 'held'
                                      ? 'Release and approve'
                                      : 'Approve',
                                ),
                              ),
                            if (status == 'pending')
                              OutlinedButton(
                                onPressed: () =>
                                    _decide(context, requestId, 'rejected'),
                                child: const Text('Reject'),
                              ),
                            if (status == 'pending' || status == 'approved')
                              OutlinedButton(
                                onPressed: () =>
                                    _decide(context, requestId, 'held'),
                                child: const Text('Hold'),
                              ),
                            if (status == 'pending' ||
                                status == 'approved' ||
                                status == 'held')
                              TextButton(
                                onPressed: () =>
                                    _decide(context, requestId, 'cancelled'),
                                child: const Text('Cancel leave'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            );
          },
        ),
      ),
    ],
  );
}

class ExitedEmployeesPage extends StatelessWidget {
  const ExitedEmployeesPage({super.key, required this.administratorUid});
  final String administratorUid;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Exited employees')),
    body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .where('role', isEqualTo: 'employee')
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return const Center(child: Text('Could not load exited employees.'));
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final employees =
            snapshot.data!.docs
                .where(
                  (doc) =>
                      doc.data()['isDeleted'] != true &&
                      employeeHasExited(doc.data(), DateTime.now()),
                )
                .toList()
              ..sort(
                (a, b) =>
                    employeeExitDate(b.data())!
                        .compareTo(employeeExitDate(a.data())!),
              );
        if (employees.isEmpty)
          return const Center(child: Text('No exited employees.'));
        return ListView(
          padding: const EdgeInsets.all(16),
          children: employees
              .map(
                (doc) => Card(
                  child: ListTile(
                    leading: const Icon(Icons.person_off_outlined),
                    title: Text('${doc.data()['fullName'] ?? 'Employee'}'),
                    subtitle: Text(
                      'Exited ${employeeDateKey(employeeExitDate(doc.data())!)}',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => _ExitedEmployeeRecord(
                          employee: doc,
                          administratorUid: administratorUid,
                        ),
                      ),
                    ),
                  ),
                ),
              )
              .toList(),
        );
      },
    ),
  );
}

class _ExitedEmployeeRecord extends StatelessWidget {
  const _ExitedEmployeeRecord({
    required this.employee,
    required this.administratorUid,
  });
  final QueryDocumentSnapshot<Map<String, dynamic>> employee;
  final String administratorUid;

  @override
  Widget build(BuildContext context) {
    final data = employee.data();
    final db = FirebaseFirestore.instance;
    final exit = employeeExitDate(data)!;
    return Scaffold(
      appBar: AppBar(title: Text('${data['fullName'] ?? 'Employee'}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ListTile(
            title: Text('Employee code: ${data['employeeId'] ?? '—'}'),
            subtitle: Text(
              '${data['department'] ?? ''} · ${data['designation'] ?? ''}\n'
              'Joined ${employeeJoiningDate(data) == null ? '—' : employeeDateKey(employeeJoiningDate(data)!)} · Exited ${employeeDateKey(exit)}',
            ),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.receipt_long_outlined),
            label: const Text('Final settlement and payroll history'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => MonthlyPayrollPage(
                  administratorUid: administratorUid,
                  exitedEmployeeUid: employee.id,
                  exitMonth: exit,
                ),
              ),
            ),
          ),
          _ArchivedRecords(
            title: 'Attendance',
            query: db
                .collection('attendance')
                .where('userId', isEqualTo: employee.id),
            label: (row) => '${row['workDate']} · ${row['eventType']}',
          ),
          _ArchivedRecords(
            title: 'Leave history',
            query: db
                .collection('leaveRequests')
                .where('userId', isEqualTo: employee.id),
            label: (row) =>
                '${row['startDate']} to ${row['endDate']} · ${row['leaveType']} · ${row['status']}',
          ),
          _ArchivedRecords(
            title: 'Field work',
            query: db
                .collection('serviceCalls')
                .where('assignedEngineerUids', arrayContains: employee.id),
            label: (row) =>
                '${row['title'] ?? row['customerName'] ?? 'Work order'} · ${row['status']}',
          ),
          _ArchivedRecords(
            title: 'Call history',
            query: db
                .collection('callEvents')
                .where('userId', isEqualTo: employee.id),
            label: (row) =>
                '${row['number'] ?? 'Number unavailable'} · ${_time(row['startedAt'] ?? row['eventAt'])}',
          ),
        ],
      ),
    );
  }
}

class _ArchivedRecords extends StatelessWidget {
  const _ArchivedRecords({
    required this.title,
    required this.query,
    required this.label,
  });
  final String title;
  final Query<Map<String, dynamic>> query;
  final String Function(Map<String, dynamic>) label;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    title: Text(title),
    children: [
      FutureBuilder<QuerySnapshot<Map<String, dynamic>>>(
        future: query.get(),
        builder: (context, snapshot) {
          if (snapshot.hasError)
            return const ListTile(title: Text('Could not load these records.'));
          if (!snapshot.hasData) return const LinearProgressIndicator();
          final rows = snapshot.data!.docs
              .map((doc) => doc.data())
              .where((row) => row['isDeleted'] != true);
          if (rows.isEmpty) return const ListTile(title: Text('No records.'));
          return Column(
            children: rows
                .map((row) => ListTile(title: Text(label(row))))
                .toList(),
          );
        },
      ),
    ],
  );
}

class LocationInactivityPage extends StatefulWidget {
  const LocationInactivityPage({super.key, this.embedded = false});

  final bool embedded;

  @override
  State<LocationInactivityPage> createState() => _LocationInactivityPageState();
}

class _LocationInactivityPageState extends State<LocationInactivityPage> {
  String _filter = 'open';
  String _typeFilter = 'all';
  final TextEditingController _searchController = TextEditingController();
  DateTimeRange? _dateRange;
  final Set<String> _retryingEmailIds = {};

  static const _locationAlertTypes = {
    'location_services_off',
    'location_permission_denied',
    'location_not_updated',
  };

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  DateTime? _date(Object? value) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    if (value is String) return DateTime.tryParse(value);
    return null;
  }

  String _typeLabel(String value) => switch (value) {
    'location_services_off' => 'Device location off',
    'location_permission_denied' => 'Location permission denied',
    'location_not_updated' => 'No location update',
    _ => 'Location unavailable',
  };

  Future<void> _editRemark(
    BuildContext context,
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    final controller = TextEditingController(
      text: doc.data()['adminRemark'] as String? ?? '',
    );
    final remark = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Admin note'),
        content: TextField(
          controller: controller,
          maxLines: 4,
          maxLength: 500,
          decoration: const InputDecoration(
            labelText: 'Note about this location incident',
            border: OutlineInputBorder(),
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
            child: const Text('Save note'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (remark == null) return;
    try {
      await doc.reference.update({'adminRemark': remark});
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save the admin note.')),
      );
    }
  }

  Future<void> _retryEmail(
    BuildContext context,
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    if (!_retryingEmailIds.add(doc.id)) return;
    setState(() {});
    var sent = false;
    try {
      await doc.reference.update({
        'emailStatus': 'pending',
        'emailRetryCount': FieldValue.increment(1),
        'emailLastAttemptAt': FieldValue.serverTimestamp(),
      });
      sent = await retryLocationFailureEmail(
        alertId: doc.id,
        alertData: doc.data(),
      );
      await doc.reference.update({
        'emailStatus': sent ? 'sent' : 'failed',
        if (sent) 'emailSentAt': FieldValue.serverTimestamp(),
      });
    } catch (_) {
      try {
        await doc.reference.update({'emailStatus': 'failed'});
      } catch (_) {
        // The email may still have been delivered; the next refresh reflects
        // the server's deduplicated result when this incident is retried.
      }
    } finally {
      _retryingEmailIds.remove(doc.id);
      if (mounted) setState(() {});
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          sent ? 'Support mail accepted by the mail server.' : 'Email delivery failed. The incident remains in the portal; retry after checking hosting mail service.',
        ),
      ),
    );
  }

  Future<void> _export(
    BuildContext context,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs, {
    required bool asPdf,
  }) async {
    final rows = <List<String>>[
      [
        'Employee',
        'Employee ID',
        'Issue',
        'Status',
        'Attempts',
        'First failure',
        'Latest failure',
        'Email',
        'Device',
        'Last location',
        'Admin note',
      ],
      for (final doc in docs)
        () {
          final data = doc.data();
          final location = data['lastLocation'];
          final coordinates = location is Map
              ? '${location['latitude'] ?? ''}, ${location['longitude'] ?? ''}'
              : '';
          return <String>[
            '${data['employeeName'] ?? 'Employee'}',
            '${data['employeeId'] ?? data['userId'] ?? ''}',
            _typeLabel('${data['alertType'] ?? ''}'),
            '${data['status'] ?? 'open'}',
            '${data['denialCount'] ?? 0}',
            '${data['firstFailureAt'] ?? _time(data['createdAt'])}',
            '${data['lastFailureAt'] ?? _time(data['createdAt'])}',
            '${data['emailStatus'] ?? 'pending'}',
            '${data['deviceModel'] ?? ''}',
            coordinates,
            '${data['adminRemark'] ?? ''}',
          ];
        }(),
    ];
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
    try {
      if (asPdf) {
        final report = pw.Document();
        report.addPage(
          pw.MultiPage(
            pageFormat: PdfPageFormat.a4.landscape,
            build: (_) => [
              pw.Text(
                'Ech El Bee Location Inactivity Report',
                style: pw.TextStyle(
                  fontSize: 18,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 12),
              pw.TableHelper.fromTextArray(
                data: rows,
                headerDecoration: const pw.BoxDecoration(
                  color: PdfColor.fromInt(0xFFFCE3D6),
                ),
                headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                cellStyle: const pw.TextStyle(fontSize: 7),
                cellPadding: const pw.EdgeInsets.all(4),
              ),
            ],
          ),
        );
        if (!context.mounted) return;
        await saveAndOfferPdf(
          context,
          name: 'echelbee_location_inactivity_$stamp',
          bytes: await report.save(),
        );
      } else {
        final workbook = Excel.createExcel();
        workbook.rename('Sheet1', 'Location incidents');
        final sheet = workbook['Location incidents'];
        for (final row in rows) {
          sheet.appendRow(row.map(TextCellValue.new).toList());
        }
        final bytes = workbook.encode();
        if (bytes == null) throw StateError('Could not create Excel file.');
        await FileSaver.instance.saveToDownloads(
          name: 'echelbee_location_inactivity_$stamp',
          bytes: Uint8List.fromList(bytes),
          fileExtension: 'xlsx',
          mimeType: MimeType.custom,
          customMimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          subfolder: 'EchElBeeFSM',
        );
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(asPdf ? 'PDF report saved.' : 'Excel report saved.'),
          ),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not export this report.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: widget.embedded
        ? null
        : AppBar(title: const Text('Location inactivity')),
    body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('supportAlerts')
          .where('alertType', whereIn: _locationAlertTypes.toList())
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(
            child: Text('Location inactivity records could not be loaded.'),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final allRecords = snapshot.data!.docs
            .where(
              (doc) => _locationAlertTypes.contains(doc.data()['alertType']),
            )
            .toList();
        final openCount = allRecords
            .where((doc) => doc.data()['status'] == 'open')
            .length;
        final resolvedCount = allRecords
            .where((doc) => doc.data()['status'] == 'resolved')
            .length;
        final pendingEmailCount = allRecords
            .where(
              (doc) =>
                  doc.data()['emailStatus'] == 'pending' ||
                  doc.data()['emailStatus'] == 'failed',
            )
            .length;
        final query = _searchController.text.trim().toLowerCase();
        final records =
            allRecords.where((doc) {
              final data = doc.data();
              if (_filter != 'all' && data['status'] != _filter) return false;
              if (_typeFilter != 'all' && data['alertType'] != _typeFilter)
                return false;
              final createdAt = _date(data['createdAt']);
              if (_dateRange != null &&
                  (createdAt == null ||
                      createdAt.isBefore(
                        DateTime(
                          _dateRange!.start.year,
                          _dateRange!.start.month,
                          _dateRange!.start.day,
                        ),
                      ) ||
                      createdAt.isAfter(
                        DateTime(
                          _dateRange!.end.year,
                          _dateRange!.end.month,
                          _dateRange!.end.day,
                          23,
                          59,
                          59,
                        ),
                      )))
                return false;
              if (query.isEmpty) return true;
              return [
                    data['employeeName'],
                    data['employeeId'],
                    data['userId'],
                    data['message'],
                    data['alertType'],
                    data['adminRemark'],
                  ]
                  .where((value) => value != null)
                  .any((value) => '$value'.toLowerCase().contains(query));
            }).toList()..sort((a, b) {
              final left = a.data()['createdAt'];
              final right = b.data()['createdAt'];
              final leftTime = left is Timestamp ? left : Timestamp(0, 0);
              final rightTime = right is Timestamp ? right : Timestamp(0, 0);
              return rightTime.compareTo(leftTime);
            });
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  _MetricPill(
                    label: 'Open',
                    value: '$openCount',
                    icon: Icons.error_outline,
                  ),
                  _MetricPill(
                    label: 'Resolved',
                    value: '$resolvedCount',
                    icon: Icons.check_circle_outline,
                  ),
                  _MetricPill(
                    label: 'Email needs attention',
                    value: '$pendingEmailCount',
                    icon: Icons.mark_email_unread_outlined,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 300,
                    child: TextField(
                      controller: _searchController,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: 'Search employee, ID, incident, note',
                        suffixIcon: _searchController.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Clear search',
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() {});
                                },
                                icon: const Icon(Icons.close),
                              ),
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  DropdownButton<String>(
                    value: _typeFilter,
                    onChanged: (value) =>
                        setState(() => _typeFilter = value ?? 'all'),
                    items: const [
                      DropdownMenuItem(
                        value: 'all',
                        child: Text('All incident types'),
                      ),
                      DropdownMenuItem(
                        value: 'location_services_off',
                        child: Text('Device location off'),
                      ),
                      DropdownMenuItem(
                        value: 'location_permission_denied',
                        child: Text('Permission denied'),
                      ),
                      DropdownMenuItem(
                        value: 'location_not_updated',
                        child: Text('No location update'),
                      ),
                    ],
                  ),
                  DropdownButton<String>(
                    value: _filter,
                    onChanged: (value) =>
                        setState(() => _filter = value ?? 'all'),
                    items: const [
                      DropdownMenuItem(
                        value: 'open',
                        child: Text('Open incidents'),
                      ),
                      DropdownMenuItem(
                        value: 'resolved',
                        child: Text('Resolved incidents'),
                      ),
                      DropdownMenuItem(
                        value: 'all',
                        child: Text('All statuses'),
                      ),
                    ],
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.date_range),
                    label: Text(
                      _dateRange == null
                          ? 'Date range'
                          : '${_dateRange!.start.month}/${_dateRange!.start.day}–${_dateRange!.end.month}/${_dateRange!.end.day}',
                    ),
                    onPressed: () async {
                      final today = DateTime.now();
                      final picked = await showDateRangePicker(
                        context: context,
                        firstDate: DateTime(today.year - 5),
                        lastDate: DateTime(today.year + 1),
                        initialDateRange: _dateRange,
                      );
                      if (picked != null) setState(() => _dateRange = picked);
                    },
                  ),
                  if (_dateRange != null)
                    IconButton(
                      tooltip: 'Clear date range',
                      onPressed: () => setState(() => _dateRange = null),
                      icon: const Icon(Icons.filter_alt_off),
                    ),
                  OutlinedButton.icon(
                    onPressed: records.isEmpty
                        ? null
                        : () => _export(context, records, asPdf: true),
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: const Text('PDF'),
                  ),
                  OutlinedButton.icon(
                    onPressed: records.isEmpty
                        ? null
                        : () => _export(context, records, asPdf: false),
                    icon: const Icon(Icons.table_view_outlined),
                    label: const Text('Excel'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: records.isEmpty
                  ? const Center(
                      child: _AdminNotice(
                        text: 'No location inactivity records in this view.',
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                      itemCount: records.length,
                      itemBuilder: (context, index) {
                        final doc = records[index];
                        final data = doc.data();
                        final isOpen = data['status'] == 'open';
                        final employee =
                            data['employeeName'] as String? ?? 'Employee';
                        final timestamp = _time(data['createdAt']);
                        final type = data['alertType'] as String? ?? '';
                        final attempts = data['denialCount'];
                        final lastLocation = data['lastLocation'];
                        final locationText = lastLocation is Map
                            ? '${lastLocation['latitude'] ?? '—'}, ${lastLocation['longitude'] ?? '—'}'
                            : 'No cached location';
                        final failures = data['failureTimestamps'];
                        final emailStatus =
                            '${data['emailStatus'] ?? 'pending'}';
                        final acknowledged = data['acknowledgedAt'] != null;
                        return Card(
                          clipBehavior: Clip.antiAlias,
                          child: ExpansionTile(
                            leading: Icon(
                              isOpen
                                  ? Icons.location_off_outlined
                                  : Icons.location_on_outlined,
                              color: isOpen
                                  ? Theme.of(context).colorScheme.error
                                  : Theme.of(context).colorScheme.primary,
                            ),
                            title: Text(
                              employee,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(
                              '${_typeLabel(type)} · ${data['employeeId'] ?? data['userId'] ?? 'No employee ID'} · $timestamp',
                            ),
                            trailing: Chip(
                              label: Text(isOpen ? 'Open' : 'Resolved'),
                            ),
                            childrenPadding: const EdgeInsets.fromLTRB(
                              16,
                              0,
                              16,
                              14,
                            ),
                            children: [
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  '${data['message'] ?? 'Location was unavailable.'}',
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 18,
                                runSpacing: 8,
                                children: [
                                  Text('Attempts/prompts: ${attempts ?? '—'}'),
                                  Text('Email: ${emailStatus.toUpperCase()}'),
                                  Text(
                                    'Email retries: ${data['emailRetryCount'] ?? 0}',
                                  ),
                                  if (data['emailLastAttemptAt'] != null)
                                    Text(
                                      'Last email attempt: ${_time(data['emailLastAttemptAt'])}',
                                    ),
                                  Text('Device: ${data['deviceModel'] ?? '—'}'),
                                  Text(
                                    'Attendance: ${data['attendanceStatus'] ?? '—'}',
                                  ),
                                  Text('Last location: $locationText'),
                                  if (data['lastFailureAt'] != null)
                                    Text(
                                      'Last failure: ${data['lastFailureAt']}',
                                    ),
                                  if (data['resolvedAt'] != null)
                                    Text(
                                      'Resolved: ${_time(data['resolvedAt'])}',
                                    ),
                                ],
                              ),
                              if (failures is List && failures.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    'Failure timeline: ${failures.join(' · ')}',
                                  ),
                                ),
                              ],
                              if ('${data['adminRemark'] ?? ''}'
                                  .isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    'Admin note: ${data['adminRemark']}',
                                  ),
                                ),
                              ],
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: () => _editRemark(context, doc),
                                    icon: const Icon(Icons.edit_note),
                                    label: const Text('Admin note'),
                                  ),
                                  if (emailStatus != 'sent')
                                    OutlinedButton.icon(
                                      onPressed:
                                          _retryingEmailIds.contains(doc.id)
                                          ? null
                                          : () => _retryEmail(context, doc),
                                      icon: _retryingEmailIds.contains(doc.id)
                                          ? const SizedBox(
                                              width: 16,
                                              height: 16,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            )
                                          : const Icon(
                                              Icons.forward_to_inbox_outlined,
                                            ),
                                      label: Text(
                                        _retryingEmailIds.contains(doc.id)
                                            ? 'Sending…'
                                            : 'Retry email',
                                      ),
                                    ),
                                  if (!acknowledged)
                                    OutlinedButton.icon(
                                      onPressed: () => doc.reference.update({
                                        'acknowledgedAt':
                                            FieldValue.serverTimestamp(),
                                      }),
                                      icon: const Icon(
                                        Icons.visibility_outlined,
                                      ),
                                      label: const Text('Acknowledge'),
                                    ),
                                  if (isOpen)
                                    FilledButton.tonalIcon(
                                      onPressed: () => doc.reference.update({
                                        'status': 'resolved',
                                        'resolvedAt':
                                            FieldValue.serverTimestamp(),
                                      }),
                                      icon: const Icon(
                                        Icons.check_circle_outline,
                                      ),
                                      label: const Text('Mark resolved'),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    ),
  );
}

class AdminMorePage extends StatelessWidget {
  const AdminMorePage({
    super.key,
    required this.administratorUid,
    required this.onOpenSalesCenter,
    required this.onOpenCommunications,
    required this.onOpenFieldOperations,
  });
  final String administratorUid;
  final VoidCallback onOpenSalesCenter;
  final VoidCallback onOpenCommunications;
  final ValueChanged<String> onOpenFieldOperations;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
    children: [
      Text(
        'Management',
        style: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w800,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
      const SizedBox(height: 8),
      _AdminActionTile(
        icon: Icons.print_outlined,
        title: 'Machines and counter collection',
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => const MachineLifecyclePage()),
        ),
      ),
      _AdminActionTile(
        icon: Icons.approval_outlined,
        title: 'Monthly attendance approval',
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => const AttendanceWorkflowPage(administrator: true),
          ),
        ),
      ),
      _AdminActionTile(
        icon: Icons.mark_email_read_outlined,
        title: 'Notification delivery and history',
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => const NotificationDeliveryPage(),
          ),
        ),
      ),
      _AdminActionTile(
        icon: Icons.question_answer_outlined,
        title: 'Payroll clarification inbox',
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) =>
                const PayrollClarificationCenter(administrator: true),
          ),
        ),
      ),
      _AdminActionTile(
        icon: Icons.document_scanner_outlined,
        title: 'Counter reading templates',
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => const CounterTemplatePage()),
        ),
      ),
      _AdminActionTile(
        icon: Icons.folder_shared_outlined,
        title: 'Exited employees',
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                ExitedEmployeesPage(administratorUid: administratorUid),
          ),
        ),
      ),
      _AdminActionTile(
        icon: Icons.trending_up_rounded,
        title: 'Sales leads and tenders',
        onTap: onOpenSalesCenter,
      ),
      _AdminActionTile(
        icon: Icons.forum_outlined,
        title: 'Communications hub',
        onTap: onOpenCommunications,
      ),
      _AdminActionTile(
        icon: Icons.handyman_outlined,
        title: 'Field Work dashboard',
        onTap: () => onOpenFieldOperations('All'),
      ),
      _AdminActionTile(
        icon: Icons.build_outlined,
        title: 'Service call dashboard',
        onTap: () => onOpenFieldOperations('Service calls'),
      ),
      _AdminActionTile(
        icon: Icons.delete_outline,
        title: 'Trash and restore',
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => AdminTrashPage(administratorUid: administratorUid),
          ),
        ),
      ),
      _AdminActionTile(
        icon: Icons.event_available_outlined,
        title: 'Holiday calendar',
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                HolidayManagementPage(administratorUid: administratorUid),
          ),
        ),
      ),
      _AdminActionTile(
        icon: Icons.backspace_outlined,
        title: 'Clear attendance punches',
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const AdminAttendanceClearPage(),
          ),
        ),
      ),
      _AdminActionTile(
        icon: Icons.payments_outlined,
        title: 'Salary configuration',
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                PayrollManagementPage(administratorUid: administratorUid),
          ),
        ),
      ),
      _AdminActionTile(
        icon: Icons.calculate_outlined,
        title: 'Monthly payroll',
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                MonthlyPayrollPage(administratorUid: administratorUid),
          ),
        ),
      ),
      _AdminActionTile(
        icon: Icons.rule_folder_outlined,
        title: 'Late arrival reviews',
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => LateArrivalPenaltyApprovalsPage(
              administratorUid: administratorUid,
            ),
          ),
        ),
      ),
      _AdminActionTile(
        icon: Icons.settings_suggest_outlined,
        title: 'Settings center',
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                AdminSettingsPage(administratorUid: administratorUid),
          ),
        ),
      ),
      _AdminActionTile(
        icon: Icons.location_on_outlined,
        title: 'Location Tracking',
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                AdminLocationTrackingPage(administratorUid: administratorUid),
          ),
        ),
      ),
      _AdminActionTile(
        icon: Icons.location_on_outlined,
        title: 'Attendance location records',
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                AdminLocationPage(administratorUid: administratorUid),
          ),
        ),
      ),
      _AdminActionTile(
        icon: Icons.location_off_outlined,
        title: 'Location inactivity',
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const LocationInactivityPage(),
          ),
        ),
      ),
      _AdminActionTile(
        icon: Icons.phone_in_talk_outlined,
        title: 'Call monitoring',
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const AdminCallMonitoringPage(),
          ),
        ),
      ),
      const SizedBox(height: 8),
    ],
  );
}

class NotificationsPage extends StatelessWidget {
  const NotificationsPage({
    super.key,
    required this.userId,
    this.administrator = false,
  });
  final bool administrator;
  final String userId;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Notifications'),
      actions: [
        if (administrator)
          IconButton(
            tooltip: 'Delivery history',
            icon: const Icon(Icons.mark_email_read_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const NotificationDeliveryPage(),
              ),
            ),
          ),
      ],
    ),
    body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('notifications')
          .where('userId', isEqualTo: userId)
          .limit(100)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(
            child: Text('Notifications could not be loaded.'),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final docs = [...snapshot.data!.docs]
          ..sort((a, b) {
            final at = a.data()['createdAt'];
            final bt = b.data()['createdAt'];
            final aDate = at is Timestamp ? at : Timestamp(0, 0);
            final bDate = bt is Timestamp ? bt : Timestamp(0, 0);
            return bDate.compareTo(aDate);
          });
        if (docs.isEmpty) {
          return const _AdminNotice(text: 'You have no notifications.');
        }
        return ListView.builder(
          itemCount: docs.length,
          itemBuilder: (context, index) {
            final doc = docs[index];
            final data = doc.data();
            final read = data['read'] == true;
            return Card(
              color: read
                  ? null
                  : Theme.of(context).colorScheme.secondaryContainer,
              child: ListTile(
                leading: Icon(
                  read
                      ? Icons.notifications_none
                      : Icons.notifications_active_outlined,
                  color: Theme.of(context).colorScheme.primary,
                ),
                title: Text(
                  data['title'] as String? ?? 'Update',
                  style: TextStyle(
                    fontWeight: read ? FontWeight.w500 : FontWeight.w800,
                  ),
                ),
                subtitle: Text(
                  '${data['message'] ?? ''}\n${_time(data['createdAt'])}',
                ),
                isThreeLine: true,
                onTap: () async {
                  if (!read)
                    await doc.reference.update({
                      'read': true,
                      'readAt': FieldValue.serverTimestamp(),
                    });
                  if (context.mounted)
                    await openWorkflowNotice(
                      context,
                      data,
                      administrator: administrator,
                    );
                },
              ),
            );
          },
        );
      },
    ),
  );
}

class EmployeeHolidayCalendarPage extends StatefulWidget {
  const EmployeeHolidayCalendarPage({super.key, required this.userId});
  final String userId;

  @override
  State<EmployeeHolidayCalendarPage> createState() =>
      _EmployeeHolidayCalendarPageState();
}

class _EmployeeHolidayCalendarPageState
    extends State<EmployeeHolidayCalendarPage> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime _selected = DateTime.now();

  String _dateKey(DateTime date) => _keyFromDate(date);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Leave and holiday calendar')),
    body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('holidays')
          .where('isDeleted', isEqualTo: false)
          .snapshots(),
      builder: (context, holidaySnapshot) {
        if (holidaySnapshot.hasError) {
          return const Center(child: Text('The calendar could not be loaded.'));
        }
        if (!holidaySnapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return StreamBuilder<List<Map<String, dynamic>>>(
          stream: const PrimaryDataStore().watchQuery(
            collectionPath: 'leaveRequests',
            filters: [
              {'field': 'userId', 'operator': '==', 'value': widget.userId},
            ],
            limit: 250,
          ),
          builder: (context, leaveSnapshot) {
            if (leaveSnapshot.hasError) {
              return const Center(
                child: Text('Leave days could not be loaded.'),
              );
            }
            if (!leaveSnapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final holidays = holidaySnapshot.data!.docs
                .map((doc) => doc.data())
                .toList();
            final approvedLeave = leaveSnapshot.data!
                .map(
                  (doc) => Map<String, dynamic>.from(
                    (doc['data'] as Map?) ?? const {},
                  ),
                )
                .where((data) => data['status'] == 'approved')
                .toList();
            final selectedKey = _dateKey(_selected);
            final dayHolidays = holidays
                .where((data) => data['date'] == selectedKey)
                .toList();
            final dayLeave = approvedLeave.where((data) {
              final start = data['startDate'] as String? ?? '';
              final end = data['endDate'] as String? ?? '';
              return start.isNotEmpty &&
                  end.isNotEmpty &&
                  selectedKey.compareTo(start) >= 0 &&
                  selectedKey.compareTo(end) <= 0;
            }).toList();
            final offset = (_month.weekday + 6) % 7;
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Previous month',
                        onPressed: () => setState(() {
                          _month = DateTime(_month.year, _month.month - 1);
                        }),
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Expanded(
                        child: Text(
                          '${_monthName(_month.month)} ${_month.year}',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Next month',
                        onPressed: () => setState(() {
                          _month = DateTime(_month.year, _month.month + 1);
                        }),
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: ['M', 'T', 'W', 'T', 'F', 'S', 'S']
                        .map(
                          (day) => Expanded(
                            child: Center(
                              child: Padding(
                                padding: EdgeInsets.symmetric(vertical: 7),
                                child: Text(
                                  day,
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ),
                SizedBox(
                  height: 228,
                  child: GridView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 7,
                          childAspectRatio: 1.3,
                        ),
                    itemCount: 42,
                    itemBuilder: (context, index) {
                      final day = index - offset + 1;
                      final date = DateTime(_month.year, _month.month, day);
                      final inMonth = date.month == _month.month;
                      final key = _dateKey(date);
                      final hasHoliday = holidays.any(
                        (item) => item['date'] == key,
                      );
                      final hasLeave = approvedLeave.any((item) {
                        final start = item['startDate'] as String? ?? '';
                        final end = item['endDate'] as String? ?? '';
                        return start.isNotEmpty &&
                            end.isNotEmpty &&
                            key.compareTo(start) >= 0 &&
                            key.compareTo(end) <= 0;
                      });
                      final selected = _dateKey(_selected) == key;
                      return InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => setState(() => _selected = date),
                        child: Container(
                          margin: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            color: selected
                                ? Theme.of(context).colorScheme.primary
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                '${date.day}',
                                style: TextStyle(
                                  color: selected
                                      ? Colors.white
                                      : inMonth
                                      ? Theme.of(context).colorScheme.onSurface
                                      : Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                  fontWeight: selected
                                      ? FontWeight.w800
                                      : FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (hasHoliday)
                                    _calendarDot(const Color(0xFFB34D59)),
                                  if (hasLeave)
                                    _calendarDot(
                                      selected
                                          ? Colors.white
                                          : Theme.of(context)
                                                .colorScheme
                                                .primary,
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
                      _CalendarLegend(
                        color: Color(0xFFB34D59),
                        label: 'Holiday',
                      ),
                      SizedBox(width: 18),
                      _CalendarLegend(
                        color: Theme.of(context).colorScheme.primary,
                        label: 'Approved leave',
                      ),
                    ],
                  ),
                ),
                const Divider(height: 18),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${_selected.day} ${_monthName(_selected.month)} ${_selected.year}',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: dayHolidays.isEmpty && dayLeave.isEmpty
                      ? const Center(
                          child: Text(
                            'No holiday or approved leave on this day.',
                          ),
                        )
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(12, 6, 12, 20),
                          children: [
                            ...dayHolidays.map(
                              (data) => ListTile(
                                leading: const Icon(
                                  Icons.event_available,
                                  color: Color(0xFFB34D59),
                                ),
                                title: Text(
                                  data['name'] as String? ?? 'Holiday',
                                ),
                                subtitle: Text(
                                  data['description'] as String? ??
                                      'Company holiday',
                                ),
                              ),
                            ),
                            ...dayLeave.map(
                              (data) => ListTile(
                                leading: Icon(
                                  Icons.beach_access_outlined,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                                title: Text(
                                  data['leaveType'] as String? ??
                                      'Approved leave',
                                ),
                                subtitle: Text(
                                  'Approved · ${data['startDate']} to ${data['endDate']}',
                                ),
                              ),
                            ),
                          ],
                        ),
                ),
              ],
            );
          },
        );
      },
    ),
  );
}

class _CalendarLegend extends StatelessWidget {
  const _CalendarLegend({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      _calendarDot(color),
      const SizedBox(width: 6),
      Text(
        label,
        style: TextStyle(
          fontSize: 12,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    ],
  );
}

Widget _calendarDot(Color color) => Container(
  width: 5,
  height: 5,
  margin: const EdgeInsets.symmetric(horizontal: 1),
  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
);

String _monthName(int month) => const [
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
][month - 1];

class HolidayManagementPage extends StatefulWidget {
  const HolidayManagementPage({super.key, required this.administratorUid});
  final String administratorUid;

  @override
  State<HolidayManagementPage> createState() => _HolidayManagementPageState();
}

class _HolidayManagementPageState extends State<HolidayManagementPage> {
  Future<void> _editHoliday({
    DocumentSnapshot<Map<String, dynamic>>? existing,
  }) async {
    final name = TextEditingController(
      text: existing?.data()?['name'] as String? ?? '',
    );
    final date = TextEditingController(
      text: existing?.data()?['date'] as String? ?? _todayKey(),
    );
    final description = TextEditingController(
      text: existing?.data()?['description'] as String? ?? '',
    );
    var type = existing?.data()?['type'] as String? ?? 'mandatory';
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Add holiday' : 'Edit holiday'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Holiday name'),
                ),
                TextField(
                  controller: date,
                  readOnly: true,
                  onTap: () async {
                    final initial =
                        DateTime.tryParse(date.text) ?? DateTime.now();
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: initial,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (picked != null) {
                      setDialogState(() => date.text = _keyFromDate(picked));
                    }
                  },
                  decoration: const InputDecoration(
                    labelText: 'Holiday date',
                    suffixIcon: Icon(Icons.calendar_month_outlined),
                  ),
                ),
                TextField(
                  controller: description,
                  decoration: const InputDecoration(labelText: 'Description'),
                ),
                DropdownButtonFormField<String>(
                  initialValue: type,
                  decoration: const InputDecoration(labelText: 'Type'),
                  items: const [
                    DropdownMenuItem(
                      value: 'mandatory',
                      child: Text('Mandatory'),
                    ),
                    DropdownMenuItem(
                      value: 'optional',
                      child: Text('Optional'),
                    ),
                  ],
                  onChanged: (value) =>
                      setDialogState(() => type = value ?? type),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (save != true) {
      name.dispose();
      date.dispose();
      description.dispose();
      return;
    }
    final parsed = DateTime.tryParse(date.text.trim());
    if (name.text.trim().isEmpty ||
        parsed == null ||
        parsed.toIso8601String().substring(0, 10) != date.text.trim()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Enter a holiday name and a valid YYYY-MM-DD date.'),
          ),
        );
      }
      name.dispose();
      date.dispose();
      description.dispose();
      return;
    }
    final db = FirebaseFirestore.instance;
    final holidayRef = existing?.reference ?? db.collection('holidays').doc();
    final oldData = existing?.data();
    final changeRef = db.collection('holidayChanges').doc();
    final changeType = existing == null ? 'created' : 'modified';
    try {
      await db.runTransaction((tx) async {
        tx.set(holidayRef, {
          'name': name.text.trim(),
          'date': date.text.trim(),
          'description': description.text.trim(),
          'type': type,
          'isDeleted': false,
          'updatedBy': widget.administratorUid,
          'createdAt': oldData?['createdAt'] ?? FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
        tx.set(changeRef, {
          'holidayId': holidayRef.id,
          'changeType': changeType,
          'name': name.text.trim(),
          'previousDate': oldData?['date'] ?? '',
          'updatedDate': date.text.trim(),
          'actorUid': widget.administratorUid,
          'createdAt': FieldValue.serverTimestamp(),
        });
      });
      String? notificationFailure;
      try {
        await _notifyEmployees(
          db,
          changeRef.id,
          title: 'Holiday ${changeType == 'created' ? 'added' : 'changed'}',
          message: changeType == 'created'
              ? '${name.text.trim()} is on ${date.text.trim()}.'
              : '${name.text.trim()} changed from ${oldData?['date'] ?? '—'} to ${date.text.trim()}.',
        );
      } on FirebaseException catch (error) {
        notificationFailure = firestoreActionError(
          error,
          'Sending the holiday notification',
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              notificationFailure == null
                  ? 'Holiday saved.'
                  : 'Holiday saved, but employees were not notified. $notificationFailure',
            ),
          ),
        );
      }
    } on FirebaseException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(firestoreActionError(error, 'Saving the holiday')),
          ),
        );
      }
    } finally {
      name.dispose();
      date.dispose();
      description.dispose();
    }
  }

  Future<void> _deleteHoliday(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    final data = doc.data()!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Move holiday to Trash?'),
        content: Text(
          '${data['name']} will leave the calendar. It can be restored for 60 days. Employees will be notified.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep holiday'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Move to Trash'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final db = FirebaseFirestore.instance;
    final changeRef = db.collection('holidayChanges').doc();
    try {
      await TrashArchiveService.moveToTrash(
        sourceCollection: 'holidays',
        sourceId: doc.id,
        itemType: 'holiday',
        displayName: data['name'] as String? ?? 'Holiday',
        displayDetails:
            '${data['date'] ?? '—'} · ${data['type'] ?? 'mandatory'}',
        administratorUid: widget.administratorUid,
      );
      await changeRef.set({
        'holidayId': doc.id,
        'changeType': 'cancelled',
        'name': data['name'],
        'previousDate': data['date'],
        'updatedDate': '',
        'actorUid': widget.administratorUid,
        'createdAt': FieldValue.serverTimestamp(),
      });
      String? notificationFailure;
      try {
        await _notifyEmployees(
          db,
          changeRef.id,
          title: 'Holiday cancelled',
          message: '${data['name']} on ${data['date']} has been cancelled.',
        );
      } on FirebaseException catch (error) {
        notificationFailure = firestoreActionError(
          error,
          'Sending the holiday cancellation notice',
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              notificationFailure == null
                  ? 'Holiday moved to Trash.'
                  : 'Holiday moved to Trash, but employees were not notified. $notificationFailure',
            ),
          ),
        );
      }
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
              firestoreActionError(error, 'Moving the holiday to Trash'),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Holiday calendar')),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: () => _editHoliday(),
      icon: const Icon(Icons.add),
      label: const Text('Add holiday'),
    ),
    body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('holidays')
          .orderBy('date')
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Holidays could not be loaded.'));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final holidays = snapshot.data!.docs
            .where((doc) => doc.data()['isDeleted'] != true)
            .toList();
        if (holidays.isEmpty) {
          return const _AdminNotice(text: 'No holidays have been added yet.');
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 90),
          children: holidays.map((doc) {
            final data = doc.data();
            return Card(
              child: ListTile(
                leading: Icon(
                  Icons.event,
                  color: Theme.of(context).colorScheme.primary,
                ),
                title: Text(data['name'] as String? ?? 'Holiday'),
                subtitle: Text(
                  '${data['date'] ?? '—'} · ${data['type'] ?? 'mandatory'}',
                ),
                trailing: PopupMenuButton<String>(
                  onSelected: (value) {
                    if (value == 'edit') _editHoliday(existing: doc);
                    if (value == 'delete') _deleteHoliday(doc);
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('Edit')),
                    PopupMenuItem(
                      value: 'delete',
                      child: Text('Move to Trash'),
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        );
      },
    ),
  );
}

Future<void> _notifyEmployees(
  FirebaseFirestore db,
  String changeId, {
  required String title,
  required String message,
}) async {
  final employees = await db
      .collection('users')
      .where('role', isEqualTo: 'employee')
      .where('accountStatus', isEqualTo: 'active')
      .get();
  final docs = employees.docs;
  for (var start = 0; start < docs.length; start += 400) {
    final batch = db.batch();
    final end = (start + 400 < docs.length) ? start + 400 : docs.length;
    for (final employee in docs.sublist(start, end)) {
      final ref = db
          .collection('notifications')
          .doc('${changeId}_${employee.id}');
      batch.set(ref, {
        'userId': employee.id,
        'type': 'holiday',
        'title': title,
        'message': message,
        'changeId': changeId,
        'read': false,
        'createdAt': FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();
  }
}

class _SalarySlabInput {
  _SalarySlabInput({
    String label = '',
    String amount = '',
    this.kind = 'addition',
  }) : label = TextEditingController(text: label),
       amount = TextEditingController(text: amount);

  final TextEditingController label;
  final TextEditingController amount;
  String kind;

  void dispose() {
    label.dispose();
    amount.dispose();
  }
}

class PayrollManagementPage extends StatelessWidget {
  const PayrollManagementPage({
    super.key,
    required this.administratorUid,
    this.employeeId,
  });
  final String administratorUid;
  final String? employeeId;

  Future<void> _configureSalary(
    BuildContext context,
    QueryDocumentSnapshot<Map<String, dynamic>> employee,
    Map<String, dynamic>? current,
  ) async {
    final data = employee.data();
    final base = TextEditingController(
      text: '${current?['baseMonthlySalary'] ?? ''}',
    );
    final slabs = <_SalarySlabInput>[];
    final savedSlabs = current?['salarySlabs'];
    if (savedSlabs is List) {
      for (final item in savedSlabs.whereType<Map>()) {
        slabs.add(
          _SalarySlabInput(
            label: '${item['label'] ?? ''}',
            amount: '${item['amount'] ?? ''}',
            kind: item['kind'] == 'deduction' ? 'deduction' : 'addition',
          ),
        );
      }
    } else {
      final legacyAllowance = current?['fixedAllowance'] as num? ?? 0;
      final legacyDeduction = current?['monthlyDeduction'] as num? ?? 0;
      if (legacyAllowance > 0) {
        slabs.add(
          _SalarySlabInput(
            label: 'Monthly fixed allowance',
            amount: '$legacyAllowance',
          ),
        );
      }
      if (legacyDeduction > 0) {
        slabs.add(
          _SalarySlabInput(
            label: 'Monthly deduction',
            amount: '$legacyDeduction',
            kind: 'deduction',
          ),
        );
      }
    }
    final note = TextEditingController(text: current?['note'] as String? ?? '');
    final effective = TextEditingController(text: _todayKey());
    var error = '';
    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text('Salary · ${data['fullName'] ?? 'Employee'}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: base,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Monthly base salary (₹)',
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Other salary slabs',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton.filledTonal(
                      tooltip: 'Add salary slab',
                      onPressed: () =>
                          setDialogState(() => slabs.add(_SalarySlabInput())),
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
                if (slabs.isEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Use + to add allowances or deductions.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ...slabs.asMap().entries.map((entry) {
                  final index = entry.key;
                  final slab = entry.value;
                  return Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: slab.label,
                                decoration: const InputDecoration(
                                  labelText: 'Slab name',
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Remove slab',
                              onPressed: () => setDialogState(() {
                                slabs.removeAt(index).dispose();
                              }),
                              icon: const Icon(Icons.remove_circle_outline),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: slab.amount,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                decoration: const InputDecoration(
                                  labelText: 'Monthly amount (₹)',
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            DropdownButton<String>(
                              value: slab.kind,
                              items: const [
                                DropdownMenuItem(
                                  value: 'addition',
                                  child: Text('Add'),
                                ),
                                DropdownMenuItem(
                                  value: 'deduction',
                                  child: Text('Deduct'),
                                ),
                              ],
                              onChanged: (value) {
                                if (value != null) {
                                  setDialogState(() => slab.kind = value);
                                }
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                }),
                const SizedBox(height: 16),
                TextField(
                  controller: effective,
                  readOnly: true,
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: dialogContext,
                      initialDate:
                          DateTime.tryParse(effective.text) ?? DateTime.now(),
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (picked != null) {
                      setDialogState(
                        () => effective.text = _keyFromDate(picked),
                      );
                    }
                  },
                  decoration: const InputDecoration(
                    labelText: 'Effective from',
                    suffixIcon: Icon(Icons.calendar_month_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: note,
                  decoration: const InputDecoration(
                    labelText: 'Admin note (optional)',
                  ),
                ),
                if (error.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      error,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final baseValue = double.tryParse(base.text.trim());
                final invalidSlab = slabs.any((slab) {
                  final amount = double.tryParse(slab.amount.text.trim());
                  return slab.label.text.trim().isEmpty ||
                      amount == null ||
                      amount < 0;
                });
                if (baseValue == null || baseValue < 0 || invalidSlab) {
                  setDialogState(
                    () => error = 'Enter a base salary and valid names and amounts for each slab.',
                  );
                  return;
                }
                Navigator.pop(dialogContext, true);
              },
              child: const Text('Save salary'),
            ),
          ],
        ),
      ),
    );
    if (save == true) {
      try {
        final savedSalarySlabs = slabs
            .map(
              (slab) => {
                'label': slab.label.text.trim(),
                'kind': slab.kind,
                'amount': double.parse(slab.amount.text.trim()),
              },
            )
            .toList();
        final allowanceTotal = savedSalarySlabs
            .where((slab) => slab['kind'] == 'addition')
            .fold<double>(
              0,
              (total, slab) => total + (slab['amount'] as double),
            );
        final deductionTotal = savedSalarySlabs
            .where((slab) => slab['kind'] == 'deduction')
            .fold<double>(
              0,
              (total, slab) => total + (slab['amount'] as double),
            );
        await FirebaseFirestore.instance.collection('salaryRecords').add({
          'userId': employee.id,
          'employeeName': data['fullName'] ?? '',
          'employeeId': data['employeeId'] ?? '',
          'baseMonthlySalary': double.parse(base.text.trim()),
          'fixedAllowance': allowanceTotal,
          'monthlyDeduction': deductionTotal,
          'salarySlabs': savedSalarySlabs,
          'effectiveFrom': effective.text,
          'note': note.text.trim(),
          'createdByUid': administratorUid,
          'createdAt': FieldValue.serverTimestamp(),
        });
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Salary configuration saved.')),
          );
        }
      } on FirebaseException catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(firestoreActionError(error, 'Saving the salary')),
            ),
          );
        }
      }
    }
    base.dispose();
    for (final slab in slabs) {
      slab.dispose();
    }
    note.dispose();
    effective.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Employee salary setup')),
    body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('users').snapshots(),
      builder: (context, usersSnapshot) {
        if (usersSnapshot.hasError) {
          return const Center(child: Text('Employees could not be loaded.'));
        }
        if (!usersSnapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final employees = usersSnapshot.data!.docs.where((doc) {
          final data = doc.data();
          return currentEmployee(data) &&
              (employeeId == null || employeeId == doc.id);
        }).toList();
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('salaryRecords')
              .snapshots(),
          builder: (context, salariesSnapshot) {
            if (!salariesSnapshot.hasData && salariesSnapshot.hasError) {
              return const Center(
                child: Text('Salary data could not be loaded.'),
              );
            }
            final latest = <String, Map<String, dynamic>>{};
            for (final doc in salariesSnapshot.data?.docs ?? []) {
              final data = doc.data();
              final uid = data['userId'] as String?;
              if (uid == null) continue;
              final previous = latest[uid];
              if (previous == null ||
                  '${data['effectiveFrom'] ?? ''}'.compareTo(
                        '${previous['effectiveFrom'] ?? ''}',
                      ) >
                      0) {
                latest[uid] = data;
              }
            }
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const _AdminNotice(
                  text: 'Save each salary revision with an effective date. Use Monthly payroll to calculate the period amount, review it, mark it paid and download payslips.',
                ),
                const SizedBox(height: 10),
                ...employees.map((employee) {
                  final data = employee.data();
                  final salary = latest[employee.id];
                  final configured = salary != null;
                  final total =
                      (salary?['baseMonthlySalary'] as num? ?? 0) +
                      (salary?['fixedAllowance'] as num? ?? 0) -
                      (salary?['monthlyDeduction'] as num? ?? 0);
                  return Card(
                    child: ListTile(
                      leading: const CircleAvatar(
                        child: Icon(Icons.payments_outlined),
                      ),
                      title: Text(data['fullName'] as String? ?? 'Employee'),
                      subtitle: Text(
                        configured
                            ? 'Current monthly configured total: ₹${total.toStringAsFixed(2)} · Effective ${salary['effectiveFrom']}'
                            : 'Salary not configured',
                      ),
                      trailing: IconButton(
                        tooltip: 'Configure salary',
                        onPressed: () =>
                            _configureSalary(context, employee, salary),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                    ),
                  );
                }),
                if (employees.isEmpty)
                  const _AdminNotice(text: 'No active employees found.'),
              ],
            );
          },
        );
      },
    ),
  );
}

class EmployeeAttendanceHistoryPage extends StatefulWidget {
  const EmployeeAttendanceHistoryPage({
    super.key,
    required this.employeeUid,
    required this.employeeName,
    required this.employeeId,
    required this.administratorUid,
  });

  final String employeeUid;
  final String employeeName;
  final String employeeId;
  final String administratorUid;

  @override
  State<EmployeeAttendanceHistoryPage> createState() =>
      _EmployeeAttendanceHistoryPageState();
}

typedef _EmployeeDayHistory = ({
  List<Map<String, dynamic>> punches,
  List<Map<String, dynamic>> locations,
  QueryDocumentSnapshot<Map<String, dynamic>>? nextLocationCursor,
  QueryDocumentSnapshot<Map<String, dynamic>>? nextAttemptCursor,
  bool hasMoreLocations,
  bool hasMoreAttempts,
});

class _EmployeeAttendanceHistoryPageState
    extends State<EmployeeAttendanceHistoryPage> {
  static const int _locationPageSize = 100;

  DateTime _selectedDay = indiaBusinessTime(DateTime.now());
  late DateTime _calendarMonth = DateTime(
    _selectedDay.year,
    _selectedDay.month,
  );
  late Future<Map<String, String>> _calendarMarksFuture;
  DateTimeRange? _locationRange;
  String _locationSourceFilter = 'all';
  String _locationStatusFilter = 'all';
  bool _savingDefaultDay = false;
  bool _loadingMoreLocations = false;
  bool _hasMoreLocations = false;
  bool _hasMoreAttempts = false;
  QueryDocumentSnapshot<Map<String, dynamic>>? _nextLocationCursor;
  QueryDocumentSnapshot<Map<String, dynamic>>? _nextAttemptCursor;
  final List<Map<String, dynamic>> _additionalLocations = [];
  late Future<_EmployeeDayHistory> _historyFuture;

  String get _workDate => _keyFromDate(_selectedDay);

  @override
  void initState() {
    super.initState();
    _historyFuture = _loadInitialDay();
    _calendarMarksFuture = _loadCalendarMarks(_calendarMonth);
  }

  Future<Map<String, String>> _loadCalendarMarks(DateTime month) async {
    final start = _keyFromDate(DateTime(month.year, month.month, 1));
    final end = _keyFromDate(DateTime(month.year, month.month + 1, 0));
    final db = FirebaseFirestore.instance;
    final results = await Future.wait([
      db
          .collection('attendance')
          .where('workDate', isGreaterThanOrEqualTo: start)
          .where('workDate', isLessThanOrEqualTo: end)
          .get(),
      db
          .collection('attendanceDays')
          .where('workDate', isGreaterThanOrEqualTo: start)
          .where('workDate', isLessThanOrEqualTo: end)
          .get(),
      db
          .collection('leaveRequests')
          .where('userId', isEqualTo: widget.employeeUid)
          .get(),
    ]);
    final marks = <String, String>{};
    for (final doc in results[1].docs) {
      final row = doc.data();
      if (row['userId'] != widget.employeeUid) continue;
      final date = row['workDate']?.toString();
      final status = (row['attendanceStatus'] ?? '').toString().toLowerCase();
      if (date == null || date.compareTo(start) < 0 || date.compareTo(end) > 0)
        continue;
      if (status.contains('half'))
        marks[date] = 'HD';
      else if (status.contains('leave'))
        marks[date] = 'L';
      else if (status.contains('absent'))
        marks[date] = 'A';
      else if (status.isNotEmpty)
        marks[date] = 'P';
    }
    for (final doc in results[0].docs) {
      final row = doc.data();
      if (row['userId'] != widget.employeeUid || row['voided'] == true)
        continue;
      final date = row['workDate']?.toString();
      if (date == null || date.compareTo(start) < 0 || date.compareTo(end) > 0)
        continue;
      if (row['eventType'] == 'checkIn' || row['eventType'] == 'checkOut') {
        marks[date] = 'P';
      }
    }
    for (final doc in results[2].docs) {
      final row = doc.data();
      if (row['status'] != 'approved') continue;
      final from = row['startDate']?.toString();
      final to = row['endDate']?.toString();
      if (from == null || to == null) continue;
      final first = from.compareTo(start) < 0 ? start : from;
      final last = to.compareTo(end) > 0 ? end : to;
      if (first.compareTo(last) > 0) continue;
      var day = DateTime.parse(first);
      final lastDay = DateTime.parse(last);
      while (!day.isAfter(lastDay)) {
        final key = _keyFromDate(day);
        if (marks[key] != 'P') {
          final portion = row['leavePortion']?.toString() ?? 'full';
          marks[key] = portion == 'full' ? 'L' : 'HD';
        }
        day = day.add(const Duration(days: 1));
      }
    }
    final today = indiaBusinessTime(DateTime.now());
    for (
      var day = DateTime(month.year, month.month, 1);
      day.month == month.month;
      day = day.add(const Duration(days: 1))
    ) {
      final key = _keyFromDate(day);
      if (day.isBefore(DateTime(today.year, today.month, today.day)) &&
          day.weekday != DateTime.sunday &&
          !marks.containsKey(key)) {
        marks[key] = 'A';
      }
    }
    return marks;
  }

  void _changeCalendarMonth(int offset) {
    final next = DateTime(_calendarMonth.year, _calendarMonth.month + offset);
    final today = indiaBusinessTime(DateTime.now());
    if (next.isAfter(DateTime(today.year, today.month))) return;
    setState(() {
      _calendarMonth = next;
      _calendarMarksFuture = _loadCalendarMarks(next);
    });
  }

  Widget _attendanceCalendar() => FutureBuilder<Map<String, String>>(
    future: _calendarMarksFuture,
    builder: (context, snapshot) {
      final marks = snapshot.data ?? const <String, String>{};
      final first = DateTime(_calendarMonth.year, _calendarMonth.month, 1);
      final leading = first.weekday % 7;
      final days = DateTime(
        _calendarMonth.year,
        _calendarMonth.month + 1,
        0,
      ).day;
      final cells = ((leading + days + 6) ~/ 7) * 7;
      final theme = Theme.of(context);
      Color markColor(String? code) => switch (code) {
        'P' => const Color(0xFF16845B),
        'A' => theme.colorScheme.error,
        'HD' => const Color(0xFFB7791F),
        'L' => theme.colorScheme.primary,
        _ => theme.colorScheme.onSurfaceVariant,
      };
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: () => _changeCalendarMonth(-1),
                    icon: const Icon(Icons.chevron_left),
                    tooltip: 'Previous month',
                  ),
                  Expanded(
                    child: Center(
                      child: Text(
                        '${_monthName(_calendarMonth.month)} ${_calendarMonth.year}',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => _changeCalendarMonth(1),
                    icon: const Icon(Icons.chevron_right),
                    tooltip: 'Next month',
                  ),
                ],
              ),
              Row(
                children: ['S', 'M', 'T', 'W', 'T', 'F', 'S']
                    .map(
                      (d) => Expanded(
                        child: Center(
                          child: Text(
                            d,
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 4),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: cells,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  childAspectRatio: 1.02,
                ),
                itemBuilder: (context, index) {
                  final number = index - leading + 1;
                  if (number < 1 || number > days)
                    return const SizedBox.shrink();
                  final date = DateTime(
                    _calendarMonth.year,
                    _calendarMonth.month,
                    number,
                  );
                  final key = _keyFromDate(date);
                  final code = marks[key];
                  final selected = key == _workDate;
                  return Tooltip(
                    message: code == null ? key : '$key · $code',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(9),
                      onTap: () => _reloadHistory(selectedDay: date),
                      child: Container(
                        margin: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: selected
                              ? theme.colorScheme.primaryContainer
                              : null,
                          borderRadius: BorderRadius.circular(9),
                          border: selected
                              ? Border.all(
                                  color: theme.colorScheme.primary,
                                  width: 1.5,
                                )
                              : null,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              '$number',
                              style: TextStyle(
                                fontWeight: selected
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                              ),
                            ),
                            if (code != null)
                              Container(
                                margin: const EdgeInsets.only(top: 2),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: markColor(code)
                                      .withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  code,
                                  style: TextStyle(
                                    fontSize: 10,
                                    height: 1.2,
                                    fontWeight: FontWeight.bold,
                                    color: markColor(code),
                                  ),
                                ),
                              )
                            else
                              const SizedBox(height: 14),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
              if (snapshot.hasError)
                const Text('Attendance markings could not be loaded.'),
              const SizedBox(height: 6),
              const Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  _CalendarLegend(color: Color(0xFF16845B), label: 'P Present'),
                  _CalendarLegend(color: Color(0xFFB3261E), label: 'A Absent'),
                  _CalendarLegend(
                    color: Color(0xFFB7791F),
                    label: 'HD Half day',
                  ),
                  _CalendarLegend(color: Color(0xFF6750A4), label: 'L Leave'),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );

  Future<_EmployeeDayHistory> _loadInitialDay() async {
    final page = await _loadDay();
    _nextLocationCursor = page.nextLocationCursor;
    _nextAttemptCursor = page.nextAttemptCursor;
    _hasMoreLocations = page.hasMoreLocations;
    _hasMoreAttempts = page.hasMoreAttempts;
    return page;
  }

  void _reloadHistory({
    DateTime? selectedDay,
    DateTimeRange? locationRange,
    bool clearLocationRange = false,
  }) {
    setState(() {
      if (selectedDay != null) {
        _selectedDay = selectedDay;
        if (selectedDay.year != _calendarMonth.year ||
            selectedDay.month != _calendarMonth.month) {
          _calendarMonth = DateTime(selectedDay.year, selectedDay.month);
          _calendarMarksFuture = _loadCalendarMarks(_calendarMonth);
        }
      }
      if (clearLocationRange) {
        _locationRange = null;
      } else if (locationRange != null) {
        _locationRange = locationRange;
      }
      _additionalLocations.clear();
      _nextLocationCursor = null;
      _nextAttemptCursor = null;
      _hasMoreLocations = false;
      _hasMoreAttempts = false;
      _historyFuture = _loadInitialDay();
    });
  }

  Future<void> _loadMoreLocations() async {
    final cursor = _nextLocationCursor;
    final attemptCursor = _nextAttemptCursor;
    if (_loadingMoreLocations ||
        (!_hasMoreLocations && !_hasMoreAttempts) ||
        (_hasMoreLocations && cursor == null) ||
        (_hasMoreAttempts && attemptCursor == null))
      return;
    setState(() => _loadingMoreLocations = true);
    try {
      final page = await _loadDay(
        locationStartAfter: cursor,
        attemptStartAfter: attemptCursor,
        loadLocations: _hasMoreLocations,
        loadAttempts: _hasMoreAttempts,
      );
      if (!mounted) return;
      setState(() {
        _additionalLocations.addAll(page.locations);
        _nextLocationCursor = page.nextLocationCursor;
        _nextAttemptCursor = page.nextAttemptCursor;
        _hasMoreLocations = page.hasMoreLocations;
        _hasMoreAttempts = page.hasMoreAttempts;
      });
    } on FirebaseException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(firestoreActionError(error, 'Loading history')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingMoreLocations = false);
    }
  }

  Future<void> _chooseLocationRange() async {
    final initial =
        _locationRange ?? DateTimeRange(start: _selectedDay, end: _selectedDay);
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: indiaBusinessTime(DateTime.now()),
      initialDateRange: initial,
      helpText: 'Choose a location history date range',
    );
    if (range == null || !mounted) return;
    _reloadHistory(locationRange: range);
  }

  Future<void> _reviewOfflinePunches() async {
    final db = FirebaseFirestore.instance;
    final day = _workDate;
    final refs = [
      for (final kind in ['in', 'out'])
        db.doc('attendance/${widget.employeeUid}_${day}_$kind'),
    ];
    try {
      final rows = await Future.wait(refs.map((ref) => ref.get()));
      final pending = rows
          .where(
            (doc) =>
                doc.data()?['networkStatus'] == 'offline' &&
                doc.data()?['voided'] != true &&
                doc.data()?['clockApprovedBy'] == null,
          )
          .toList();
      if (!mounted) return;
      if (pending.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No offline punches need approval for this date.'),
          ),
        );
        return;
      }
      final approved = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Approve phone-recorded times?'),
          content: Text(
            [
              day,
              ...pending.map(
                (d) =>
                    "${d.data()?['eventType']} · ${_historyDateTime(d.data()?['eventAt'])}",
              ),
            ].join('\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Approve for payroll'),
            ),
          ],
        ),
      );
      if (approved != true) return;
      final audit = db.collection('auditLogs').doc();
      await db.runTransaction((tx) async {
        final fresh = await Future.wait(
          pending.map((d) => tx.get(d.reference)),
        );
        for (var i = 0; i < fresh.length; i++) {
          final row = fresh[i].data();
          if (row?['eventAt'] != pending[i].data()?['eventAt'] ||
              row?['createdAt'] != pending[i].data()?['createdAt'] ||
              row?['voided'] == true ||
              row?['networkStatus'] != 'offline' ||
              row?['clockApprovedBy'] != null) {
            throw StateError('Attendance changed. Review the date again.');
          }
          tx.update(fresh[i].reference, {
            'clockApprovedBy': widget.administratorUid,
            'clockApprovedAt': FieldValue.serverTimestamp(),
            'clockAuditId': audit.id,
          });
        }
        tx.set(audit, {
          'action': 'offline_attendance_review',
          'performedByUid': widget.administratorUid,
          'targetUserId': widget.employeeUid,
          'workDate': day,
          'recordIds': fresh.map((d) => d.id).toList(),
          'punches': fresh.map((d) => d.data()).toList(),
          'createdAt': FieldValue.serverTimestamp(),
        });
      });
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Offline times approved for payroll.')),
        );
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not approve these punches. Refresh this date and retry.',
            ),
          ),
        );
    }
  }

  Future<void> _applyDefaultDay() async {
    final db = FirebaseFirestore.instance;
    Map<String, dynamic> settings;
    try {
      settings = (await db.doc('appSettings/organization').get()).data() ?? {};
    } on FirebaseException {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not load the office schedule.')),
        );
      return;
    }
    if (!mounted) return;
    final start =
        settings['workStartMinute'] as int? ?? standardWorkStartMinute;
    final saturday = _selectedDay.weekday == DateTime.saturday;
    final end =
        (saturday ? settings['saturdayEndMinute'] : settings['workEndMinute'])
            as int? ??
        (saturday ? saturdayFullDayCutoffMinute : weekdayWorkEndMinute);
    final schedule = '${formatWorkMinute(start)}–${formatWorkMinute(end)} IST';
    final reasonController = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, updateDialog) => AlertDialog(
          title: const Text('Set standard attendance?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Set ${widget.employeeName}’s attendance on $_workDate to $schedule? Existing punches will be kept in the audit history.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: reasonController,
                maxLength: 240,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Reason for correction',
                ),
                onChanged: (_) => updateDialog(() {}),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: reasonController.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(
                      dialogContext,
                      reasonController.text.trim(),
                    ),
              child: const Text('Apply standard day'),
            ),
          ],
        ),
      ),
    );
    reasonController.dispose();
    if (reason == null || reason.isEmpty || !mounted) return;
    setState(() => _savingDefaultDay = true);

    final inRef = db
        .collection('attendance')
        .doc('${widget.employeeUid}_${_workDate}_in');
    final outRef = db
        .collection('attendance')
        .doc('${widget.employeeUid}_${_workDate}_out');
    try {
      final employee = await db
          .collection('users')
          .doc(widget.employeeUid)
          .get();
      if (employee.data() == null ||
          !employeeAttendanceDateAllowed(
            _selectedDay,
            employeeJoiningDate(employee.data()!),
          )) {
        throw StateError('That date is before the employee’s joining date.');
      }
      if (_selectedDay.weekday == DateTime.sunday) {
        throw StateError('Standard office attendance cannot be set on Sunday.');
      }

      final midnight = DateTime.utc(
        _selectedDay.year,
        _selectedDay.month,
        _selectedDay.day,
      ).subtract(indiaStandardOffset);
      final checkInAt = Timestamp.fromDate(
        midnight.add(Duration(minutes: start)),
      );
      final checkOutAt = Timestamp.fromDate(
        midnight.add(Duration(minutes: end)),
      );
      final auditRef = db.collection('auditLogs').doc();
      await db.runTransaction((transaction) async {
        final currentPunches = await Future.wait([
          transaction.get(inRef),
          transaction.get(outRef),
        ]);
        final archives = await Future.wait(
          currentPunches.map(
            (punch) => transaction.get(
              db.collection('attendanceArchives').doc(punch.id),
            ),
          ),
        );
        for (var i = 0; i < currentPunches.length; i++) {
          if (currentPunches[i].exists) {
            writeAttendanceArchive(
              transaction,
              currentPunches[i],
              archives[i],
              actorUid: widget.administratorUid,
              clearRequestId: auditRef.id,
            );
          }
        }
        transaction.set(inRef, {
          'userId': widget.employeeUid,
          'eventType': 'checkIn',
          'workDate': _workDate,
          'eventAt': checkInAt,
          'createdAt': FieldValue.serverTimestamp(),
          'source': 'admin_standard_day',
          'adminUid': widget.administratorUid,
        });
        transaction.set(outRef, {
          'userId': widget.employeeUid,
          'eventType': 'checkOut',
          'workDate': _workDate,
          'eventAt': checkOutAt,
          'createdAt': FieldValue.serverTimestamp(),
          'source': 'admin_standard_day',
          'adminUid': widget.administratorUid,
        });
        transaction.set(
          db
              .collection('attendanceDays')
              .doc('${widget.employeeUid}_$_workDate'),
          {
            'userId': widget.employeeUid,
            'workDate': _workDate,
            'checkInAt': checkInAt,
            'checkOutAt': checkOutAt,
            'attendanceStatus': _selectedDay.weekday == DateTime.saturday
                ? 'full_day'
                : 'present',
            'lateArrival': false,
            'earlyDeparture': false,
            'dateMismatch': false,
            'source': 'admin_standard_day',
            'updatedByUid': widget.administratorUid,
            'evaluatedAt': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true),
        );
        transaction.set(auditRef, {
          'action': 'attendance_set_to_default',
          'performedByUid': widget.administratorUid,
          'targetUserId': widget.employeeUid,
          'targetRecord': 'attendance/${widget.employeeUid}_$_workDate',
          'workDate': _workDate,
          'reason': reason,
          'previousCheckIn': currentPunches[0].data()?['eventAt'],
          'previousCheckOut': currentPunches[1].data()?['eventAt'],
          'revisedCheckIn': checkInAt,
          'revisedCheckOut': checkOutAt,
          'revisedStatus': _selectedDay.weekday == DateTime.saturday
              ? 'full_day'
              : 'present',
          'createdAt': FieldValue.serverTimestamp(),
          'outcome': 'success',
        });
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Standard attendance saved. It will appear in the next payroll calculation and payslip attendance count.',
            ),
          ),
        );
        _reloadHistory();
      }
    } on StateError catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } on FirebaseException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(firestoreActionError(error, 'Saving attendance')),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not set standard attendance.')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingDefaultDay = false);
    }
  }

  Future<_EmployeeDayHistory> _loadDay({
    QueryDocumentSnapshot<Map<String, dynamic>>? locationStartAfter,
    QueryDocumentSnapshot<Map<String, dynamic>>? attemptStartAfter,
    bool loadLocations = true,
    bool loadAttempts = true,
  }) async {
    final db = FirebaseFirestore.instance;
    Query<Map<String, dynamic>> locationsQuery = db
        .collection('locations')
        .where('userId', isEqualTo: widget.employeeUid);
    final range = _locationRange;
    if (range == null) {
      locationsQuery = locationsQuery.where('workDate', isEqualTo: _workDate);
    } else {
      final startUtc = DateTime.utc(
        range.start.year,
        range.start.month,
        range.start.day,
      ).subtract(const Duration(hours: 5, minutes: 30));
      final endUtc =
          DateTime.utc(range.end.year, range.end.month, range.end.day)
              .add(const Duration(days: 1))
              .subtract(const Duration(hours: 5, minutes: 30));
      locationsQuery = locationsQuery
          .where(
            'capturedAt',
            isGreaterThanOrEqualTo: Timestamp.fromDate(startUtc),
          )
          .where('capturedAt', isLessThan: Timestamp.fromDate(endUtc));
    }
    Query<Map<String, dynamic>> pagedLocationsQuery = locationsQuery.orderBy(
      'capturedAt',
      descending: true,
    );
    if (locationStartAfter != null) {
      pagedLocationsQuery = pagedLocationsQuery.startAfterDocument(
        locationStartAfter,
      );
    }
    Query<Map<String, dynamic>> attemptsQuery = db
        .collection('locationAttemptEvents')
        .where('userId', isEqualTo: widget.employeeUid);
    if (range == null) {
      final startUtc = DateTime.utc(
        _selectedDay.year,
        _selectedDay.month,
        _selectedDay.day,
      ).subtract(const Duration(hours: 5, minutes: 30));
      final endUtc = DateTime.utc(
        _selectedDay.year,
        _selectedDay.month,
        _selectedDay.day + 1,
      ).subtract(const Duration(hours: 5, minutes: 30));
      attemptsQuery = attemptsQuery
          .where(
            'eventAt',
            isGreaterThanOrEqualTo: Timestamp.fromDate(startUtc),
          )
          .where('eventAt', isLessThan: Timestamp.fromDate(endUtc));
    } else {
      final startUtc = DateTime.utc(
        range.start.year,
        range.start.month,
        range.start.day,
      ).subtract(const Duration(hours: 5, minutes: 30));
      final endUtc =
          DateTime.utc(range.end.year, range.end.month, range.end.day)
              .add(const Duration(days: 1))
              .subtract(const Duration(hours: 5, minutes: 30));
      attemptsQuery = attemptsQuery
          .where(
            'eventAt',
            isGreaterThanOrEqualTo: Timestamp.fromDate(startUtc),
          )
          .where('eventAt', isLessThan: Timestamp.fromDate(endUtc));
    }
    attemptsQuery = attemptsQuery.orderBy('eventAt', descending: true);
    if (attemptStartAfter != null) {
      attemptsQuery = attemptsQuery.startAfterDocument(attemptStartAfter);
    }
    final results = await Future.wait<QuerySnapshot<Map<String, dynamic>>>([
      db
          .collection('attendance')
          .where('userId', isEqualTo: widget.employeeUid)
          .where('workDate', isEqualTo: _workDate)
          .get(),
      if (loadLocations) pagedLocationsQuery.limit(_locationPageSize + 1).get(),
      if (loadAttempts) attemptsQuery.limit(_locationPageSize + 1).get(),
    ]);
    var resultIndex = 1;
    final locationSnapshot = loadLocations ? results[resultIndex++] : null;
    final attemptSnapshot = loadAttempts ? results[resultIndex] : null;
    final punches =
        results[0].docs
            .map((doc) => doc.data())
            .where((row) => row['voided'] != true)
            .toList()
          ..sort(
            (a, b) =>
                _historyTimestamp(a['eventAt'])
                    .compareTo(_historyTimestamp(b['eventAt'])),
          );
    final locationDocs =
        locationSnapshot?.docs ??
        const <QueryDocumentSnapshot<Map<String, dynamic>>>[];
    final pageDocs = locationDocs.take(_locationPageSize).toList();
    final attemptDocs =
        attemptSnapshot?.docs ??
        const <QueryDocumentSnapshot<Map<String, dynamic>>>[];
    final pageAttemptDocs = attemptDocs.take(_locationPageSize).toList();
    final locations =
        <Map<String, dynamic>>[
          ...pageDocs.map((doc) => doc.data()),
          ...pageAttemptDocs.map((doc) {
            final data = doc.data();
            final eventAt = data['eventAt'];
            final source = data['source']?.toString() ?? 'automatic';
            return <String, dynamic>{
              ...data,
              'eventId': doc.id,
              'capturedAt': eventAt,
              'source': source == 'automatic' ? 'automatic' : 'admin_fetch',
              'fetchStatus': 'failed',
              'trackingStatus': 'failed',
              'syncStatus': 'synced',
              'locationChangeStatus': 'unknown',
            };
          }),
        ]..sort(
          (a, b) =>
              _historyTimestamp(b['capturedAt'])
                  .compareTo(_historyTimestamp(a['capturedAt'])),
        );
    return (
      punches: punches,
      locations: locations,
      nextLocationCursor: loadLocations
          ? (pageDocs.isEmpty ? null : pageDocs.last)
          : locationStartAfter,
      nextAttemptCursor: loadAttempts
          ? (pageAttemptDocs.isEmpty ? null : pageAttemptDocs.last)
          : attemptStartAfter,
      hasMoreLocations:
          loadLocations && locationDocs.length > _locationPageSize,
      hasMoreAttempts: loadAttempts && attemptDocs.length > _locationPageSize,
    );
  }

  Future<void> _exportLocationHistory(
    _EmployeeDayHistory firstPage, {
    required bool asPdf,
  }) async {
    final allLocations = <Map<String, dynamic>>[
      ...firstPage.locations,
      ..._additionalLocations,
    ];
    var locationCursor = _nextLocationCursor;
    var attemptCursor = _nextAttemptCursor;
    var hasMoreLocations = _hasMoreLocations;
    var hasMoreAttempts = _hasMoreAttempts;
    try {
      while (hasMoreLocations || hasMoreAttempts) {
        final nextPage = await _loadDay(
          locationStartAfter: locationCursor,
          attemptStartAfter: attemptCursor,
          loadLocations: hasMoreLocations,
          loadAttempts: hasMoreAttempts,
        );
        allLocations.addAll(nextPage.locations);
        locationCursor = nextPage.nextLocationCursor;
        attemptCursor = nextPage.nextAttemptCursor;
        hasMoreLocations = nextPage.hasMoreLocations;
        hasMoreAttempts = nextPage.hasMoreAttempts;
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not load complete location history: $error'),
          ),
        );
      }
      return;
    }
    final locations =
        allLocations.where((row) {
          final sourceMatches =
              _locationSourceFilter == 'all' ||
              row['source'] == _locationSourceFilter;
          final status = _locationStatusFilter;
          final statusMatches =
              status == 'all' ||
              row['fetchStatus'] == status ||
              row['trackingStatus'] == status ||
              row['syncStatus'] == status;
          return sourceMatches && statusMatches;
        }).toList()..sort(
          (a, b) =>
              _historyTimestamp(b['capturedAt'])
                  .compareTo(_historyTimestamp(a['capturedAt'])),
        );
    if (locations.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No location records match these filters.'),
        ),
      );
      return;
    }
    final rows = <List<String>>[
      [
        'Employee',
        'Employee ID',
        'Captured at (IST)',
        'Source',
        'Status',
        'Latitude',
        'Longitude',
        'Accuracy (m)',
        'Distance moved (m)',
        'Location change',
        'Sync status',
      ],
      ...locations.map(
        (row) => [
          widget.employeeName,
          widget.employeeId,
          _historyDateTime(row['capturedAt']),
          _locationSourceLabel(row['source']),
          '${row['fetchStatus'] ?? row['trackingStatus'] ?? 'unknown'}',
          '${row['latitude'] ?? ''}',
          '${row['longitude'] ?? ''}',
          '${row['accuracyMeters'] ?? ''}',
          '${row['distanceFromPreviousMeters'] ?? ''}',
          '${row['locationChangeStatus'] ?? 'unknown'}',
          '${row['syncStatus'] ?? 'unknown'}',
        ],
      ),
    ];
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
    try {
      if (asPdf) {
        final report = pw.Document();
        report.addPage(
          pw.MultiPage(
            pageFormat: PdfPageFormat.a4.landscape,
            build: (_) => [
              pw.Text(
                'Ech El Bee · ${widget.employeeName} · Location History',
                style: pw.TextStyle(
                  fontSize: 17,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 10),
              pw.TableHelper.fromTextArray(
                data: rows,
                headerDecoration: const pw.BoxDecoration(
                  color: PdfColor.fromInt(0xFFFCE3D6),
                ),
                headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                cellStyle: const pw.TextStyle(fontSize: 7),
                cellPadding: const pw.EdgeInsets.all(4),
              ),
            ],
          ),
        );
        if (!mounted) return;
        await saveAndOfferPdf(
          context,
          name: 'echelbee_location_${widget.employeeId}_$stamp',
          bytes: await report.save(),
        );
      } else {
        final workbook = Excel.createExcel();
        workbook.rename('Sheet1', 'Location history');
        final sheet = workbook['Location history'];
        for (final row in rows) {
          sheet.appendRow(row.map(TextCellValue.new).toList());
        }
        final bytes = workbook.encode();
        if (bytes == null) throw StateError('Could not create Excel file.');
        await FileSaver.instance.saveToDownloads(
          name: 'echelbee_location_${widget.employeeId}_$stamp',
          bytes: Uint8List.fromList(bytes),
          fileExtension: 'xlsx',
          mimeType: MimeType.custom,
          customMimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          subfolder: 'EchElBeeFSM',
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              asPdf ? 'PDF history exported.' : 'Excel history exported.',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not export location history: $error')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.employeeName)),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _AdminEmployeeSessionCard(
          employeeUid: widget.employeeUid,
          administratorUid: widget.administratorUid,
        ),
        _attendanceCalendar(),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '$_workDate · Employee ID ${widget.employeeId.isEmpty ? '—' : widget.employeeId}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: 'Refresh this day',
                onPressed: _reloadHistory,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        TextButton.icon(
          onPressed: _reviewOfflinePunches,
          icon: const Icon(Icons.offline_pin_outlined),
          label: const Text('Review offline punch times'),
        ),
        OutlinedButton.icon(
          onPressed: _savingDefaultDay ? null : _applyDefaultDay,
          icon: _savingDefaultDay
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.schedule_outlined),
          label: const Text('Set standard attendance'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _chooseLocationRange,
          icon: const Icon(Icons.date_range_outlined),
          label: Text(
            _locationRange == null
                ? 'Choose location history date range'
                : 'Location history · ${_keyFromDate(_locationRange!.start)} to ${_keyFromDate(_locationRange!.end)}',
          ),
        ),
        if (_locationRange != null)
          TextButton.icon(
            onPressed: () => _reloadHistory(clearLocationRange: true),
            icon: const Icon(Icons.clear),
            label: const Text('Show selected date only'),
          ),
        const SizedBox(height: 10),
        FutureBuilder<_EmployeeDayHistory>(
          future: _historyFuture,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const _AdminNotice(
                text: 'Attendance and location records could not be loaded.',
              );
            }
            if (!snapshot.hasData) {
              return const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final data = snapshot.data!;
            final inPunch = data.punches
                .where((row) => row['eventType'] == 'checkIn')
                .firstOrNull;
            final outPunch = data.punches
                .where((row) => row['eventType'] == 'checkOut')
                .firstOrNull;
            final loadedLocations = <Map<String, dynamic>>[
              ...data.locations,
              ..._additionalLocations,
            ];
            final filteredLocations = loadedLocations.where((row) {
              final sourceMatches =
                  _locationSourceFilter == 'all' ||
                  row['source'] == _locationSourceFilter;
              final status = _locationStatusFilter;
              final statusMatches =
                  status == 'all' ||
                  row['fetchStatus'] == status ||
                  row['trackingStatus'] == status ||
                  row['syncStatus'] == status;
              return sourceMatches && statusMatches;
            }).toList();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Attendance',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Check-in · ${_historyTime(inPunch?['eventAt'])}'),
                        if (inPunch != null)
                          _HistoryCoordinates(
                            data: inPunch,
                            prefix: 'Punch-in',
                          ),
                        const SizedBox(height: 6),
                        Text(
                          'Check-out · ${_historyTime(outPunch?['eventAt'])}',
                        ),
                        if (outPunch != null)
                          _HistoryCoordinates(
                            data: outPunch,
                            prefix: 'Punch-out',
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Location history · ${filteredLocations.length} matching in ${loadedLocations.length} loaded',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: 200,
                      child: DropdownButtonFormField<String>(
                        value: _locationSourceFilter,
                        decoration: const InputDecoration(labelText: 'Source'),
                        items: const [
                          DropdownMenuItem(
                            value: 'all',
                            child: Text('All sources'),
                          ),
                          DropdownMenuItem(
                            value: 'automatic',
                            child: Text('Automatic'),
                          ),
                          DropdownMenuItem(
                            value: 'admin_fetch',
                            child: Text('Admin fetch'),
                          ),
                          DropdownMenuItem(
                            value: 'attendance_check_in',
                            child: Text('Punch-in'),
                          ),
                          DropdownMenuItem(
                            value: 'attendance_check_out',
                            child: Text('Punch-out'),
                          ),
                        ],
                        onChanged: (value) => setState(
                          () => _locationSourceFilter = value ?? 'all',
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 180,
                      child: DropdownButtonFormField<String>(
                        value: _locationStatusFilter,
                        decoration: const InputDecoration(labelText: 'Status'),
                        items: const [
                          DropdownMenuItem(
                            value: 'all',
                            child: Text('All statuses'),
                          ),
                          DropdownMenuItem(
                            value: 'success',
                            child: Text('Successful'),
                          ),
                          DropdownMenuItem(
                            value: 'failed',
                            child: Text('Failed'),
                          ),
                          DropdownMenuItem(
                            value: 'pending',
                            child: Text('Waiting to sync'),
                          ),
                          DropdownMenuItem(
                            value: 'synced',
                            child: Text('Synced'),
                          ),
                        ],
                        onChanged: (value) => setState(
                          () => _locationStatusFilter = value ?? 'all',
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed:
                          filteredLocations.isEmpty &&
                              !_hasMoreLocations &&
                              !_hasMoreAttempts
                          ? null
                          : () => _exportLocationHistory(data, asPdf: true),
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('Export PDF'),
                    ),
                    OutlinedButton.icon(
                      onPressed:
                          filteredLocations.isEmpty &&
                              !_hasMoreLocations &&
                              !_hasMoreAttempts
                          ? null
                          : () => _exportLocationHistory(data, asPdf: false),
                      icon: const Icon(Icons.table_view_outlined),
                      label: const Text('Export Excel'),
                    ),
                  ],
                ),
                if (filteredLocations.isEmpty)
                  const _AdminNotice(
                    text: 'No saved location fixes match this date and filter.',
                  )
                else
                  ...filteredLocations.asMap().entries.map((entry) {
                    final index = entry.key;
                    final location = entry.value;
                    final latitude = location['latitude'];
                    final longitude = location['longitude'];
                    final previous = index + 1 < filteredLocations.length
                        ? filteredLocations[index + 1]
                        : null;
                    return Card(
                      child: ListTile(
                        leading: const Icon(Icons.location_on_outlined),
                        title: Text(
                          _historyTime(
                            location['capturedAt'] ?? location['updatedAt'],
                          ),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Source · ${_locationSourceLabel(location['source'])}',
                            ),
                            if (latitude is num && longitude is num)
                              AdminLocationCoordinate(
                                latitude: latitude.toDouble(),
                                longitude: longitude.toDouble(),
                              ),
                            if (previous != null)
                              Text(_locationMovement(location, previous)),
                          ],
                        ),
                        isThreeLine: true,
                      ),
                    );
                  }),
                if (_hasMoreLocations || _hasMoreAttempts)
                  Center(
                    child: OutlinedButton.icon(
                      onPressed: _loadingMoreLocations
                          ? null
                          : _loadMoreLocations,
                      icon: _loadingMoreLocations
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.expand_more),
                      label: Text(
                        _loadingMoreLocations
                            ? 'Loading location records…'
                            : 'Load next $_locationPageSize records',
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    ),
  );
}

class LateArrivalPenaltyApprovalsPage extends StatelessWidget {
  const LateArrivalPenaltyApprovalsPage({
    super.key,
    required this.administratorUid,
  });

  final String administratorUid;

  Future<double?> _loadCurrentCasualBalance(
    String userId,
    DateTime through,
  ) async {
    final db = FirebaseFirestore.instance;
    final period =
        '${through.year.toString().padLeft(4, '0')}-'
        '${through.month.toString().padLeft(2, '0')}';
    final values = await Future.wait([
      db.collection('users').doc(userId).get(),
      db.collection('appSettings').doc('organization').get(),
      db.collection('holidays').where('isDeleted', isEqualTo: false).get(),
      db
          .collection('leaveRequests')
          .where('userId', isEqualTo: userId)
          .where('status', isEqualTo: 'approved')
          .get(),
      db
          .collection('lateArrivalPenaltyLedger')
          .where('userId', isEqualTo: userId)
          .where('period', isLessThanOrEqualTo: period)
          .get(),
    ]);
    final employeeSnapshot =
        values[0] as DocumentSnapshot<Map<String, dynamic>>;
    final settingsSnapshot =
        values[1] as DocumentSnapshot<Map<String, dynamic>>;
    final employee = employeeSnapshot.data();
    if (employee == null) return null;
    final profile = employee;
    final settings = settingsSnapshot.data() ?? const <String, dynamic>{};
    final joined = employeeJoiningDate(profile);
    if (joined == null) return null;
    final accrualData = settings['monthlyLeaveAccrual'] is Map
        ? Map<String, dynamic>.from(settings['monthlyLeaveAccrual'] as Map)
        : const <String, dynamic>{};
    final annualData = settings['annualLeaveEntitlements'] is Map
        ? Map<String, dynamic>.from(settings['annualLeaveEntitlements'] as Map)
        : const <String, dynamic>{};
    final capsData = settings['leaveCarryForwardCaps'] is Map
        ? Map<String, dynamic>.from(settings['leaveCarryForwardCaps'] as Map)
        : const <String, dynamic>{};
    final penalties = (values[4] as QuerySnapshot<Map<String, dynamic>>).docs
        .map((doc) => Map<String, Object?>.from(doc.data()))
        .toList();
    final snapshot = buildLeaveBalanceSnapshot(
      joiningDate: joined,
      periodStart: DateTime(through.year, through.month),
      periodEnd: through,
      exitDate: employeeExitDate(profile),
      monthlyAccrual: {
        'Casual Leave': 13 / 12,
        'Sick Leave': 7 / 12,
        for (final entry in accrualData.entries)
          entry.key: (entry.value as num?)?.toDouble() ?? 0,
      },
      annualEntitlements: {
        for (final entry in annualData.entries)
          entry.key: (entry.value as num?)?.toDouble() ?? 0,
      },
      approvedLeaves: (values[3] as QuerySnapshot<Map<String, dynamic>>).docs
          .map((doc) => Map<String, Object?>.from(doc.data()))
          .toList(),
      holidays: (values[2] as QuerySnapshot<Map<String, dynamic>>).docs
          .map((doc) => doc.data()['date'])
          .whereType<String>()
          .toSet(),
      carryForwardCaps: {
        for (final entry in capsData.entries)
          if (entry.value is num) entry.key: (entry.value as num).toDouble(),
      },
      approvedLatePenalties: penalties,
    );
    return snapshot.firstWhere((line) => line.name == 'Casual Leave').closing;
  }

  Future<void> _decide(
    BuildContext context,
    QueryDocumentSnapshot<Map<String, dynamic>> request,
    String decision,
  ) async {
    final data = request.data();
    final attendanceIds = (data['lateAttendanceIds'] as List? ?? const [])
        .whereType<String>()
        .toList();
    List<DocumentSnapshot<Map<String, dynamic>>> punchSnapshots = [];
    if (attendanceIds.length == 3) {
      try {
        punchSnapshots = await Future.wait(
          attendanceIds.map(
            (id) => FirebaseFirestore.instance
                .collection('attendance')
                .doc(id)
                .get(),
          ),
        );
      } on FirebaseException catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                firestoreActionError(error, 'Loading linked attendance'),
              ),
            ),
          );
        }
        return;
      }
    }
    if (!context.mounted) return;
    final remarkController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          decision == 'approved'
              ? 'Approve leave deduction?'
              : 'Reject late-arrival request?',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${data['employeeName'] ?? 'Employee'} · 1 Casual Leave day'),
            const SizedBox(height: 6),
            Text(
              'Grace period: ${data['graceMinutes'] ?? 0} minutes · scheduled start 9:30 AM IST',
            ),
            const SizedBox(height: 6),
            if (punchSnapshots.isEmpty)
              const Text(
                'The linked attendance records are unavailable. Refresh and verify before approval.',
              )
            else
              ...punchSnapshots.map((punch) {
                final row = punch.data() ?? const <String, dynamic>{};
                final time = row['eventAt'];
                final date = row['workDate']?.toString() ?? 'Unknown date';
                final lateMinutes = time is Timestamp
                    ? (indiaBusinessTime(time.toDate()).hour * 60 +
                              indiaBusinessTime(time.toDate()).minute -
                              standardWorkStartMinute -
                              ((data['graceMinutes'] as num?)?.toInt() ?? 0))
                          .clamp(0, 1440)
                    : 0;
                return Text(
                  '$date · actual ${_time(time)} · $lateMinutes min late',
                );
              }),
            const SizedBox(height: 10),
            FutureBuilder<double?>(
              future: _loadCurrentCasualBalance(
                data['userId'] as String? ?? '',
                ((data['createdAt'] as Timestamp?)?.toDate() ?? DateTime.now())
                    .toUtc()
                    .add(const Duration(hours: 5, minutes: 30)),
              ),
              builder: (context, snapshot) {
                final balance = snapshot.data;
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Text('Checking current Casual Leave balance…');
                }
                if (balance == null)
                  return const Text(
                    'Current leave balance is unavailable until a valid joining date is present.',
                  );
                final after = balance - 1;
                final unpaid = (1 - balance.clamp(0, double.infinity)).clamp(
                  0,
                  1,
                );
                return Text(
                  'Casual Leave balance: ${balance.toStringAsFixed(2)} → ${after.toStringAsFixed(2)} after approval · potential payroll LOP: ${unpaid.toStringAsFixed(2)} day(s)',
                  style: TextStyle(
                    color: balance < 1
                        ? Theme.of(context).colorScheme.error
                        : null,
                    fontWeight: FontWeight.w700,
                  ),
                );
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: remarkController,
              maxLength: 500,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Admin note (optional)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(decision == 'approved' ? 'Approve' : 'Reject'),
          ),
        ],
      ),
    );
    final remarks = remarkController.text.trim();
    remarkController.dispose();
    if (confirmed != true || !context.mounted) return;

    try {
      await callFsmBackend('reviewLateDeduction', {
        'id': request.id,
        'decision': decision,
        'reason': remarks.isEmpty
            ? 'Administrator reviewed late-arrival proposal'
            : remarks,
      });
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              decision == 'approved'
                  ? 'Approved leave deduction recorded. Salary impact requires payroll approval.'
                  : 'Proposal rejected.',
            ),
          ),
        );
    } on StateError catch (error) {
      if (context.mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message.toString())));
    } on FirebaseException catch (error) {
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              firestoreActionError(error, 'Reviewing the late-arrival request'),
            ),
          ),
        );
    }
  }

  Future<List<Map<String, dynamic>?>> _loadRequestPunchDetails(
    Map<String, dynamic> data,
  ) async {
    final ids = (data['lateAttendanceIds'] as List? ?? const [])
        .whereType<String>()
        .take(30)
        .toList();
    if (ids.isEmpty) return const [];
    final docs = await Future.wait(
      ids.map(
        (id) =>
            FirebaseFirestore.instance.collection('attendance').doc(id).get(),
      ),
    );
    return docs.map((doc) => doc.data()).toList();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Late arrival reviews')),
    body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('lateArrivalPenaltyRequests')
          .where('status', isEqualTo: 'pending')
          .orderBy('createdAt', descending: true)
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return const Center(
            child: Text('Late-arrival requests could not be loaded.'),
          );
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        if (snapshot.data!.docs.isEmpty)
          return const _AdminNotice(
            text: 'No late-arrival deductions are awaiting approval.',
          );
        return ListView(
          padding: const EdgeInsets.all(14),
          children: snapshot.data!.docs.map((doc) {
            final data = doc.data();
            final dates = (data['lateDates'] as List? ?? const []).join(' · ');
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      data['employeeName']?.toString() ?? 'Employee',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 17,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text('Employee ID ${data['employeeId'] ?? '—'}'),
                    Text(
                      'Period ${data['period']} · ${data['penaltyDays']} Casual Leave day pending',
                    ),
                    Text(
                      'Request generated: ${_historyDateTime(data['createdAt'])}',
                    ),
                    const SizedBox(height: 6),
                    Text('Linked eligible late dates: $dates'),
                    Text(
                      'Grace configured: ${data['graceMinutes'] ?? 0} minutes',
                    ),
                    FutureBuilder<List<Map<String, dynamic>?>>(
                      future: _loadRequestPunchDetails(data),
                      builder: (context, punchDetails) {
                        if (punchDetails.connectionState !=
                            ConnectionState.done) {
                          return const Padding(
                            padding: EdgeInsets.symmetric(vertical: 6),
                            child: LinearProgressIndicator(),
                          );
                        }
                        final details = punchDetails.data ?? const [];
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var index = 0; index < details.length; index++)
                              Builder(
                                builder: (context) {
                                  final row = details[index];
                                  final stamp = row?['eventAt'];
                                  final late = stamp is Timestamp
                                      ? (indiaBusinessTime(stamp.toDate())
                                                        .hour *
                                                    60 +
                                                indiaBusinessTime(
                                                  stamp.toDate(),
                                                ).minute -
                                                standardWorkStartMinute -
                                                ((data['graceMinutes'] as num?)
                                                        ?.toInt() ??
                                                    0))
                                            .clamp(0, 1440)
                                      : null;
                                  return Text(
                                    'Scheduled 9:30 AM · ${row?['workDate'] ?? (index < (data['lateDates'] as List? ?? const []).length ? (data['lateDates'] as List)[index] : 'Date unavailable')} · actual ${_time(stamp)} · ${late == null ? 'time unavailable' : '$late minutes late'}',
                                  );
                                },
                              ),
                          ],
                        );
                      },
                    ),
                    FutureBuilder<double?>(
                      future: _loadCurrentCasualBalance(
                        data['userId'] as String? ?? '',
                        ((data['createdAt'] as Timestamp?)?.toDate() ??
                                DateTime.now())
                            .toUtc()
                            .add(const Duration(hours: 5, minutes: 30)),
                      ),
                      builder: (context, balance) {
                        final value = balance.data;
                        if (balance.connectionState != ConnectionState.done) {
                          return const Padding(
                            padding: EdgeInsets.symmetric(vertical: 8),
                            child: LinearProgressIndicator(),
                          );
                        }
                        if (value == null)
                          return const Text(
                            'Leave balance unavailable: check the employee joining date.',
                          );
                        final after = value - 1;
                        final unpaid = (1 - value.clamp(0, double.infinity))
                            .clamp(0, 1);
                        return Text(
                          'Casual Leave ${value.toStringAsFixed(2)} → ${after.toStringAsFixed(2)} · potential payroll LOP ${unpaid.toStringAsFixed(2)} day(s)',
                          style: TextStyle(
                            color: value < 1
                                ? Theme.of(context).colorScheme.error
                                : null,
                            fontWeight: FontWeight.w700,
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        OutlinedButton(
                          onPressed: () => _decide(context, doc, 'rejected'),
                          child: const Text('Reject'),
                        ),
                        FilledButton.icon(
                          onPressed: () => _decide(context, doc, 'approved'),
                          icon: const Icon(Icons.check),
                          label: const Text('Approve deduction'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        );
      },
    ),
  );
}

class _AdminEmployeeSessionCard extends StatelessWidget {
  const _AdminEmployeeSessionCard({
    required this.employeeUid,
    required this.administratorUid,
  });

  final String employeeUid;
  final String administratorUid;

  Future<void> _endSession(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Log this employee out everywhere?'),
        content: const Text(
          'This revokes the registered app session. The employee will be signed out as soon as the app reconnects and checks the session. Their employee, attendance, leave, and payroll records remain intact.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Logout everywhere'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    try {
      await callFsmBackend('endEmployeeDevices', {'uid': employeeUid});
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('All employee sessions have ended.')),
      );
    } on FirebaseException catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(firestoreActionError(error, 'Ending the session')),
        ),
      );
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection('activeEmployeeSessions')
        .doc(employeeUid)
        .snapshots(),
    builder: (context, snapshot) {
      final data = snapshot.data?.data();
      final active = data?['status'] == 'active';
      return Card(
        child: ListTile(
          leading: Icon(active ? Icons.phonelink_lock : Icons.phonelink_off),
          title: const Text('Account & security'),
          subtitle: Text(
            active
                ? '${data?['deviceLabel'] ?? data?['platform'] ?? 'Registered device'} · Active\nLast login ${_historyDateTime(data?['lastLoginAt'])} · Last activity ${_historyDateTime(data?['lastActivityAt'] ?? data?['updatedAt'])}'
                : 'No active app session',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: OutlinedButton.icon(
            onPressed: () => _endSession(context),
            icon: const Icon(Icons.devices_outlined),
            label: const Text('Sign out from all devices'),
          ),
        ),
      );
    },
  );
}

DateTime _historyTimestamp(dynamic value) => value is Timestamp
    ? value.toDate()
    : DateTime.fromMillisecondsSinceEpoch(0);

String _historyTime(dynamic value) {
  if (value is! Timestamp) return '—';
  final local = value.toDate().toUtc().add(
    const Duration(hours: 5, minutes: 30),
  );
  return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

String _historyDateTime(dynamic value) {
  if (value is! Timestamp) return '—';
  final date = value.toDate().toUtc().add(
    const Duration(hours: 5, minutes: 30),
  );
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
  return '${date.day.toString().padLeft(2, '0')} ${months[date.month - 1]} '
      '${date.year}, ${hour.toString().padLeft(2, '0')}:'
      '${date.minute.toString().padLeft(2, '0')}:'
      '${date.second.toString().padLeft(2, '0')} '
      '${date.hour >= 12 ? 'PM' : 'AM'} IST';
}

String _locationAge(dynamic value) {
  if (value is! Timestamp) return 'age unavailable';
  final elapsed = DateTime.now().toUtc().difference(value.toDate().toUtc());
  if (elapsed.isNegative) return 'device time is ahead';
  if (elapsed.inMinutes < 1) return 'just now';
  if (elapsed.inHours < 1) return '${elapsed.inMinutes} min ago';
  if (elapsed.inDays < 1) return '${elapsed.inHours} hr ago';
  return '${elapsed.inDays} day(s) ago';
}

String _locationSourceLabel(dynamic value) => switch (value) {
  'admin_fetch' => 'Admin requested fetch',
  'attendance_check_in' => 'Punch-in location',
  'attendance_check_out' => 'Punch-out location',
  _ => 'Automatic update',
};

String _locationMovement(
  Map<String, dynamic> latest,
  Map<String, dynamic> previous,
) {
  final lat1 = latest['latitude'];
  final lon1 = latest['longitude'];
  final lat2 = previous['latitude'];
  final lon2 = previous['longitude'];
  if (lat1 is! num || lon1 is! num || lat2 is! num || lon2 is! num) {
    return 'Previous location is unavailable for comparison.';
  }
  const earthRadius = 6371000.0;
  final dLat = (lat2 - lat1) * math.pi / 180;
  final dLon = (lon2 - lon1) * math.pi / 180;
  final a =
      math.pow(math.sin(dLat / 2), 2) +
      math.cos(lat1 * math.pi / 180) *
          math.cos(lat2 * math.pi / 180) *
          math.pow(math.sin(dLon / 2), 2);
  final distance = earthRadius * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return distance < 25
      ? 'Same area as previous fix (within 25 m).'
      : 'Moved about ${distance.round()} m since previous fix.';
}

class _HistoryCoordinates extends StatelessWidget {
  const _HistoryCoordinates({required this.data, required this.prefix});
  final Map<String, dynamic> data;
  final String prefix;

  @override
  Widget build(BuildContext context) {
    final latitude = data['latitude'];
    final longitude = data['longitude'];
    if (latitude is! num || longitude is! num) {
      return Text('$prefix location · Not captured');
    }
    return AdminLocationCoordinate(
      latitude: latitude.toDouble(),
      longitude: longitude.toDouble(),
    );
  }
}

class AdminLocationTrackingPage extends StatelessWidget {
  const AdminLocationTrackingPage({super.key, required this.administratorUid});

  final String administratorUid;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 5,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Location Tracking'),
        actions: [
          IconButton(
            tooltip: 'Location inactivity alerts',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const LocationInactivityPage(),
              ),
            ),
            icon: const Icon(Icons.notifications_active_outlined),
          ),
        ],
        bottom: const TabBar(
          isScrollable: true,
          tabs: [
            Tab(icon: Icon(Icons.my_location_outlined), text: 'Live'),
            Tab(icon: Icon(Icons.route_outlined), text: 'Route map'),
            Tab(icon: Icon(Icons.history_outlined), text: 'History'),
            Tab(
              icon: Icon(Icons.notifications_active_outlined),
              text: 'Location Inactivity',
            ),
            Tab(icon: Icon(Icons.tune_outlined), text: 'Settings'),
          ],
        ),
      ),
      body: TabBarView(
        children: [
          AdminLocationPage(administratorUid: administratorUid, embedded: true),
          const _EmployeeRouteMapTab(),
          _LocationHistoryDirectory(administratorUid: administratorUid),
          const LocationInactivityPage(embedded: true),
          const _LocationTrackingSettingsTab(),
        ],
      ),
    ),
  );
}

class _EmployeeRouteMapTab extends StatefulWidget {
  const _EmployeeRouteMapTab();

  @override
  State<_EmployeeRouteMapTab> createState() => _EmployeeRouteMapTabState();
}

class _EmployeeRouteMapTabState extends State<_EmployeeRouteMapTab> {
  DateTime _day = indiaBusinessTime(DateTime.now());

  String get _workDate =>
      '${_day.year.toString().padLeft(4, '0')}-'
      '${_day.month.toString().padLeft(2, '0')}-'
      '${_day.day.toString().padLeft(2, '0')}';

  Future<void> _chooseDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (picked != null && mounted) setState(() => _day = picked);
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
        child: Row(
          children: [
            const Expanded(
              child: Text(
                'Employee routes',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
              ),
            ),
            TextButton.icon(
              onPressed: _chooseDate,
              icon: const Icon(Icons.calendar_month_outlined),
              label: Text(_workDate),
            ),
          ],
        ),
      ),
      Expanded(
        child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance.collection('users').snapshots(),
          builder: (context, usersSnapshot) {
            if (usersSnapshot.hasError) {
              return const Center(
                child: Text('Employee routes are unavailable.'),
              );
            }
            if (!usersSnapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final names = <String, String>{
              for (final user in usersSnapshot.data!.docs)
                if (['employee', 'admin'].contains(user.data()['role']) &&
                    '${user.data()['username'] ?? ''}'.trim().toLowerCase() !=
                        'echelbee' &&
                    user.data()['isDeleted'] != true)
                  user.id:
                      '${user.data()['fullName'] ?? user.data()['username'] ?? 'Employee'}',
            };
            return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('locations')
                  .where('workDate', isEqualTo: _workDate)
                  .snapshots(),
              builder: (context, locationSnapshot) {
                if (locationSnapshot.hasError) {
                  return const Center(
                    child: Text('Location route records are unavailable.'),
                  );
                }
                if (!locationSnapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final grouped = <String, List<_EmployeeRoutePoint>>{};
                for (final doc in locationSnapshot.data!.docs) {
                  final row = doc.data();
                  final uid = row['userId'] as String?;
                  final latitude = row['latitude'];
                  final longitude = row['longitude'];
                  if (uid == null ||
                      !names.containsKey(uid) ||
                      latitude is! num ||
                      longitude is! num ||
                      !latitude.isFinite ||
                      !longitude.isFinite ||
                      latitude < -90 ||
                      latitude > 90 ||
                      longitude < -180 ||
                      longitude > 180) {
                    continue;
                  }
                  grouped
                      .putIfAbsent(uid, () => [])
                      .add(
                        _EmployeeRoutePoint(
                          position: LatLng(
                            latitude.toDouble(),
                            longitude.toDouble(),
                          ),
                          capturedAt: _historyTimestamp(row['capturedAt']),
                        ),
                      );
                }
                for (final points in grouped.values) {
                  points.sort((a, b) => a.capturedAt.compareTo(b.capturedAt));
                }
                final employeeIds = grouped.keys.toList()
                  ..sort(
                    (a, b) => (names[a] ?? '').toLowerCase().compareTo(
                      (names[b] ?? '').toLowerCase(),
                    ),
                  );
                final palette = <Color>[
                  const Color(0xFFB95D32),
                  const Color(0xFF187C78),
                  const Color(0xFF4968B0),
                  const Color(0xFF9166A8),
                  const Color(0xFFAF7A18),
                  const Color(0xFF347C4B),
                  const Color(0xFFB04A68),
                  const Color(0xFF596A7A),
                ];
                final lines = <Polyline>[];
                final markers = <Marker>[];
                final allPoints = <LatLng>[];
                for (var index = 0; index < employeeIds.length; index++) {
                  final uid = employeeIds[index];
                  final points = grouped[uid]!;
                  final color = palette[index % palette.length];
                  allPoints.addAll(points.map((point) => point.position));
                  if (points.length > 1) {
                    lines.add(
                      Polyline(
                        points: points.map((point) => point.position).toList(),
                        color: color,
                        strokeWidth: 4,
                      ),
                    );
                  }
                  for (final endpoint in <(_EmployeeRoutePoint, String)>[
                    (points.first, 'S'),
                    if (points.length > 1) (points.last, 'E'),
                  ]) {
                    markers.add(
                      Marker(
                        point: endpoint.$1.position,
                        width: 34,
                        height: 34,
                        child: Tooltip(
                          message:
                              '${names[uid]} · ${endpoint.$2 == 'S' ? 'First' : 'Last'} point · ${indiaBusinessTime(endpoint.$1.capturedAt)}',
                          child: CircleAvatar(
                            backgroundColor: color,
                            child: Text(
                              endpoint.$2,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }
                }
                final bounds = allPoints.isEmpty
                    ? null
                    : _routeBounds(allPoints);
                final center = bounds == null
                    ? const LatLng(26.9124, 75.7873)
                    : LatLng(
                        (bounds.south + bounds.north) / 2,
                        (bounds.west + bounds.east) / 2,
                      );
                final span = bounds == null
                    ? 0.0
                    : math.max(
                        bounds.north - bounds.south,
                        bounds.east - bounds.west,
                      );
                final zoom = span < 0.04
                    ? 14.0
                    : span < 0.4
                    ? 11.0
                    : span < 4
                    ? 8.0
                    : 5.0;
                final mapOptions =
                    bounds != null && allPoints.length > 1 && span > 0.001
                    ? MapOptions(
                        initialCameraFit: CameraFit.bounds(
                          bounds: bounds,
                          padding: const EdgeInsets.all(36),
                          maxZoom: 16,
                        ),
                      )
                    : MapOptions(initialCenter: center, initialZoom: zoom);
                return ListView(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
                  children: [
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: SizedBox(
                        height: 390,
                        child: FlutterMap(
                          key: ValueKey(_workDate),
                          options: mapOptions,
                          children: [
                            TileLayer(
                              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                              userAgentPackageName: 'in.echelbee.fsm',
                              maxNativeZoom: 19,
                            ),
                            if (lines.isNotEmpty)
                              PolylineLayer(polylines: lines),
                            if (markers.isNotEmpty)
                              MarkerLayer(markers: markers),
                            RichAttributionWidget(
                              attributions: [
                                TextSourceAttribution(
                                  '© OpenStreetMap contributors',
                                  onTap: () => launchUrl(
                                    Uri.parse(
                                      'https://www.openstreetmap.org/copyright',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 6,
                      ),
                      child: Text(
                        '${allPoints.length} saved location points · ${employeeIds.length} employees · ${_workDate}',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    if (employeeIds.isEmpty)
                      const _AdminNotice(
                        text:
                            'No saved employee location points for this date.',
                      ),
                    for (var index = 0; index < employeeIds.length; index++)
                      _EmployeeRouteLegend(
                        name: names[employeeIds[index]] ?? 'Employee',
                        color: palette[index % palette.length],
                        points: grouped[employeeIds[index]]!,
                      ),
                  ],
                );
              },
            );
          },
        ),
      ),
    ],
  );
}

LatLngBounds _routeBounds(List<LatLng> points) {
  var south = points.first.latitude;
  var north = south;
  var west = points.first.longitude;
  var east = west;
  for (final point in points.skip(1)) {
    south = math.min(south, point.latitude);
    north = math.max(north, point.latitude);
    west = math.min(west, point.longitude);
    east = math.max(east, point.longitude);
  }
  return LatLngBounds(LatLng(south, west), LatLng(north, east));
}

class _EmployeeRoutePoint {
  const _EmployeeRoutePoint({required this.position, required this.capturedAt});
  final LatLng position;
  final DateTime capturedAt;
}

class _EmployeeRouteLegend extends StatelessWidget {
  const _EmployeeRouteLegend({
    required this.name,
    required this.color,
    required this.points,
  });
  final String name;
  final Color color;
  final List<_EmployeeRoutePoint> points;

  @override
  Widget build(BuildContext context) {
    final first = indiaBusinessTime(points.first.capturedAt)
        .toString()
        .substring(11, 16);
    final last = indiaBusinessTime(points.last.capturedAt)
        .toString()
        .substring(11, 16);
    return Card(
      child: ListTile(
        leading: Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        title: Text(name),
        subtitle: Text('${points.length} points · $first to $last'),
        trailing: const Icon(Icons.route_outlined),
      ),
    );
  }
}

class _LocationHistoryDirectory extends StatefulWidget {
  const _LocationHistoryDirectory({required this.administratorUid});
  final String administratorUid;

  @override
  State<_LocationHistoryDirectory> createState() =>
      _LocationHistoryDirectoryState();
}

class _LocationHistoryDirectoryState extends State<_LocationHistoryDirectory> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance.collection('users').snapshots(),
    builder: (context, snapshot) {
      if (snapshot.hasError)
        return const Center(child: Text('Employee history is unavailable.'));
      if (!snapshot.hasData)
        return const Center(child: CircularProgressIndicator());
      final query = _search.text.trim().toLowerCase();
      final employees =
          snapshot.data!.docs.where((doc) {
            final row = doc.data();
            if (!['employee', 'admin'].contains(row['role']) ||
                row['isDeleted'] == true ||
                '${row['username'] ?? ''}'.trim().toLowerCase() == 'echelbee')
              return false;
            final name = (row['fullName'] ?? '').toString().toLowerCase();
            final code = (row['employeeId'] ?? '').toString().toLowerCase();
            return query.isEmpty ||
                name.contains(query) ||
                code.contains(query);
          }).toList()..sort(
            (a, b) =>
                (a.data()['fullName'] ?? '').toString().toLowerCase().compareTo(
                  (b.data()['fullName'] ?? '').toString().toLowerCase(),
                ),
          );
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
            child: TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                labelText: 'Find employee by name or ID',
              ),
            ),
          ),
          Expanded(
            child: employees.isEmpty
                ? const _AdminNotice(text: 'No employees match this search.')
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
                    itemCount: employees.length,
                    itemBuilder: (context, index) {
                      final employee = employees[index];
                      final row = employee.data();
                      final name = row['fullName']?.toString() ?? 'Employee';
                      return Card(
                        child: ListTile(
                          leading: const Icon(Icons.location_history_outlined),
                          title: Text(name),
                          subtitle: Text(
                            'ID ${row['employeeId'] ?? '—'} · ${row['accountStatus'] ?? 'unknown'} · Historical location and attendance',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => EmployeeAttendanceHistoryPage(
                                employeeUid: employee.id,
                                employeeName: name,
                                employeeId: row['employeeId']?.toString() ?? '',
                                administratorUid: widget.administratorUid,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      );
    },
  );
}

class _LocationTrackingSettingsTab extends StatefulWidget {
  const _LocationTrackingSettingsTab();

  @override
  State<_LocationTrackingSettingsTab> createState() =>
      _LocationTrackingSettingsTabState();
}

class _LocationTrackingSettingsTabState
    extends State<_LocationTrackingSettingsTab> {
  final _interval = TextEditingController(text: '7');
  final _timeoutSeconds = TextEditingController(text: '45');
  final _maximumFixAgeSeconds = TextEditingController(text: '120');
  final _accuracyMeters = TextEditingController(text: '1000');
  final _movementThresholdMeters = TextEditingController(text: '25');
  final _failureThreshold = TextEditingController(text: '3');
  int _reviewDays = 0;
  String? _administratorUid;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _interval.dispose();
    _timeoutSeconds.dispose();
    _maximumFixAgeSeconds.dispose();
    _accuracyMeters.dispose();
    _movementThresholdMeters.dispose();
    _failureThreshold.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final db = FirebaseFirestore.instance;
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      final settingsSnapshot = await db
          .collection('appSettings')
          .doc('organization')
          .get();
      final profileSnapshot = await db.collection('users').doc(uid).get();
      final settings = settingsSnapshot.data() ?? <String, dynamic>{};
      final locationPolicy = LocationPolicySettings.fromMap(settings);
      final profile = profileSnapshot.data() ?? <String, dynamic>{};
      if (!mounted) return;
      setState(() {
        _interval.text = '${locationPolicy.intervalMinutes}';
        _failureThreshold.text = '${locationPolicy.failureThreshold}';
        _timeoutSeconds.text = '${locationPolicy.requestTimeoutSeconds}';
        _maximumFixAgeSeconds.text = '${locationPolicy.maximumFixAgeSeconds}';
        _accuracyMeters.text = '${locationPolicy.maximumAccuracyMeters}';
        _movementThresholdMeters.text =
            '${locationPolicy.minimumMovementMeters}';
        _reviewDays =
            (settings['locationHistoryReviewDays'] as num?)?.toInt() ?? 0;
        _administratorUid = uid;
        if (profile['role'] != 'admin') _administratorUid = null;
      });
    } on FirebaseException {
      // Defaults stay visible with an explicit save error path.
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    final minutes = int.tryParse(_interval.text.trim());
    final failureThreshold = int.tryParse(_failureThreshold.text.trim());
    final timeoutSeconds = int.tryParse(_timeoutSeconds.text.trim());
    final maximumFixAgeSeconds = int.tryParse(
      _maximumFixAgeSeconds.text.trim(),
    );
    final accuracyMeters = int.tryParse(_accuracyMeters.text.trim());
    final movementThresholdMeters = int.tryParse(
      _movementThresholdMeters.text.trim(),
    );
    if (minutes == null ||
        minutes < 1 ||
        minutes > 1440 ||
        failureThreshold == null ||
        failureThreshold < 1 ||
        failureThreshold > 10 ||
        timeoutSeconds == null ||
        timeoutSeconds < 5 ||
        timeoutSeconds > 300 ||
        maximumFixAgeSeconds == null ||
        maximumFixAgeSeconds < 15 ||
        maximumFixAgeSeconds > 1800 ||
        accuracyMeters == null ||
        accuracyMeters < 0 ||
        accuracyMeters > 5000 ||
        movementThresholdMeters == null ||
        movementThresholdMeters < 1 ||
        movementThresholdMeters > 1000) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Check the interval, failure threshold, timeout, fix age, accuracy, and movement values.',
          ),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    final db = FirebaseFirestore.instance;
    final audit = db.collection('auditLogs').doc();
    try {
      final batch = db.batch();
      batch.set(db.collection('appSettings').doc('organization'), {
        'locationFetchIntervalMinutes': minutes,
        'locationFailureThreshold': failureThreshold,
        'locationRequestTimeoutSeconds': timeoutSeconds,
        'maximumLocationFixAgeSeconds': maximumFixAgeSeconds,
        'minimumLocationAccuracyMeters': accuracyMeters,
        'locationMovementThresholdMeters': movementThresholdMeters,
        'locationHistoryReviewDays': _reviewDays,
        'locationHistoryAutoDelete': false,
        'locationHistoryRetentionMode': 'manual_review_only',
        'updatedByUid': _administratorUid,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      batch.set(audit, {
        'action': 'location_tracking_settings_updated',
        'performedByUid': _administratorUid,
        'targetRecord': 'appSettings/organization',
        'locationFetchIntervalMinutes': minutes,
        'locationFailureThreshold': failureThreshold,
        'locationRequestTimeoutSeconds': timeoutSeconds,
        'maximumLocationFixAgeSeconds': maximumFixAgeSeconds,
        'minimumLocationAccuracyMeters': accuracyMeters,
        'locationMovementThresholdMeters': movementThresholdMeters,
        'locationHistoryReviewDays': _reviewDays,
        'createdAt': FieldValue.serverTimestamp(),
        'outcome': 'success',
      });
      await batch.commit();
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Location settings saved.')),
        );
    } on FirebaseException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              firestoreActionError(error, 'Saving location settings'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_administratorUid == null)
      return const _AdminNotice(text: 'Administrator access is required.');
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Automatic location schedule',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 5),
                const Text(
                  'The Android app reads this setting while the employee is checked in and authorized for location tracking.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _interval,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Location interval (minutes)',
                    helperText: 'Default is 7 minutes · supported range 1–1440',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _timeoutSeconds,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Manual response timeout (seconds)',
                    helperText: '5–300 seconds · default 45',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _maximumFixAgeSeconds,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Maximum accepted fix age (seconds)',
                    helperText: '15–1800 seconds · default 120',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _accuracyMeters,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Maximum accepted GPS accuracy (metres)',
                    helperText: '0 disables the accuracy filter · default 1,000 m; measured accuracy remains visible',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _movementThresholdMeters,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Minimum movement threshold (metres)',
                    helperText: '1–1000 metres · default 25 m',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _failureThreshold,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Consecutive failed attempts before alert',
                    helperText: '1–10 attempts · default 3',
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Android may defer background work under battery or operating-system restrictions. Each successful fix is saved as a separate timestamped record.',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Location history retention',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 5),
                const Text(
                  'Review reminders never delete location history. Historical records remain in Firebase until an administrator-authorized retention process is implemented.',
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  value: _reviewDays,
                  decoration: const InputDecoration(
                    labelText: 'Manual review reminder',
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 0,
                      child: Text('No scheduled review'),
                    ),
                    DropdownMenuItem(
                      value: 365,
                      child: Text('Review annually'),
                    ),
                    DropdownMenuItem(
                      value: 1095,
                      child: Text('Review every 3 years'),
                    ),
                    DropdownMenuItem(
                      value: 2555,
                      child: Text('Review every 7 years'),
                    ),
                  ],
                  onChanged: (value) =>
                      setState(() => _reviewDays = value ?? 0),
                ),
                const SizedBox(height: 8),
                const Text('Automatic deletion is off.'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.save_outlined),
          label: Text(_saving ? 'Saving…' : 'Save location settings'),
        ),
      ],
    );
  }
}

String _indiaLocationDateKey() {
  final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
  return '${now.year.toString().padLeft(4, '0')}-'
      '${now.month.toString().padLeft(2, '0')}-'
      '${now.day.toString().padLeft(2, '0')}';
}

class AdminLocationPage extends StatelessWidget {
  const AdminLocationPage({
    super.key,
    required this.administratorUid,
    this.embedded = false,
  });
  final String administratorUid;
  final bool embedded;

  Future<void> _requestLocation(BuildContext context, String uid) async {
    try {
      await requestEmployeeLocationFix(
        firestore: FirebaseFirestore.instance,
        employeeUid: uid,
        administratorUid: administratorUid,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Location request sent. Waiting for the employee device to respond.',
            ),
          ),
        );
      }
    } on StateError catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message.toString())));
      }
    } on FirebaseException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              firestoreActionError(error, 'Requesting the employee location'),
            ),
          ),
        );
      }
    }
  }

  Future<void> _toggleLocationOverride(
    BuildContext context,
    QueryDocumentSnapshot<Map<String, dynamic>> employee,
    bool enable,
  ) async {
    final db = FirebaseFirestore.instance;
    final uid = employee.id;
    final adminUid = FirebaseAuth.instance.currentUser?.uid;
    if (adminUid == null) return;
    String reason = 'Admin-approved temporary work coverage';
    if (enable) {
      final controller = TextEditingController();
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Enable up to 24-hour location exception?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'For ${employee.data()['fullName'] ?? 'this employee'}. It must be enabled before checkout. If they check out while it is active, tracking can continue only until its fixed expiry. Android will keep its location notice visible.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                maxLength: 250,
                decoration: const InputDecoration(
                  labelText: 'Reason for temporary exception',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Enable'),
            ),
          ],
        ),
      );
      if (confirmed != true) {
        controller.dispose();
        return;
      }
      reason = controller.text.trim();
      controller.dispose();
      if (reason.length < 3) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Enter a reason of at least 3 characters.'),
            ),
          );
        }
        return;
      }
    }
    final workDate = _indiaLocationDateKey();
    final checkInRef = db.collection('attendance').doc('${uid}_${workDate}_in');
    final checkOutRef = db
        .collection('attendance')
        .doc('${uid}_${workDate}_out');
    final overrideRef = db.collection('locationOverrides').doc(uid);
    final auditRef = db.collection('auditLogs').doc();
    try {
      await db.runTransaction<void>((transaction) async {
        final checkIn = await transaction.get(checkInRef);
        final checkOut = await transaction.get(checkOutRef);
        final oldOverride = await transaction.get(overrideRef);
        final current = oldOverride.data() ?? const <String, dynamic>{};
        if (enable) {
          if (!checkIn.exists ||
              checkIn.data()?['eventType'] != 'checkIn' ||
              checkIn.data()?['voided'] == true ||
              (checkOut.exists && checkOut.data()?['voided'] != true)) {
            throw StateError(
              'The exception can only be enabled after check-in and before checkout.',
            );
          }
          final expiresAt = DateTime.now()
              .toUtc()
              .add(const Duration(hours: 24))
              .subtract(const Duration(seconds: 20));
          transaction.set(overrideRef, {
            'employeeUid': uid,
            'status': 'active',
            'enabledByUid': adminUid,
            'enabledAt': FieldValue.serverTimestamp(),
            'expiresAt': Timestamp.fromDate(expiresAt),
            'workDate': workDate,
            'attendanceSessionId': '${uid}_$workDate',
            'reason': reason,
            'updatedAt': FieldValue.serverTimestamp(),
          });
          transaction.set(auditRef, {
            'action': 'location_24h_exception_enabled',
            'performedByUid': adminUid,
            'targetUid': uid,
            'targetRecord': 'locationOverrides/$uid',
            'workDate': workDate,
            'reason': reason,
            'createdAt': FieldValue.serverTimestamp(),
            'outcome': 'success',
          });
        } else {
          if (current['status'] != 'active') return;
          transaction.update(overrideRef, {
            'status': 'revoked',
            'revokedByUid': adminUid,
            'revokedAt': FieldValue.serverTimestamp(),
            'updatedAt': FieldValue.serverTimestamp(),
          });
          transaction.set(auditRef, {
            'action': 'location_24h_exception_revoked',
            'performedByUid': adminUid,
            'targetUid': uid,
            'targetRecord': 'locationOverrides/$uid',
            'workDate': current['workDate'],
            'createdAt': FieldValue.serverTimestamp(),
            'outcome': 'success',
          });
        }
      });
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              enable
                  ? 'Temporary exception armed. It can never extend beyond its fixed 24-hour expiry.'
                  : 'Temporary location exception ended.',
            ),
          ),
        );
      }
    } on StateError catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message.toString())));
      }
    } on FirebaseException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              firestoreActionError(
                error,
                'Updating the temporary location exception',
              ),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final content = StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('users').snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Employees could not be loaded.'));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final employees = snapshot.data!.docs
            .where((doc) => currentEmployee(doc.data()))
            .toList();
        if (employees.isEmpty) {
          return const _AdminNotice(text: 'No employee accounts found.');
        }
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            const _LocationIntervalNotice(),
            const SizedBox(height: 8),
            ...employees.map(
              (employee) => _EmployeeLocationCard(
                employee: employee,
                onFetch: () => _requestLocation(context, employee.id),
                onToggleException: (enable) =>
                    _toggleLocationOverride(context, employee, enable),
              ),
            ),
          ],
        );
      },
    );
    if (embedded) return content;
    return Scaffold(
      appBar: AppBar(title: const Text('Employee locations')),
      body: content,
    );
  }
}

class _EmployeeLocationCard extends StatelessWidget {
  const _EmployeeLocationCard({
    required this.employee,
    required this.onFetch,
    required this.onToggleException,
  });
  final QueryDocumentSnapshot<Map<String, dynamic>> employee;
  final VoidCallback onFetch;
  final Future<void> Function(bool enable) onToggleException;

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection('attendance')
        .where('userId', isEqualTo: employee.id)
        .where('workDate', isEqualTo: indiaBusinessDateKey(DateTime.now()))
        .snapshots(),
    builder: (context, attendanceSnapshot) {
      final checkOut = attendanceSnapshot.data?.docs
          .where(
            (doc) =>
                doc.data()['eventType'] == 'checkOut' &&
                doc.data()['voided'] != true,
          )
          .firstOrNull
          ?.data();
      final checkedOut = checkOut != null;
      final checkedIn =
          attendanceSnapshot.data?.docs.any(
            (doc) =>
                doc.data()['eventType'] == 'checkIn' &&
                doc.data()['voided'] != true,
          ) ==
          true;
      final inactive = employee.data()['accountStatus'] != 'active';
      return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance
            .collection('locationOverrides')
            .doc(employee.id)
            .snapshots(),
        builder: (context, overrideSnapshot) {
          final override = overrideSnapshot.data?.data();
          final expiry = override?['expiresAt'];
          final enabledAt = override?['enabledAt'];
          final enabledAtForComparison = enabledAt is Timestamp
              ? enabledAt
              : null;
          final overrideActive =
              override?['status'] == 'active' &&
              expiry is Timestamp &&
              expiry.toDate().isAfter(DateTime.now().toUtc()) &&
              enabledAt is Timestamp &&
              expiry.toDate().difference(enabledAt.toDate()) <=
                  const Duration(hours: 24);
          final checkoutAt = checkOut?['eventAt'];
          final postCheckoutException =
              checkedOut &&
              overrideActive &&
              checkoutAt is Timestamp &&
              enabledAtForComparison != null &&
              enabledAtForComparison.compareTo(checkoutAt) < 0 &&
              override?['workDate'] == _indiaLocationDateKey();
          final trackingWindow =
              !inactive && checkedIn && (!checkedOut || postCheckoutException);
          final unavailableMessage = inactive
              ? 'Employee account is inactive · live location stopped'
              : checkedOut && !postCheckoutException
              ? 'Location updates stopped after check-out'
              : 'Location tracking starts after check-in';
          return _MySqlEmployeeLocationCard(
            employeeUid: employee.id,
            employeeName: employee.data()['fullName'] as String? ?? 'Employee',
            trackingWindow: trackingWindow,
            unavailableMessage: unavailableMessage,
            onFetch: trackingWindow ? onFetch : null,
            footer: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _LocationFetchFailureLine(employeeUid: employee.id),
                _TodayLocationMovementLine(employeeUid: employee.id),
                _LocationExceptionControl(
                  employeeUid: employee.id,
                  checkedIn: checkedIn,
                  checkedOut: checkedOut,
                  accountActive: !inactive,
                  onToggle: onToggleException,
                ),
                _LocationRequestHistoryLine(employeeUid: employee.id),
              ],
            ),
          );
        },
      );
    },
  );
}

class _MySqlEmployeeLocationCard extends StatefulWidget {
  const _MySqlEmployeeLocationCard({
    required this.employeeUid,
    required this.employeeName,
    required this.trackingWindow,
    required this.unavailableMessage,
    required this.footer,
    this.onFetch,
  });

  final String employeeUid;
  final String employeeName;
  final bool trackingWindow;
  final String unavailableMessage;
  final Widget footer;
  final VoidCallback? onFetch;

  @override
  State<_MySqlEmployeeLocationCard> createState() =>
      _MySqlEmployeeLocationCardState();
}

class _MySqlEmployeeLocationCardState
    extends State<_MySqlEmployeeLocationCard> {
  Map<String, dynamic>? _location;
  String? _error;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    _refresh();
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 20),
      (_) => _refresh(),
    );
  }

  @override
  void didUpdateWidget(covariant _MySqlEmployeeLocationCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.employeeUid != widget.employeeUid ||
        oldWidget.trackingWindow != widget.trackingWindow) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    if (!widget.trackingWindow) {
      if (mounted)
        setState(() {
          _location = null;
          _error = null;
        });
      return;
    }
    try {
      final document = await const PrimaryDataStore().getDocument(
        'currentLocations/${widget.employeeUid}',
      );
      final raw = document['data'];
      if (!mounted) return;
      setState(() {
        _location = raw is Map ? Map<String, dynamic>.from(raw) : null;
        _error = null;
      });
    } on FirebaseException catch (error) {
      if (!mounted) return;
      setState(() {
        _location = null;
        _error = error.code == 'not-found' ? null : 'Location data unavailable';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _location = null;
        _error = 'Location data unavailable';
      });
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final latitude = _location?['latitude'];
    final longitude = _location?['longitude'];
    final capturedAt = _location?['capturedAt'];
    final accuracy = _location?['accuracyMeters'];
    return Card(
      child: ListTile(
        leading: Icon(
          Icons.location_on_outlined,
          color: Theme.of(context).colorScheme.primary,
        ),
        title: Text(widget.employeeName),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!widget.trackingWindow)
              Text(widget.unavailableMessage)
            else if (_error != null)
              Text(_error!)
            else if (latitude is num && longitude is num) ...[
              _LocationFreshnessIndicator(
                capturedAt: capturedAt,
                accuracyMeters: accuracy,
              ),
              Text(
                'Movement · ${_location?['locationChangeStatus'] ?? 'not classified'}${_location?['distanceFromPreviousMeters'] is num ? ' · ${(_location!['distanceFromPreviousMeters'] as num).round()} m from previous fix' : ''}',
              ),
              AdminLocationCoordinate(
                latitude: latitude.toDouble(),
                longitude: longitude.toDouble(),
              ),
            ] else
              const Text('Checked in · waiting for a location fix'),
            widget.footer,
          ],
        ),
        isThreeLine: true,
        trailing: widget.onFetch == null
            ? const Icon(Icons.location_off_outlined)
            : IconButton(
                tooltip: 'Fetch current location',
                onPressed: widget.onFetch,
                icon: const Icon(Icons.my_location),
              ),
      ),
    );
  }
}

class _LocationExceptionControl extends StatelessWidget {
  const _LocationExceptionControl({
    required this.employeeUid,
    required this.checkedIn,
    required this.checkedOut,
    required this.accountActive,
    required this.onToggle,
  });

  final String employeeUid;
  final bool checkedIn;
  final bool checkedOut;
  final bool accountActive;
  final Future<void> Function(bool enable) onToggle;

  @override
  Widget build(BuildContext context) =>
      StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance
            .collection('locationOverrides')
            .doc(employeeUid)
            .snapshots(),
        builder: (context, snapshot) {
          final data = snapshot.data?.data();
          final status = data?['status'];
          final enabledAt = data?['enabledAt'];
          final expiresAt = data?['expiresAt'];
          final dateMatches = data?['workDate'] == _indiaLocationDateKey();
          final armed =
              status == 'active' &&
              dateMatches &&
              enabledAt is Timestamp &&
              expiresAt is Timestamp &&
              expiresAt.toDate().isAfter(DateTime.now().toUtc()) &&
              expiresAt.toDate().difference(enabledAt.toDate()) <=
                  const Duration(hours: 24);
          final expiryText = expiresAt is Timestamp
              ? _historyDateTime(expiresAt)
              : 'expiry unavailable';
          if (armed) {
            return Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              children: [
                Text(
                  checkedOut
                      ? 'Temporary exception active until $expiryText'
                      : '24-hour window armed · expires $expiryText',
                ),
                TextButton.icon(
                  onPressed: () => onToggle(false),
                  icon: const Icon(Icons.stop_circle_outlined, size: 18),
                  label: const Text('End exception'),
                ),
              ],
            );
          }
          if (status == 'active') {
            return Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              children: [
                const Text('Temporary exception expired'),
                TextButton(
                  onPressed: () => onToggle(false),
                  child: const Text('Close record'),
                ),
              ],
            );
          }
          if (!accountActive || !checkedIn || checkedOut) {
            return const Text(
              '24-hour exception can only be enabled after check-in and before checkout.',
            );
          }
          return Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => onToggle(true),
              icon: const Icon(Icons.timer_outlined, size: 18),
              label: const Text('Enable up to 24 hours'),
            ),
          );
        },
      );
}

class _LocationFreshnessIndicator extends StatelessWidget {
  const _LocationFreshnessIndicator({
    required this.capturedAt,
    required this.accuracyMeters,
  });

  final Object? capturedAt;
  final Object? accuracyMeters;

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection('appSettings')
        .doc('organization')
        .snapshots(),
    builder: (context, snapshot) {
      final interval = LocationPolicySettings.fromMap(
        snapshot.data?.data() ?? const <String, Object?>{},
      ).intervalMinutes;
      final captureTime = capturedAt is Timestamp
          ? (capturedAt as Timestamp).toDate().toUtc()
          : null;
      final stale =
          captureTime == null ||
          DateTime.now().toUtc().difference(captureTime) >
              Duration(minutes: interval * 2);
      final accuracy = accuracyMeters is num
          ? ' · ±${(accuracyMeters as num).round()} m'
          : '';
      return Text(
        '${stale ? 'STALE' : 'Fresh'} · Captured ${_historyDateTime(capturedAt)} · ${_locationAge(capturedAt)}$accuracy',
        style: TextStyle(
          color: stale ? Theme.of(context).colorScheme.error : null,
          fontWeight: stale ? FontWeight.w700 : null,
        ),
      );
    },
  );
}

class _LocationRequestHistoryLine extends StatelessWidget {
  const _LocationRequestHistoryLine({required this.employeeUid});
  final String employeeUid;

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection('locationRequestEvents')
        .where('userId', isEqualTo: employeeUid)
        .orderBy('requestedAt', descending: true)
        .limit(3)
        .snapshots(),
    builder: (context, snapshot) {
      if (snapshot.hasError) return const Text('Fetch history unavailable');
      if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
        return const Text('No manual location requests yet');
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: snapshot.data!.docs.map((doc) {
          final data = doc.data();
          final reason = data['failureReason'] as String?;
          return Text(
            'Fetch ${data['status'] ?? 'unknown'} · ${_historyDateTime(data['requestedAt'])}'
            '${reason == null ? '' : ' · ${reason.replaceAll('_', ' ')}'}',
          );
        }).toList(),
      );
    },
  );
}

class _LocationIntervalNotice extends StatelessWidget {
  const _LocationIntervalNotice();

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection('appSettings')
        .doc('organization')
        .snapshots(),
    builder: (context, snapshot) {
      final minutes =
          snapshot.data?.data()?['locationFetchIntervalMinutes'] as int? ?? 7;
      return _AdminNotice(
        text:
            'Automatic location fetch: every $minutes minute(s). Change this in Settings center. Android may delay background updates.',
      );
    },
  );
}

class _LocationFetchFailureLine extends StatelessWidget {
  const _LocationFetchFailureLine({required this.employeeUid});
  final String employeeUid;

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection('appSettings')
        .doc('organization')
        .snapshots(),
    builder: (context, settingsSnapshot) {
      final threshold =
          (settingsSnapshot.data?.data()?['locationFailureThreshold'] as num?)
              ?.toInt() ??
          3;
      return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance
            .collection('locationFailureStates')
            .doc('${employeeUid}_location_not_updated')
            .snapshots(),
        builder: (context, failureSnapshot) {
          final failureState = failureSnapshot.data?.data();
          return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance
                .collection('locationRequests')
                .doc(employeeUid)
                .snapshots(),
            builder: (context, snapshot) {
              final data = snapshot.data?.data();
              final failures =
                  ((failureState?['count'] ?? data?['consecutiveFailureCount'])
                          as num?)
                      ?.toInt() ??
                  0;
              final status = data?['status'];
              final lastSuccess =
                  failureState?['lastSuccessAt'] ?? data?['lastSuccessAt'];
              if (failures == 0 && lastSuccess != null && status != 'pending') {
                return Text(
                  'Location received ${_historyDateTime(lastSuccess)} · consecutive failures 0/$threshold',
                );
              }
              if (failures >= threshold) {
                return Text(
                  'Location fetch failed $failures times · Review Location Inactivity for the incident',
                );
              }
              if (status == 'unavailable' || status == 'timed_out') {
                final reason = (data?['failureReason'] ?? 'reason unavailable')
                    .toString()
                    .replaceAll('_', ' ');
                return Text(
                  'Last fetch unavailable ($reason) · ${_historyDateTime(data?['respondedAt'])} · failures $failures/$threshold',
                );
              }
              if (status == 'outside_window') {
                return Text(
                  'Fetch ended because the monitoring window closed · ${_historyDateTime(data?['respondedAt'])} · this was not counted as a failed location attempt',
                );
              }
              if (status == 'pending') {
                return Text(
                  'Request created ${_historyDateTime(data?['requestedAt'])} · awaiting device response',
                );
              }
              if (status == 'fulfilled') {
                return Text(
                  'Fresh location saved ${_historyDateTime(data?['respondedAt'])} · failures reset',
                );
              }
              return Text(
                'Consecutive location fetch failures · $failures/$threshold',
              );
            },
          );
        },
      );
    },
  );
}

class _TodayLocationMovementLine extends StatelessWidget {
  const _TodayLocationMovementLine({required this.employeeUid});
  final String employeeUid;

  @override
  Widget build(BuildContext context) =>
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance
            .collection('locations')
            .where('workDate', isEqualTo: indiaBusinessDateKey(DateTime.now()))
            .snapshots(),
        builder: (context, snapshot) {
          final points =
              (snapshot.data?.docs ?? [])
                  .map((doc) => doc.data())
                  .where((row) => row['userId'] == employeeUid)
                  .toList()
                ..sort(
                  (a, b) =>
                      _historyTimestamp(b['capturedAt'])
                          .compareTo(_historyTimestamp(a['capturedAt'])),
                );
          if (points.length < 2) {
            return const Text('Movement · waiting for a second saved fix');
          }
          return Text('Movement · ${_locationMovement(points[0], points[1])}');
        },
      );
}

class AdminLocationCoordinate extends StatelessWidget {
  const AdminLocationCoordinate({
    super.key,
    required this.latitude,
    required this.longitude,
  });

  final double latitude;
  final double longitude;

  String get _coordinates =>
      '${latitude.toStringAsFixed(6)}, ${longitude.toStringAsFixed(6)}';

  Future<void> _openMap(BuildContext context, String provider) async {
    final query =
        '${latitude.toStringAsFixed(6)},${longitude.toStringAsFixed(6)}';
    final uri = provider == 'apple'
        ? Uri.https('maps.apple.com', '/', {
            'll': query,
            'q': 'Employee location',
          })
        : Uri.https('www.google.com', '/maps/search/', {
            'api': '1',
            'query': query,
          });
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the map.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(
        child: InkWell(
          onTap: () => _openMap(context, 'google'),
          child: Text(
            _coordinates,
            style: TextStyle(
              color: Theme.of(context).colorScheme.primary,
              decoration: TextDecoration.underline,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
      IconButton(
        visualDensity: VisualDensity.compact,
        tooltip: 'Copy coordinates',
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: _coordinates));
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Coordinates copied.')),
            );
          }
        },
        icon: const Icon(Icons.copy_outlined, size: 17),
      ),
      PopupMenuButton<String>(
        tooltip: 'Open in map',
        onSelected: (provider) => _openMap(context, provider),
        itemBuilder: (context) => const [
          PopupMenuItem(value: 'google', child: Text('Open in Google Maps')),
          PopupMenuItem(value: 'apple', child: Text('Open in Apple Maps')),
        ],
        child: const Padding(
          padding: EdgeInsets.all(8),
          child: Icon(Icons.map_outlined, size: 18),
        ),
      ),
    ],
  );
}

List<List<String>> _callReportRows(
  List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
) {
  final rows = <List<String>>[
    [
      'Employee',
      'Phone number',
      'Start time',
      'End time',
      'Duration (seconds)',
      'Status',
    ],
  ];
  for (final doc in docs) {
    final data = doc.data();
    rows.add([
      '${data['employeeName'] ?? data['userId'] ?? 'Employee'}',
      '${data['phoneNumber'] ?? ''}',
      _time(data['startedAt'] ?? data['eventAt']),
      _time(data['endedAt']),
      '${data['durationSeconds'] ?? ''}',
      '${data['state'] ?? 'event'}',
    ]);
  }
  return rows;
}

Future<void> _exportCallReport(
  BuildContext context,
  List<QueryDocumentSnapshot<Map<String, dynamic>>> docs, {
  required bool asPdf,
}) async {
  try {
    final rows = _callReportRows(docs);
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
    if (asPdf) {
      final report = pw.Document();
      report.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4.landscape,
          build: (context) => [
            pw.Text(
              'Ech El Bee Call Report',
              style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 10),
            pw.TableHelper.fromTextArray(
              data: rows,
              headerDecoration: const pw.BoxDecoration(
                color: PdfColor.fromInt(0xFFE5F4F0),
              ),
              headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
              cellStyle: const pw.TextStyle(fontSize: 8),
              cellPadding: const pw.EdgeInsets.all(5),
            ),
          ],
        ),
      );
      final bytes = await report.save();
      if (!context.mounted) return;
      await saveAndOfferPdf(
        context,
        name: 'echelbee_calls_$stamp',
        bytes: bytes,
      );
    } else {
      final workbook = Excel.createExcel();
      workbook.rename('Sheet1', 'Calls');
      final sheet = workbook['Calls'];
      for (final row in rows) {
        sheet.appendRow(row.map(TextCellValue.new).toList());
      }
      final bytes = workbook.encode();
      if (bytes == null) throw StateError('Could not create Excel file.');
      await FileSaver.instance.saveToDownloads(
        name: 'echelbee_calls_$stamp',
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
          content: Text(asPdf ? 'PDF report saved.' : 'Excel report saved.'),
        ),
      );
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not export the call report.')),
      );
    }
  }
}

class AdminCallMonitoringPage extends StatefulWidget {
  const AdminCallMonitoringPage({super.key});

  @override
  State<AdminCallMonitoringPage> createState() =>
      _AdminCallMonitoringPageState();
}

class _AdminCallMonitoringPageState extends State<AdminCallMonitoringPage> {
  String _employeeUid = '__all__';

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Call monitoring · employee-wise')),
    body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('users').snapshots(),
      builder: (context, usersSnapshot) {
        if (usersSnapshot.hasError)
          return const Center(
            child: Text('Employee list could not be loaded.'),
          );
        if (!usersSnapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final employees =
            usersSnapshot.data!.docs
                .where((doc) => currentEmployee(doc.data()))
                .toList()
              ..sort(
                (a, b) => '${a.data()['fullName'] ?? ''}'
                    .toLowerCase()
                    .compareTo('${b.data()['fullName'] ?? ''}'.toLowerCase()),
              );
        final stream = FirebaseFirestore.instance
            .collection('callEvents')
            .limit(5000)
            .snapshots();
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: stream,
          builder: (context, callsSnapshot) {
            if (callsSnapshot.hasError)
              return const Center(
                child: Text('Call events could not be loaded.'),
              );
            if (!callsSnapshot.hasData)
              return const Center(child: CircularProgressIndicator());
            final allDocs = callsSnapshot.data!.docs;
            final docs =
                allDocs
                    .where(
                      (doc) =>
                          _employeeUid == '__all__' ||
                          doc.data()['userId'] == _employeeUid,
                    )
                    .toList()
                  ..sort(
                    (a, b) =>
                        _timeOrder(b.data()['eventAt'])
                            .compareTo(_timeOrder(a.data()['eventAt'])),
                  );
            final names = {
              for (final employee in employees)
                employee.id: '${employee.data()['fullName'] ?? 'Employee'}',
            };
            final grouped =
                <String, List<QueryDocumentSnapshot<Map<String, dynamic>>>>{};
            for (final doc in docs) {
              final uid = doc.data()['userId'] as String? ?? 'unknown';
              (grouped[uid] ??= []).add(doc);
            }
            return ListView(
              padding: const EdgeInsets.all(12),
              children: [
                const _AdminNotice(
                  text: 'Call records are shown separately by employee. Android may withhold numbers unless call-log access is granted.',
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value:
                      employees.any((employee) => employee.id == _employeeUid)
                      ? _employeeUid
                      : '__all__',
                  decoration: const InputDecoration(labelText: 'Employee'),
                  items: [
                    const DropdownMenuItem(
                      value: '__all__',
                      child: Text('All employees'),
                    ),
                    ...employees.map(
                      (employee) => DropdownMenuItem(
                        value: employee.id,
                        child: Text(
                          '${employee.data()['fullName'] ?? 'Employee'} · ${employee.data()['employeeId'] ?? employee.data()['username'] ?? 'Not recorded'}',
                        ),
                      ),
                    ),
                  ],
                  onChanged: (value) =>
                      setState(() => _employeeUid = value ?? '__all__'),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: docs.isEmpty
                          ? null
                          : () => _exportCallReport(context, docs, asPdf: true),
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('Download PDF'),
                    ),
                    OutlinedButton.icon(
                      onPressed: docs.isEmpty
                          ? null
                          : () =>
                                _exportCallReport(context, docs, asPdf: false),
                      icon: const Icon(Icons.table_view_outlined),
                      label: const Text('Download Excel'),
                    ),
                  ],
                ),
                if (docs.isEmpty)
                  const _AdminNotice(
                    text: 'No call records are available for this employee.',
                  ),
                ...grouped.entries.map(
                  (entry) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 14, bottom: 4),
                        child: Text(
                          names[entry.key] ??
                              entry.value.first.data()['employeeName']
                                  as String? ??
                              'Employee',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      ...entry.value.map((doc) {
                        final data = doc.data();
                        final startedAt = data['startedAt'] ?? data['eventAt'];
                        final endedAt = data['endedAt'];
                        final number = (data['phoneNumber'] as String? ?? '')
                            .trim();
                        final duration = data['durationSeconds'];
                        return Card(
                          child: ListTile(
                            leading: Icon(
                              Icons.phone_in_talk_outlined,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            title: Text('${data['state'] ?? 'Call event'}'),
                            subtitle: Text(
                              'Number: ${number.isEmpty ? 'Unavailable' : number}\nStart: ${_time(startedAt)} · End: ${_time(endedAt)}${duration is num ? ' · ${duration.toInt()} sec' : ''}',
                            ),
                            isThreeLine: true,
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    ),
  );
}

DateTime _timeOrder(dynamic value) => value is Timestamp
    ? value.toDate()
    : DateTime.fromMillisecondsSinceEpoch(0);

class _AdminActionTile extends StatelessWidget {
  const _AdminActionTile({
    required this.icon,
    required this.title,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
      title: Text(title),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    ),
  );
}

class _AdminNotice extends StatelessWidget {
  const _AdminNotice({required this.text, this.isError = false});
  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) => Card(
    color: isError
        ? Theme.of(context).colorScheme.errorContainer
        : Theme.of(context).colorScheme.secondaryContainer,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Text(
        text,
        style: TextStyle(
          color: isError
              ? Theme.of(context).colorScheme.onErrorContainer
              : Theme.of(context).colorScheme.onSecondaryContainer,
          height: 1.4,
        ),
      ),
    ),
  );
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.secondaryContainer,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 11,
        color: Theme.of(context).colorScheme.primary,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

class _MetricPill extends StatelessWidget {
  const _MetricPill({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 8),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(width: 6),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    ),
  );
}

String _todayKey() => indiaBusinessDateKey(DateTime.now());

String _keyFromDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String _time(dynamic value) {
  if (value is! Timestamp) return '—';
  final date = value.toDate().toUtc().add(
    const Duration(hours: 5, minutes: 30),
  );
  final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
  return '$hour:${date.minute.toString().padLeft(2, '0')} ${date.hour >= 12 ? 'PM' : 'AM'}';
}

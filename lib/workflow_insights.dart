import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:pdf/widgets.dart' as pw;

import 'fsm_backend.dart';
import 'field_operations.dart';
import 'pdf_download.dart';
import 'workflow_portal.dart';

Future<void> raisePayrollClarification(
  BuildContext context,
  Map<String, dynamic> payroll, {
  int? deductionIndex,
}) async {
  final explanation = TextEditingController();
  final ids = <String>[];
  bool busy = false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('Payroll clarification'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: explanation,
                  minLines: 3,
                  maxLines: 7,
                  decoration: const InputDecoration(labelText: 'Explanation'),
                ),
                const SizedBox(height: 16),
                Text('${ids.length} supporting document(s) attached'),
                TextButton.icon(
                  onPressed: busy
                      ? null
                      : () async {
                          set(() => busy = true);
                          try {
                            final files = await FilePicker.pickFiles(
                              type: FileType.custom,
                              allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
                            );
                            for (final file in files.take(5 - ids.length)) {
                              final uploaded = await callFsmBackend(
                                'machineAttachmentUpload',
                                {
                                  'filename': file.name,
                                  'base64': base64Encode(
                                    await file.readAsBytes(),
                                  ),
                                },
                              );
                              ids.add('${uploaded['attachmentId']}');
                            }
                          } catch (e) {
                            if (ctx.mounted) workflowMessage(ctx, e);
                          } finally {
                            if (ctx.mounted) set(() => busy = false);
                          }
                        },
                  icon: const Icon(Icons.attach_file),
                  label: const Text('Attach PDF or image'),
                ),
                if (busy) const LinearProgressIndicator(),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: busy ? null : () => Navigator.pop(ctx, true),
            child: const Text('Submit query'),
          ),
        ],
      ),
    ),
  );
  final text = explanation.text.trim();
  explanation.dispose();
  if (ok != true || !context.mounted) return;
  try {
    await callFsmBackend('raisePayrollQuery', {
      'payrollId': payroll['id'],
      'deductionIndex': deductionIndex,
      'explanation': text,
      'attachmentIds': ids,
    });
    if (context.mounted)
      workflowMessage(
        context,
        'Query submitted. Track the response in My payroll queries.',
      );
  } catch (e) {
    if (context.mounted) workflowMessage(context, e);
  }
}

Future<void> openWorkflowAttachment(
  BuildContext context,
  String id, {
  String? machineId,
}) async {
  try {
    final result = await callFsmBackend('machineAttachmentDownload', {
      'attachmentId': id,
      'machineId': machineId,
    });
    final bytes = base64Decode('${result['base64']}');
    if (!context.mounted) return;
    if (result['mime'] == 'application/pdf') {
      await saveAndOfferPdf(context, name: 'Echelbee_document', bytes: bytes);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 6,
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  } catch (e) {
    if (context.mounted) workflowMessage(context, e);
  }
}

String counterLabel(String key) =>
    const {
      'total': 'Total impressions',
      'bwTotal': 'Black & white total',
      'colorTotal': 'Colour total',
      'copierBw': 'Copier — black & white',
      'copierColor': 'Copier — colour',
      'printerBw': 'Printer — black & white',
      'printerColor': 'Printer — colour',
      'scanner': 'Scans',
      'scannerBw': 'Black & white scans',
      'scannerColor': 'Colour scans',
      'bwOther': 'Other black & white pages',
      'colorOther': 'Other colour pages',
      'fax': 'Fax',
      'duplex': 'Duplex',
      'a3': 'A3 pages',
      'a4': 'A4 pages',
    }[key] ??
    key
        .replaceAll('_', ' ')
        .replaceAllMapped(RegExp('[A-Z]'), (m) => ' ${m[0]}');

class MachineInsightsPage extends StatefulWidget {
  const MachineInsightsPage({super.key, this.machineId});
  final String? machineId;
  @override
  State<MachineInsightsPage> createState() => _MachineInsightsPageState();
}

class _MachineInsightsPageState extends State<MachineInsightsPage> {
  String _group = 'month', _brand = '', _field = '';
  DateTimeRange? _range;
  late Future<Map<String, dynamic>> _data;
  final _engineer = TextEditingController(),
      _customer = TextEditingController();
  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _engineer.dispose();
    _customer.dispose();
    super.dispose();
  }

  String _date(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  void _reload() => setState(() {
    _data = callFsmBackend('machineCounterAnalytics', {
      'machineId': widget.machineId,
      'groupBy': _group,
      'brand': _brand,
      'engineerUsername': _engineer.text.trim(),
      'customerName': _customer.text.trim(),
      'from': _range == null ? null : _date(_range!.start),
      'through': _range == null ? null : _date(_range!.end),
    });
  });
  Future<void> _export(Map<String, dynamic> data, bool pdf) async {
    final rows = <List<String>>[
      ['Period / group', 'Counter', 'Verified usage'],
      for (final r in workflowRows(data['periods']))
        for (final e in workflowMap(r['counters']).entries)
          ['${r['period']}', counterLabel(e.key), '${e.value}'],
    ];
    try {
      if (pdf) {
        final doc = pw.Document();
        doc.addPage(
          pw.MultiPage(
            build: (_) => [
              pw.Text(
                'Ech El Bee - Verified counter usage',
                style: pw.TextStyle(fontSize: 20),
              ),
              pw.SizedBox(height: 16),
              pw.TableHelper.fromTextArray(data: rows),
            ],
          ),
        );
        if (mounted)
          await saveAndOfferPdf(
            context,
            name: 'EchElBee_Counter_Usage',
            bytes: await doc.save(),
          );
      } else {
        final text = rows
            .map(
              (r) => r
                  .map(
                    (v) =>
                        '"${(RegExp(r'^[=+@-]').hasMatch(v) ? "'$v" : v).replaceAll('"', '""')}"',
                  )
                  .join(','),
            )
            .join('\r\n');
        await FileSaver.instance.saveToDownloads(
          name: 'EchElBee_Counter_Usage',
          bytes: Uint8List.fromList(utf8.encode(text)),
          fileExtension: 'csv',
          mimeType: MimeType.other,
        );
      }
    } catch (e) {
      if (mounted) workflowMessage(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Counter usage & trends'),
      actions: [
        IconButton(onPressed: _reload, icon: const Icon(Icons.refresh)),
      ],
    ),
    body: WorkflowFuture(
      future: _data,
      retry: _reload,
      builder: (data) {
        final periods = workflowRows(data['periods']),
            fields = workflowMap(data['totals']).keys.toList();
        final selected = fields.contains(_field)
            ? _field
            : fields.contains('total')
            ? 'total'
            : fields.firstOrNull ?? '';
        final maximum = periods.fold<double>(1, (a, r) {
          final n =
              (workflowMap(r['counters'])[selected] as num?)?.toDouble() ?? 0;
          return n > a ? n : a;
        });
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              '${data['verifiedReadings'] ?? 0} verified readings',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text('Last reading: ${workflowTime(data['lastObservedAt'])}'),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 16,
              children: [
                SizedBox(
                  width: 200,
                  child: DropdownButtonFormField<String>(
                    initialValue: _group,
                    decoration: const InputDecoration(
                      labelText: 'Group usage by',
                    ),
                    items:
                        {
                              'day': 'Day',
                              'week': 'Week',
                              'month': 'Month',
                              'year': 'Year',
                              'customer': 'Organization',
                              'brand': 'Manufacturer',
                              'model': 'Machine model',
                              'engineer': 'Engineer username',
                            }.entries
                            .map(
                              (e) => DropdownMenuItem(
                                value: e.key,
                                child: Text(e.value),
                              ),
                            )
                            .toList(),
                    onChanged: (v) {
                      _group = v ?? 'month';
                      _reload();
                    },
                  ),
                ),
                SizedBox(
                  width: 180,
                  child: DropdownButtonFormField<String>(
                    initialValue: _brand,
                    decoration: const InputDecoration(
                      labelText: 'Manufacturer',
                    ),
                    items:
                        {
                              '': 'All manufacturers',
                              'RICOH': 'RICOH',
                              'SHARP': 'SHARP',
                              'UNIDENTIFIED': 'Unidentified',
                            }.entries
                            .map(
                              (e) => DropdownMenuItem(
                                value: e.key,
                                child: Text(e.value),
                              ),
                            )
                            .toList(),
                    onChanged: (v) {
                      _brand = v ?? '';
                      _reload();
                    },
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final d = await showDateRangePicker(
                      context: context,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                      initialDateRange: _range,
                    );
                    if (d != null) {
                      _range = d;
                      _reload();
                    }
                  },
                  icon: const Icon(Icons.date_range),
                  label: Text(
                    _range == null
                        ? 'All dates'
                        : '${_date(_range!.start)} - ${_date(_range!.end)}',
                  ),
                ),
                if (_range != null)
                  TextButton(
                    onPressed: () {
                      _range = null;
                      _reload();
                    },
                    child: const Text('Clear dates'),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 16,
              children: [
                SizedBox(
                  width: 280,
                  child: TextField(
                    controller: _customer,
                    decoration: const InputDecoration(
                      labelText: 'Organization name',
                    ),
                    onSubmitted: (_) => _reload(),
                  ),
                ),
                SizedBox(
                  width: 230,
                  child: TextField(
                    controller: _engineer,
                    decoration: const InputDecoration(
                      labelText: 'Engineer username',
                    ),
                    onSubmitted: (_) => _reload(),
                  ),
                ),
                FilledButton(
                  onPressed: _reload,
                  child: const Text('Apply filters'),
                ),
                OutlinedButton(
                  onPressed: () => _export(data, false),
                  child: const Text('Export CSV'),
                ),
                OutlinedButton(
                  onPressed: () => _export(data, true),
                  child: const Text('Download PDF'),
                ),
              ],
            ),
            const SizedBox(height: 20),
            if (fields.isNotEmpty)
              DropdownButtonFormField<String>(
                key: ValueKey(fields.join(',')),
                initialValue: selected,
                decoration: const InputDecoration(labelText: 'Counter'),
                items: fields
                    .map(
                      (f) => DropdownMenuItem(
                        value: f,
                        child: Text(counterLabel(f)),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setState(() => _field = v ?? ''),
              ),
            const SizedBox(height: 20),
            const Text(
              'Usage is the increase between verified readings. The first reading is a baseline. Unverified readings and unresolved decreases are excluded.',
            ),
            if (periods.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'At least two verified readings are needed to calculate usage.',
                ),
              ),
            ...periods.map((r) {
              final value = workflowMap(r['counters'])[selected];
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text('${r['period']}')),
                          Text(value == null ? 'Not available' : '$value'),
                        ],
                      ),
                      const SizedBox(height: 10),
                      LinearProgressIndicator(
                        value: value is num ? (value / maximum).clamp(0, 1) : 0,
                        minHeight: 8,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        );
      },
    ),
  );
}

class MachineReviewQueuePage extends StatefulWidget {
  const MachineReviewQueuePage({super.key});
  @override
  State<MachineReviewQueuePage> createState() => _MachineReviewQueuePageState();
}

class _MachineReviewQueuePageState extends State<MachineReviewQueuePage> {
  String _status = 'pending';
  late Future<Map<String, dynamic>> _data;
  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() => setState(() {
    _data = callFsmBackend('machineReviewQueue', {'status': _status});
  });
  Future<void> _review(Map<String, dynamic> row) async {
    final labels = <String, String>{
      'Pending': 'pending',
      'In progress': 'in_progress',
      'Clarification required': 'clarification_required',
      if (row['source'] != 'counter_reading') 'Rejected': 'rejected',
      if (row['source'] != 'counter_reading') 'Completed': 'completed',
    };
    final result = await workflowForm(
      context,
      'Review machine information',
      {
        'Status':
            labels.entries
                .where((e) => e.value == row['status'])
                .firstOrNull
                ?.key ??
            'Pending',
        'Assign to administrator username':
            '${row['assignedToUsername'] ?? ''}',
        'Reason': '',
      },
      choices: {'Status': labels.keys.toList()},
      multiline: {'Reason'},
    );
    if (result == null) return;
    try {
      await callFsmBackend('reviewMachineConflict', {
        'id': row['id'],
        'status': labels[result['Status']],
        'assignedToUsername': result['Assign to administrator username'],
        'reason': result['Reason'],
      });
      if (mounted) _reload();
    } catch (e) {
      if (mounted) workflowMessage(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Machine verification queue'),
      actions: [
        IconButton(onPressed: _reload, icon: const Icon(Icons.refresh)),
      ],
    ),
    body: WorkflowFuture(
      future: _data,
      retry: _reload,
      builder: (data) {
        final rows = workflowRows(data['rows']);
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children:
                  const {
                        'pending': 'Pending',
                        'in_progress': 'In progress',
                        'clarification_required': 'Clarification',
                        'completed': 'Completed',
                        'rejected': 'Rejected',
                        '': 'All',
                      }.entries
                      .map(
                        (e) => ChoiceChip(
                          selected: _status == e.key,
                          label: Text(e.value),
                          onSelected: (_) {
                            _status = e.key;
                            _reload();
                          },
                        ),
                      )
                      .toList(),
            ),
            const SizedBox(height: 16),
            if (rows.isEmpty)
              const Text('No review records match this status.'),
            ...rows.map(
              (r) => Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${r['source'] ?? 'Machine update'} · ${r['daysPending'] ?? 0} day(s) pending',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        'Submitted by @${r['submittedByUsername'] ?? 'Not recorded'} · Assigned to @${r['assignedToUsername'] ?? 'Unassigned'}',
                      ),
                      ...workflowRows(r['conflicts']).map(
                        (conflict) => ListTile(
                          dense: true,
                          title: Text('${conflict['field']}'),
                          subtitle: Text(
                            'Current: ${conflict['current']}\nProposed: ${conflict['proposed']}',
                          ),
                        ),
                      ),
                      Text('${r['reviewReason'] ?? r['reason'] ?? ''}'),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton(
                            onPressed: () => _review(r),
                            child: const Text('Review / assign'),
                          ),
                          if (r['machineId'] != null)
                            OutlinedButton(
                              onPressed: () =>
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute<void>(
                                      builder: (_) => MachineLifecycleDetail(
                                        machineId: '${r['machineId']}',
                                        administrator: true,
                                      ),
                                    ),
                                  ).then((_) {
                                    if (mounted) _reload();
                                  }),
                              child: const Text('Open machine'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class PayrollClarificationCenter extends StatelessWidget {
  const PayrollClarificationCenter({super.key, this.administrator = false});
  final bool administrator;
  Future<void> _reply(
    BuildContext context,
    QueryDocumentSnapshot<Map<String, dynamic>> row,
  ) async {
    const labels = {
      'Under review': 'under_review',
      'Need employee clarification': 'clarification_required',
      'Approve correction for a later payroll': 'approved_for_correction',
      'Reject': 'rejected',
      'Resolve': 'resolved',
    };
    final f = await workflowForm(
      context,
      'Respond to payroll query',
      {'Decision': 'Under review', 'Response': ''},
      choices: {'Decision': labels.keys.toList()},
      multiline: {'Response'},
    );
    if (f == null) return;
    try {
      await callFsmBackend('reviewPayrollQuery', {
        'id': row.id,
        'status': labels[f['Decision']],
        'response': f['Response'],
      });
    } catch (e) {
      if (context.mounted) workflowMessage(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    Query<Map<String, dynamic>> query = FirebaseFirestore.instance.collection(
      'payrollClarifications',
    );
    if (!administrator)
      query = query.where(
        'userId',
        isEqualTo: FirebaseAuth.instance.currentUser?.uid,
      );
    return Scaffold(
      appBar: AppBar(
        title: Text(
          administrator ? 'Payroll clarification inbox' : 'My payroll queries',
        ),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: query.snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError)
            return const Center(
              child: Text('Payroll queries could not be loaded.'),
            );
          if (!snapshot.hasData)
            return const Center(child: CircularProgressIndicator());
          final rows = [...snapshot.data!.docs]
            ..sort(
              (a, b) =>
                  '${b.data()['period']}'.compareTo('${a.data()['period']}'),
            );
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              const Text(
                'Queries and responses are tracked here. A response does not alter finalized payroll; an approved correction requires a separately authorized adjustment.',
              ),
              if (rows.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Text('No payroll queries yet.'),
                ),
              ...rows.map((r) {
                final data = r.data();
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${data['period']} · @${data['username'] ?? ''}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text('${data['status']}'.replaceAll('_', ' ')),
                        const SizedBox(height: 12),
                        Text('${data['explanation']}'),
                        if (data['response'] != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              'Administrator response: ${data['response']}',
                            ),
                          ),
                        Text(workflowTime(data['updatedAt'])),
                        for (final attachment
                            in data['attachmentIds'] as List? ?? [])
                          TextButton.icon(
                            onPressed: () =>
                                openWorkflowAttachment(context, '$attachment'),
                            icon: const Icon(Icons.attachment),
                            label: const Text('Supporting document'),
                          ),
                        if (administrator)
                          TextButton(
                            onPressed: () => _reply(context, r),
                            child: const Text('Respond'),
                          ),
                      ],
                    ),
                  ),
                );
              }),
            ],
          );
        },
      ),
    );
  }
}

class Customer360Page extends StatelessWidget {
  const Customer360Page({super.key, required this.customerId});
  final String customerId;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Customer 360°')),
    body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .doc('customers/$customerId')
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return const Center(
            child: Text('Customer details could not be loaded.'),
          );
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final data = snapshot.data!.data() ?? {};
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              '${data['name'] ?? data['customerName'] ?? 'Customer'}',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            Text(
              '${data['siteAddress'] ?? ''}\n${data['contactPerson'] ?? ''} · ${data['phone'] ?? ''}\n${data['email'] ?? ''}',
            ),
            const SizedBox(height: 20),
            Text(
              'Machines, agreements and service history',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('machines')
                  .where('customerId', isEqualTo: customerId)
                  .snapshots(),
              builder: (context, machines) {
                if (machines.hasError)
                  return const Text('Machines could not be loaded.');
                if (!machines.hasData) return const LinearProgressIndicator();
                final rows =
                    machines.data!.docs
                        .where(
                          (d) =>
                              d.data()['isDeleted'] != true &&
                              d.data()['mergedInto'] == null,
                        )
                        .toList()
                      ..sort(
                        (a, b) => '${a.data()['serialNumber'] ?? ''}'.compareTo(
                          '${b.data()['serialNumber'] ?? ''}',
                        ),
                      );
                return Column(
                  children: [
                    Text('${rows.length} machine(s) registered'),
                    ...rows.map(
                      (r) => Card(
                        child: ListTile(
                          leading: const Icon(Icons.print_outlined),
                          title: Text(
                            '${r.data()['brand'] ?? 'Unidentified'} ${r.data()['model'] ?? 'Model pending'}',
                          ),
                          subtitle: Text(
                            'Serial ${r.data()['serialNumber'] ?? 'Pending'} · ${r.data()['serviceMode'] == 'amc' ? 'AMC' : 'On call'}\nLast service: ${workflowTime(r.data()['lastServiceAt'])}',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => MachineLifecycleDetail(
                                machineId: r.id,
                                administrator: true,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 24),
            Text(
              'Service calls and installations',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('serviceCalls')
                  .where('customerId', isEqualTo: customerId)
                  .snapshots(),
              builder: (context, calls) {
                if (calls.hasError)
                  return const Text('Work history could not be loaded.');
                if (!calls.hasData) return const LinearProgressIndicator();
                final rows = calls.data!.docs
                    .where((d) => d.data()['isDeleted'] != true)
                    .toList();
                return Column(
                  children: rows
                      .map(
                        (r) => Card(
                          child: ListTile(
                            onTap: () => openMachineWorkReport(context, r.id),
                            trailing: const Icon(Icons.open_in_new),
                            title: Text(
                              '${r.data()['serviceCallNumber'] ?? r.data()['callNumber'] ?? r.data()['title'] ?? 'Work order'}',
                            ),
                            subtitle: Text(
                              '${r.data()['workType']} · ${r.data()['status']}\n${workflowTime(r.data()['createdAt'])}\n${r.data()['description'] ?? ''}',
                            ),
                          ),
                        ),
                      )
                      .toList(),
                );
              },
            ),
          ],
        );
      },
    ),
  );
}

class CounterTemplatePage extends StatefulWidget {
  const CounterTemplatePage({super.key});
  @override
  State<CounterTemplatePage> createState() => _CounterTemplatePageState();
}

class _CounterTemplatePageState extends State<CounterTemplatePage> {
  Future<void> _add() async {
    final fields = [
      'total',
      'bwTotal',
      'colorTotal',
      'copierBw',
      'copierColor',
      'printerBw',
      'printerColor',
      'duplex',
      'scanner',
      'fax',
      'a3',
      'a4',
    ];
    final f = await workflowForm(
      context,
      'Add a counter label mapping',
      {
        'Template name': '',
        'Manufacturer': 'RICOH',
        'Model (optional)': '',
        'Printed label': '',
        'Counter': counterLabel('total'),
        'Reason': '',
      },
      choices: {
        'Manufacturer': [
          'RICOH',
          'SHARP',
          'KONICA_MINOLTA',
          'All manufacturers',
        ],
        'Counter': fields.map(counterLabel).toList(),
      },
      multiline: {'Reason'},
    );
    if (f == null) return;
    try {
      await callFsmBackend('saveCounterTemplate', {
        'name': f['Template name'],
        'brand': f['Manufacturer'] == 'All manufacturers'
            ? 'ANY'
            : f['Manufacturer'],
        'model': f['Model (optional)'],
        'label': f['Printed label'],
        'field': fields.firstWhere((v) => counterLabel(v) == f['Counter']),
        'reason': f['Reason'],
      });
    } catch (e) {
      if (mounted) workflowMessage(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Counter reading templates'),
      actions: [IconButton(onPressed: _add, icon: const Icon(Icons.add))],
    ),
    body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('counterOcrTemplates')
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return const Center(child: Text('Templates could not be loaded.'));
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Standard counter labels are recognized automatically. Add a mapping when a manufacturer uses another printed label. All readings still require verification.',
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _add,
              icon: const Icon(Icons.add),
              label: const Text('Add label mapping'),
            ),
            ...snapshot.data!.docs.map(
              (d) => Card(
                child: ListTile(
                  title: Text(
                    '${d.data()['name'] ?? 'Counter template'} · ${d.data()['brand']}',
                  ),
                  subtitle: Text(
                    workflowRows(d.data()['aliases'])
                        .map(
                          (a) =>
                              '${a['label']} → ${counterLabel('${a['key']}')}',
                        )
                        .join('\n'),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

Future<void> openWorkflowNotice(
  BuildContext context,
  Map<String, dynamic> notice, {
  bool administrator = false,
}) async {
  final action = workflowMap(notice['action']);
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) return;
  final kind = '${action['kind'] ?? ''}';
  Widget? destination;
  if (kind.startsWith('attendance'))
    destination = AttendanceWorkflowPage(
      administrator: administrator,
      userId: administrator ? action['userId'] as String? : user.uid,
    );
  if (kind == 'deductions') destination = const EmployeeDeductionsPage();
  if (kind == 'payroll_queries')
    destination = PayrollClarificationCenter(administrator: administrator);
  if (kind == 'machines')
    destination = action['machineId'] != null
        ? MachineLifecycleDetail(
            machineId: '${action['machineId']}',
            administrator: administrator,
          )
        : MachineLifecyclePage(administrator: administrator);
  if (kind == 'field_work')
    destination = administrator
        ? AdminFieldOperationsPage(administratorUid: user.uid)
        : EmployeeFieldWorkPage(user: user);
  if (destination != null && context.mounted)
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => destination!),
    );
}

class NotificationDeliveryPage extends StatefulWidget {
  const NotificationDeliveryPage({super.key, this.notificationId});
  final String? notificationId;
  @override
  State<NotificationDeliveryPage> createState() =>
      _NotificationDeliveryPageState();
}

class _NotificationDeliveryPageState extends State<NotificationDeliveryPage> {
  String _status = '';
  int _limit = 100;
  Future<void> _action(String id, String action) async {
    final f = await workflowForm(
      context,
      action == 'retryWorkflowNotification'
          ? 'Retry delivery'
          : 'Resolve notification',
      {'Reason': ''},
      multiline: {'Reason'},
    );
    if (f == null) return;
    try {
      await callFsmBackend(action, {
        'id': id,
        'reason': f['Reason'],
        'resolved': action == 'acknowledgeNotification',
      });
      if (mounted) workflowMessage(context, 'Saved.');
    } catch (e) {
      if (mounted) workflowMessage(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Notification delivery and history')),
    body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: widget.notificationId == null
          ? FirebaseFirestore.instance
                .collection('notifications')
                .orderBy('createdAt', descending: true)
                .limit(_limit)
                .snapshots()
          : FirebaseFirestore.instance
                .collection('notifications')
                .where(FieldPath.documentId, isEqualTo: widget.notificationId)
                .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return const Center(
            child: Text('Notification history could not be loaded.'),
          );
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final rows = snapshot.data!.docs
            .where(
              (d) => _status.isEmpty || d.data()['deliveryStatus'] == _status,
            )
            .toList();
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Wrap(
              spacing: 8,
              children:
                  {
                        '': 'All',
                        'sent': 'Accepted',
                        'pending': 'Queued',
                        'retry_pending': 'Retry pending',
                        'failed': 'Failed',
                      }.entries
                      .map(
                        (e) => ChoiceChip(
                          label: Text(e.value),
                          selected: _status == e.key,
                          onSelected: (_) => setState(() => _status = e.key),
                        ),
                      )
                      .toList(),
            ),
            const SizedBox(height: 12),
            const Text(
              'Accepted means the mail or push provider accepted the notification. It does not confirm inbox placement or that a person read it.',
            ),
            ...rows.map((doc) {
              final row = doc.data();
              return Card(
                child: ExpansionTile(
                  title: Text(
                    '${row['employeeName'] ?? ''} · ${row['title'] ?? 'Update'}',
                  ),
                  subtitle: Text(
                    '${workflowTime(row['createdAt'])} · ${row['severity'] ?? 'information'} · ${row['deliveryStatus'] ?? 'Legacy in-app notice'}',
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SelectableText(
                            '${row['message'] ?? ''}\nUsername: @${row['employeeUsername'] ?? ''}\nEmail: ${row['emailStatus'] ?? 'Not requested'}\nPush: ${row['pushStatus'] ?? 'Pending'}\nState: ${row['status'] ?? 'unread'}\nLast error: ${row['lastDeliveryError'] ?? '—'}',
                          ),
                          for (final attempt in workflowRows(
                            row['deliveryAttempts'],
                          ))
                            Text(
                              '${workflowTime(attempt['at'])} · ${attempt['outcome']} · ${attempt['code']}',
                            ),
                          if (row['acknowledgedAt'] != null)
                            Text(
                              'Acknowledged ${workflowTime(row['acknowledgedAt'])} by @${row['acknowledgedByUsername']}',
                            ),
                          if (row['resolvedAt'] != null)
                            Text(
                              'Resolved ${workflowTime(row['resolvedAt'])}: ${row['resolution']}',
                            ),
                          Wrap(
                            spacing: 8,
                            children: [
                              TextButton(
                                onPressed: () => openWorkflowNotice(
                                  context,
                                  row,
                                  administrator: true,
                                ),
                                child: const Text('Open related record'),
                              ),
                              if (row['deliveryStatus'] == 'failed' ||
                                  row['deliveryStatus'] == 'retry_pending')
                                TextButton(
                                  onPressed: () => _action(
                                    doc.id,
                                    'retryWorkflowNotification',
                                  ),
                                  child: const Text('Retry delivery'),
                                ),
                              if (row['status'] != 'resolved')
                                TextButton(
                                  onPressed: () => _action(
                                    doc.id,
                                    'acknowledgeNotification',
                                  ),
                                  child: const Text('Resolve'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
            if (widget.notificationId == null && snapshot.data!.size >= _limit)
              OutlinedButton(
                onPressed: () => setState(() => _limit += 100),
                child: const Text('Load earlier notifications'),
              ),
          ],
        );
      },
    ),
  );
}

Future<void> openMachineWorkReport(
  BuildContext context,
  String workOrderId,
) async {
  try {
    final doc = await FirebaseFirestore.instance
        .doc('serviceCalls/$workOrderId')
        .get();
    if (!doc.exists) throw StateError('The linked work order is unavailable.');
    final row = doc.data()!;
    final encoded = row['reportPdfBase64'];
    if (encoded is String && encoded.isNotEmpty) {
      final bytes = base64Decode(encoded);
      if (context.mounted)
        await saveAndOfferPdf(
          context,
          name: 'Echelbee_${row['serviceCallNumber'] ?? 'Field_Report'}'
              .replaceAll(RegExp('[^A-Za-z0-9_-]'), '_'),
          bytes: bytes,
        );
    } else if (context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            '${row['serviceCallNumber'] ?? row['title'] ?? 'Work order'}',
          ),
          content: SingleChildScrollView(
            child: Text(
              'Customer: ${row['customerName'] ?? ''}\nStatus: ${row['status'] ?? ''}\nDue: ${workflowTime(row['dueAt'])}\nIssue: ${row['issue'] ?? row['scope'] ?? row['description'] ?? ''}\n\nA downloadable report will appear after the engineer submits the report.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    }
  } catch (e) {
    if (context.mounted) workflowMessage(context, e);
  }
}

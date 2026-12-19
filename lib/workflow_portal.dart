import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart' as archive;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:excel/excel.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf/pdf.dart';

import 'counter_collection.dart';
import 'machine_import.dart';
import 'workflow_insights.dart';
import 'fsm_backend.dart';
import 'pdf_download.dart';

Map<String, dynamic> workflowMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : {};
List<Map<String, dynamic>> workflowRows(Object? value) =>
    value is List ? value.map(workflowMap).toList() : [];
String machineBrandLabel(Object? value) => value == 'KONICA_MINOLTA'
    ? 'Konica Minolta'
    : value == 'UNIDENTIFIED'
    ? 'Unidentified'
    : '${value ?? 'Unidentified'}';
String attendanceCalendarCode(Object? value) {
  final code = '$value'.trim().toUpperCase();
  if (code == 'REG') return 'P';
  if (const {'CL', 'SL', 'LOP', 'LEAVE', 'UNPAID LEAVE'}.contains(code)) {
    return 'L';
  }
  return code;
}

String workflowTime(Object? value) {
  final parsed = value is Timestamp
      ? value.toDate()
      : DateTime.tryParse('$value');
  if (parsed == null) return '—';
  final d = parsed.toUtc().add(const Duration(hours: 5, minutes: 30));
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')} IST';
}

String workflowMinute(Object? value) {
  final n = value is num ? value.toInt() : 0;
  return '${(n ~/ 60).toString().padLeft(2, '0')}:${(n % 60).toString().padLeft(2, '0')}';
}

Uint8List _setXlsxWorksheetExtent(
  Uint8List bytes,
  int rowCount,
  int columnCount,
) {
  String columnName(int value) {
    var current = value;
    var name = '';
    while (current > 0) {
      current--;
      name = String.fromCharCode(65 + current % 26) + name;
      current ~/= 26;
    }
    return name;
  }

  final bundle = archive.ZipDecoder().decodeBytes(bytes);
  const worksheetPath = 'xl/worksheets/sheet1.xml';
  final worksheet = bundle.findFile(worksheetPath);
  if (worksheet == null)
    throw StateError('The spreadsheet worksheet is missing.');
  final xml = utf8.decode(worksheet.content as List<int>);
  final dimension = RegExp(r'<dimension ref="[^"]+"\s*/>');
  if (!dimension.hasMatch(xml)) {
    throw StateError('The spreadsheet dimensions could not be repaired.');
  }
  final lastCell = '${columnName(columnCount)}$rowCount';
  final repaired = xml.replaceFirst(
    dimension,
    '<dimension ref="A1:$lastCell"/>',
  );
  final content = Uint8List.fromList(utf8.encode(repaired));
  bundle.addFile(
    archive.ArchiveFile(worksheetPath, content.length, content)
      ..lastModTime = worksheet.lastModTime
      ..mode = worksheet.mode,
  );
  final encoded = archive.ZipEncoder().encode(bundle);
  if (encoded == null)
    throw StateError('The spreadsheet could not be encoded.');
  return Uint8List.fromList(encoded);
}

class WorkflowMachineSummary extends StatefulWidget {
  const WorkflowMachineSummary({super.key, required this.onOpen});
  final VoidCallback onOpen;
  @override
  State<WorkflowMachineSummary> createState() => _WorkflowMachineSummaryState();
}

class _WorkflowMachineSummaryState extends State<WorkflowMachineSummary> {
  late final Future<Map<String, dynamic>> _data = callFsmBackend(
    'machineDirectory',
    {},
  );
  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
    future: _data,
    builder: (context, snapshot) {
      if (!snapshot.hasData) return const SizedBox.shrink();
      final counts = workflowMap(snapshot.data!['counts']);
      final pending = counts['incomplete'] as num? ?? 0;
      return Card(
        color: pending > 0
            ? Theme.of(context).colorScheme.tertiaryContainer
            : null,
        child: ListTile(
          leading: const Icon(Icons.print_outlined),
          title: Text('Machine register · ${counts['all'] ?? 0} machines'),
          subtitle: Text(
            'RICOH ${counts['RICOH'] ?? 0} · SHARP ${counts['SHARP'] ?? 0} · Konica Minolta ${counts['KONICA_MINOLTA'] ?? 0} · Unidentified ${counts['UNIDENTIFIED'] ?? 0}\n$pending record(s) need completion or verification',
          ),
          isThreeLine: true,
          trailing: const Icon(Icons.arrow_forward),
          onTap: widget.onOpen,
        ),
      );
    },
  );
}

void workflowMessage(BuildContext context, Object error) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        error is FirebaseException ? error.message ?? error.code : '$error',
      ),
    ),
  );
}

Future<Map<String, String>?> workflowForm(
  BuildContext context,
  String title,
  Map<String, String> initial, {
  Set<String> multiline = const {},
  Set<String> dates = const {},
  Set<String> numeric = const {},
  Map<String, List<String>> choices = const {},
}) async {
  final controllers = initial.map(
    (key, value) => MapEntry(key, TextEditingController(text: value)),
  );
  final result = await showDialog<Map<String, String>>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: controllers.entries
                .map(
                  (e) => Padding(
                    padding: const EdgeInsets.only(bottom: 18),
                    child: choices.containsKey(e.key)
                        ? DropdownButtonFormField<String>(
                            initialValue: choices[e.key]!.contains(e.value.text)
                                ? e.value.text
                                : choices[e.key]!.first,
                            decoration: InputDecoration(labelText: e.key),
                            items: choices[e.key]!
                                .map(
                                  (v) => DropdownMenuItem(
                                    value: v,
                                    child: Text(v),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) => e.value.text = v ?? '',
                          )
                        : TextField(
                            controller: e.value,
                            readOnly: dates.contains(e.key),
                            keyboardType: numeric.contains(e.key)
                                ? const TextInputType.numberWithOptions(
                                    decimal: true,
                                  )
                                : null,
                            onTap: dates.contains(e.key)
                                ? () async {
                                    final d = await showDatePicker(
                                      context: ctx,
                                      initialDate:
                                          DateTime.tryParse(e.value.text) ??
                                          DateTime.now(),
                                      firstDate: DateTime(1990),
                                      lastDate: DateTime(2100),
                                    );
                                    if (d != null)
                                      e.value.text =
                                          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
                                  }
                                : null,
                            minLines: multiline.contains(e.key) ? 3 : 1,
                            maxLines: multiline.contains(e.key) ? 5 : 1,
                            decoration: InputDecoration(
                              labelText: e.key,
                              alignLabelWithHint: true,
                              suffixIcon: dates.contains(e.key)
                                  ? const Icon(Icons.calendar_month_outlined)
                                  : null,
                            ),
                          ),
                  ),
                )
                .toList(),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            ctx,
            controllers.map((k, v) => MapEntry(k, v.text.trim())),
          ),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  // Dialog controllers are disposed after its closing animation has finished.
  Future<void>.delayed(const Duration(milliseconds: 400), () {
    for (final c in controllers.values) {
      c.dispose();
    }
  });
  return result;
}

class WorkflowFuture extends StatelessWidget {
  const WorkflowFuture({
    super.key,
    required this.future,
    required this.builder,
    required this.retry,
  });
  final Future<Map<String, dynamic>> future;
  final Widget Function(Map<String, dynamic>) builder;
  final VoidCallback retry;
  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
    future: future,
    builder: (context, snapshot) {
      if (snapshot.hasError)
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_off_outlined, size: 40),
                const SizedBox(height: 16),
                Text(
                  snapshot.error is FirebaseException
                      ? (snapshot.error as FirebaseException).message ??
                            'Could not load records.'
                      : 'Could not load records.',
                ),
                const SizedBox(height: 16),
                OutlinedButton(onPressed: retry, child: const Text('Retry')),
              ],
            ),
          ),
        );
      if (!snapshot.hasData)
        return const Center(child: CircularProgressIndicator());
      return builder(snapshot.data!);
    },
  );
}

class MachineLifecyclePage extends StatefulWidget {
  const MachineLifecyclePage({super.key, this.administrator = true});
  final bool administrator;
  @override
  State<MachineLifecyclePage> createState() => _MachineLifecyclePageState();
}

class _MachineLifecyclePageState extends State<MachineLifecyclePage> {
  final _search = TextEditingController();
  String _brand = '', _mode = '';
  bool _incomplete = false, _showTrash = false;
  final Set<String> _busyOrganizations = {};
  List<Map<String, dynamic>> _organizations = [];
  int _offset = 0;
  late Future<Map<String, dynamic>> _data;
  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _reload() => setState(() {
    _data = callFsmBackend('machineDirectory', {
      'brand': _brand,
      'serviceMode': _mode,
      'incomplete': _incomplete,
      'includeDeleted': _showTrash,
      'search': _search.text,
      'offset': _offset,
      'pageSize': 100,
    });
  });

  List<Map<String, dynamic>> _visibleOrganizationMachines(
    Map<String, dynamic> organization,
  ) {
    final search = _search.text.trim().toLowerCase();
    return workflowRows(organization['machines']).where((machine) {
      final brand = _machineBrandKey(
        machine['brand'] ?? machine['manufacturer'],
      );
      final needsReview =
          machine['needsReview'] == true ||
          const {'incomplete', 'pending_verification', 'pending'}.contains(
            '${machine['verificationStatus'] ?? ''}'.toLowerCase(),
          );
      return (_brand.isEmpty || brand == _brand) &&
          (_mode.isEmpty || machine['serviceMode'] == _mode) &&
          (!_incomplete || needsReview) &&
          (search.isEmpty ||
              [
                machine['customerName'],
                machine['organizationName'],
                machine['model'],
                machine['serialNumber'],
                machine['location'],
                machine['contactName'],
                machine['contactPhone'],
              ].any((value) => '$value'.toLowerCase().contains(search)));
    }).toList();
  }

  String _machineBrandKey(Object? value) {
    final normalized = '$value'.trim().toUpperCase().replaceAll(
      RegExp(r'[ _-]+'),
      ' ',
    );
    if (normalized.contains('RICOH')) return 'RICOH';
    if (normalized.contains('SHARP')) return 'SHARP';
    if (normalized.contains('KONICA') || normalized.contains('MINOLTA')) {
      return 'KONICA_MINOLTA';
    }
    return 'UNIDENTIFIED';
  }

  Future<void> _setMachineAmc(
    Map<String, dynamic> machine,
    bool enabled,
  ) async {
    try {
      await callFsmBackend('machineUpsert', {
        'machine': {
          'id': machine['id'],
          'serviceMode': enabled ? 'amc' : 'on_call',
        },
      });
      _reload();
    } catch (error) {
      if (mounted) workflowMessage(context, error);
    }
  }

  Future<void> _setOrganizationAmc(
    String key,
    Map<String, dynamic> organization,
    bool enabled,
  ) async {
    setState(() => _busyOrganizations.add(key));
    try {
      await callFsmBackend('machineOrganizationAmc', {
        'customerId': organization['customerId'] ?? organization['id'],
        'organizationName': organization['name'],
        'enabled': enabled,
      });
      _reload();
    } catch (error) {
      if (mounted) workflowMessage(context, error);
    } finally {
      if (mounted) setState(() => _busyOrganizations.remove(key));
    }
  }

  Future<void> _trashMachine(
    Map<String, dynamic> machine, {
    bool restore = false,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(restore ? 'Restore machine?' : 'Move machine to Deleted?'),
        content: Text(
          restore ? 'This machine will return to the main machine records.' : 'The machine and its service history will be retained in Deleted for one month. You can restore it during that period.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(restore ? 'Restore' : 'Move to Deleted'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await callFsmBackend('machineTrashSet', {
        'machineId': machine['id'],
        'restore': restore,
      });
      _reload();
    } catch (error) {
      if (mounted) workflowMessage(context, error);
    }
  }

  Future<void> _edit([Map<String, dynamic>? machine]) async {
    final m = machine ?? {};
    final organizationNames =
        _organizations
            .map((organization) => '${organization['name'] ?? ''}')
            .where((name) => name.trim().isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final currentOrganization =
        '${m['customerName'] ?? m['organizationName'] ?? ''}';
    final organizationChoices = [
      ...organizationNames,
      'Create new organization',
    ];
    final isExistingOrganization = organizationNames.contains(
      currentOrganization,
    );
    final form = await workflowForm(
      context,
      machine == null ? 'Register machine' : 'Edit machine',
      {
        'Organization': machine == null || !isExistingOrganization
            ? 'Create new organization'
            : currentOrganization,
        'New organization name': machine == null || !isExistingOrganization
            ? currentOrganization
            : '',
        'Manufacturer': m['brand'] == 'KONICA_MINOLTA'
            ? 'KONICA MINOLTA'
            : m['brand'] == 'RICOH' || m['brand'] == 'SHARP'
            ? '${m['brand']}'
            : 'Unidentified',
        'Model': '${m['model'] ?? ''}',
        'Serial number': '${m['serialNumber'] ?? ''}',
        'Branch': '${m['branch'] ?? ''}',
        'Site address': '${m['siteAddress'] ?? ''}',
        'Location': '${m['location'] ?? ''}',
        'Contact name': '${m['contactName'] ?? ''}',
        'Contact phone': '${m['contactPhone'] ?? ''}',
        'Contact email': '${m['contactEmail'] ?? ''}',
        'Service agreement': m['serviceMode'] == 'amc' ? 'AMC' : 'On call',
        'Remarks': '${m['remarks'] ?? ''}',
        ...{
          for (final field in [
            'category',
            'machineType',
            'colourMode',
            'assetId',
            'firmwareVersion',
            'department',
            'city',
            'state',
            'postalCode',
            'billingAddress',
            'ownershipType',
            'purchaseOrRental',
            'installationDate',
            'lastServiceDate',
            'lastServiceMeterReading',
            'warrantyStartDate',
            'warrantyEndDate',
            'amcStartDate',
            'amcEndDate',
            'contractType',
            'contractNumber',
            'contractStatus',
            'billingCycle',
            'perPageBwRate',
            'perPageColourRate',
            'assignedEngineerUsername',
            'installationEngineerUsername',
            'firstServiceDate',
            'lastServiceDate',
            'lastServiceMeterReading',
            'nextServiceDate',
            'nextCounterDueDate',
          ])
            counterLabel(field): '${m[field] ?? ''}',
        },
        if (machine != null) 'Reason for change': '',
      },
      multiline: {'Remarks', 'Site address', 'billing Address'},
      dates: {
        for (final field in [
          'installationDate',
          'warrantyStartDate',
          'warrantyEndDate',
          'amcStartDate',
          'amcEndDate',
          'nextServiceDate',
          'nextCounterDueDate',
        ])
          counterLabel(field),
      },
      numeric: {
        counterLabel('perPageBwRate'),
        counterLabel('perPageColourRate'),
        counterLabel('lastServiceMeterReading'),
      },
      choices: {
        'Organization': organizationChoices.isEmpty
            ? ['Create new organization']
            : organizationChoices,
        'Manufacturer': ['Unidentified', 'RICOH', 'SHARP', 'KONICA MINOLTA'],
        'Service agreement': ['On call', 'AMC'],
      },
    );
    if (form == null || !mounted) return;
    final selectedOrganization =
        form['Organization'] == 'Create new organization'
        ? (form['New organization name'] ?? '').trim()
        : form['Organization']!.trim();
    if (selectedOrganization.isEmpty) {
      workflowMessage(context, 'Enter an organization name.');
      return;
    }
    final selectedOrganizationData = _organizations
        .cast<Map<String, dynamic>?>()
        .firstWhere(
          (organization) => organization?['name'] == selectedOrganization,
          orElse: () => null,
        );
    try {
      final saved = await callFsmBackend('machineUpsert', {
        'machine': {
          'id': m['id'],
          'customerName': selectedOrganization,
          'organizationName': selectedOrganization,
          if (selectedOrganizationData?['id'] != null)
            'customerId': selectedOrganizationData!['id'],
          'brand': form['Manufacturer'] == 'Unidentified'
              ? 'UNIDENTIFIED'
              : form['Manufacturer'] == 'KONICA MINOLTA'
              ? 'KONICA_MINOLTA'
              : form['Manufacturer'],
          'model': form['Model'],
          'serialNumber': form['Serial number'],
          'branch': form['Branch'],
          'siteAddress': form['Site address'],
          'location': form['Location'],
          'contactName': form['Contact name'],
          'contactPhone': form['Contact phone'],
          'contactEmail': form['Contact email'],
          'serviceMode': form['Service agreement'] == 'AMC' ? 'amc' : 'on_call',
          'remarks': form['Remarks'],
          if (machine != null &&
              (form['Reason for change'] ?? '').trim().isNotEmpty) ...{
            'confirmVerifiedChange': true,
            'reason': form['Reason for change'],
          },
          for (final field in [
            'category',
            'machineType',
            'colourMode',
            'assetId',
            'firmwareVersion',
            'department',
            'city',
            'state',
            'postalCode',
            'billingAddress',
            'ownershipType',
            'purchaseOrRental',
            'installationDate',
            'warrantyStartDate',
            'warrantyEndDate',
            'amcStartDate',
            'amcEndDate',
            'contractType',
            'contractNumber',
            'contractStatus',
            'billingCycle',
            'perPageBwRate',
            'perPageColourRate',
            'assignedEngineerUsername',
            'installationEngineerUsername',
            'nextServiceDate',
            'nextCounterDueDate',
          ])
            field: form[counterLabel(field)],
        },
      });
      if (mounted && machine != null && saved['machineId'] != machine['id']) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Serial number already exists. The duplicate unidentified record was moved to Deleted.',
            ),
          ),
        );
      }
      if (mounted) _reload();
    } catch (e) {
      if (mounted) workflowMessage(context, e);
    }
  }

  Future<void> _export(List<Map<String, dynamic>> rows, String format) async {
    final table = <List<String>>[
      [
        'Organization',
        'Brand',
        'Model',
        'Serial number',
        'Location',
        'Service mode',
        'Verification',
        'Last counter at',
      ],
      ...rows.map(
        (r) => [
          '${r['customerName'] ?? ''}',
          '${r['machineMake'] ?? r['brand'] ?? 'UNIDENTIFIED'}',
          '${r['model'] ?? ''}',
          '${r['serialNumber'] ?? ''}',
          '${r['location'] ?? ''}',
          '${r['serviceMode'] ?? ''}',
          '${r['verificationStatus'] ?? ''}',
          workflowTime(r['lastCounterObservedAt']),
        ],
      ),
    ];
    try {
      if (format == 'pdf') {
        final pdf = pw.Document();
        pdf.addPage(
          pw.MultiPage(
            pageFormat: PdfPageFormat.a4.landscape,
            margin: const pw.EdgeInsets.all(24),
            build: (_) => [
              pw.Text(
                'Ech El Bee - Machine register',
                style: pw.TextStyle(fontSize: 20),
              ),
              pw.SizedBox(height: 16),
              pw.TableHelper.fromTextArray(
                data: table
                    .map(
                      (row) => row
                          .map((value) => value.replaceAll('—', '-'))
                          .toList(),
                    )
                    .toList(),
                cellStyle: const pw.TextStyle(fontSize: 9),
                headerStyle: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                ),
                cellPadding: const pw.EdgeInsets.all(5),
                columnWidths: const {
                  0: pw.FlexColumnWidth(2.7),
                  1: pw.FlexColumnWidth(.9),
                  2: pw.FlexColumnWidth(1.2),
                  3: pw.FlexColumnWidth(1.6),
                  4: pw.FlexColumnWidth(1.4),
                  5: pw.FlexColumnWidth(1.1),
                  6: pw.FlexColumnWidth(1.8),
                  7: pw.FlexColumnWidth(1.5),
                },
              ),
            ],
          ),
        );
        if (mounted)
          await saveAndOfferPdf(
            context,
            name: 'EchElBee_Machine_Register',
            bytes: await pdf.save(),
          );
        return;
      }
      Uint8List bytes;
      if (format == 'xlsx') {
        final book = Excel.createExcel();
        book.rename('Sheet1', 'Machines');
        final sheet = book['Machines'];
        for (final row in table) {
          sheet.appendRow(row.map((v) => TextCellValue(v)).toList());
        }
        bytes = _setXlsxWorksheetExtent(
          Uint8List.fromList(book.encode()!),
          table.length,
          table.first.length,
        );
      } else {
        bytes = Uint8List.fromList(
          utf8.encode(
            table
                .map(
                  (row) => row
                      .map(
                        (v) =>
                            '"${(RegExp(r'^[=+@-]').hasMatch(v) ? "'$v" : v).replaceAll('"', '""')}"',
                      )
                      .join(','),
                )
                .join('\r\n'),
          ),
        );
      }
      await FileSaver.instance.saveToDownloads(
        name: 'EchElBee_Machine_Register',
        bytes: bytes,
        fileExtension: format,
        mimeType: MimeType.other,
      );
    } catch (e) {
      if (mounted) workflowMessage(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Machine lifecycle'),
      actions: [
        if (widget.administrator)
          IconButton(
            tooltip: 'Import machines',
            icon: const Icon(Icons.upload_file),
            onPressed: () async {
              await importMachineSpreadsheet(context);
              if (mounted) _reload();
            },
          ),
        IconButton(onPressed: _reload, icon: const Icon(Icons.refresh)),
        PopupMenuButton<String>(
          onSelected: (v) async {
            try {
              final all = <Map<String, dynamic>>[];
              var cursor = 0;
              while (true) {
                final page = await callFsmBackend('machineDirectory', {
                  'brand': _brand,
                  'serviceMode': _mode,
                  'incomplete': _incomplete,
                  'search': _search.text,
                  'offset': cursor,
                  'pageSize': 500,
                });
                all.addAll(workflowRows(page['rows']));
                final next = page['nextOffset'];
                if (next is! num || next <= cursor) break;
                cursor = next.toInt();
              }
              if (mounted) await _export(all, v);
            } catch (e) {
              if (mounted) workflowMessage(context, e);
            }
          },
          itemBuilder: (_) => ['csv', 'xlsx', 'pdf']
              .map(
                (v) => PopupMenuItem(
                  value: v,
                  child: Text('Export ${v.toUpperCase()}'),
                ),
              )
              .toList(),
        ),
      ],
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: () => Navigator.of(context)
          .push(
            MaterialPageRoute<void>(
              builder: (_) => const CounterCollectionPage(),
            ),
          )
          .then((_) {
            if (mounted) _reload();
          }),
      icon: const Icon(Icons.document_scanner_outlined),
      label: const Text('Collect counter'),
    ),
    body: WorkflowFuture(
      future: _data,
      retry: _reload,
      builder: (data) {
        final counts = workflowMap(data['counts']);
        final rows = workflowRows(data['rows']);
        _organizations = workflowRows(data['organizations']);
        final organizations = _organizations;
        final showMachineResults =
            _brand.isNotEmpty ||
            _mode.isNotEmpty ||
            _incomplete ||
            _showTrash ||
            _search.text.trim().isNotEmpty;
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 96),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final brand in [
                  '',
                  'RICOH',
                  'SHARP',
                  'KONICA_MINOLTA',
                  'UNIDENTIFIED',
                ])
                  ChoiceChip(
                    selected: _brand == brand,
                    label: Text(
                      '${brand.isEmpty
                          ? 'All machines'
                          : brand == 'UNIDENTIFIED'
                          ? 'Unidentified'
                          : brand == 'KONICA_MINOLTA'
                          ? 'Konica Minolta'
                          : brand} · ${counts[brand.isEmpty ? 'all' : brand] ?? 0}',
                    ),
                    onSelected: (_) {
                      _offset = 0;
                      _brand = brand;
                      _reload();
                    },
                  ),
                FilterChip(
                  selected: _incomplete,
                  label: Text('Needs review · ${counts['incomplete'] ?? 0}'),
                  onSelected: (v) {
                    _offset = 0;
                    _incomplete = v;
                    _reload();
                  },
                ),
                if (widget.administrator)
                  FilterChip(
                    selected: _showTrash,
                    avatar: const Icon(Icons.delete_outline),
                    label: Text('Deleted · ${counts['deleted'] ?? 0}'),
                    onSelected: (value) {
                      _offset = 0;
                      _showTrash = value;
                      _reload();
                    },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _search,
                    onSubmitted: (_) => _reload(),
                    decoration: InputDecoration(
                      hintText:
                          'Organization, serial, model, location or contact',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: IconButton(
                        onPressed: _reload,
                        icon: const Icon(Icons.arrow_forward),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: () => _edit(),
                  icon: const Icon(Icons.add),
                  tooltip: 'Register machine',
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                for (final mode in ['', 'amc', 'on_call'])
                  ChoiceChip(
                    label: Text(
                      mode.isEmpty
                          ? 'All contracts'
                          : mode == 'amc'
                          ? 'AMC'
                          : 'On call',
                    ),
                    selected: _mode == mode,
                    onSelected: (_) {
                      _offset = 0;
                      _mode = mode;
                      _reload();
                    },
                  ),
              ],
            ),
            if (widget.administrator &&
                !showMachineResults &&
                !_showTrash &&
                organizations.isNotEmpty) ...[
              const SizedBox(height: 10),
              ...organizations.map((organization) {
                final total = (organization['machineCount'] as num? ?? 0)
                    .toInt();
                final amcCount = (organization['amcCount'] as num? ?? 0)
                    .toInt();
                final allAmc = total > 0 && amcCount == total;
                final org = <String, dynamic>{
                  'id': organization['customerId'] ?? organization['id'],
                  'customerId':
                      organization['customerId'] ?? organization['id'],
                  'name': organization['name'],
                };
                final key = '${org['customerId'] ?? organization['name']}';
                final organizationMachines = _visibleOrganizationMachines(
                  organization,
                );
                return Card(
                  child: ExpansionTile(
                    leading: const Icon(Icons.apartment_outlined),
                    title: Text('${organization['name']}'),
                    childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    children: [
                      SwitchListTile.adaptive(
                        title: const Text(
                          'Apply AMC to the whole organization',
                        ),
                        subtitle: Text(
                          '$amcCount of $total machines covered${amcCount > 0 && amcCount < total ? ' · Mixed coverage' : ''}',
                        ),
                        value: allAmc,
                        onChanged: _busyOrganizations.contains(key)
                            ? null
                            : (enabled) =>
                                  _setOrganizationAmc(key, org, enabled),
                      ),
                      const Divider(),
                      for (final machine in organizationMachines)
                        ListTile(
                          title: Text(
                            '${machine['model'] ?? machine['machineMake'] ?? 'Machine'} · ${machine['serialNumber'] ?? 'Serial not recorded'}',
                          ),
                          subtitle: Text(
                            '${machine['location'] ?? machine['siteAddress'] ?? 'Location not recorded'} · ${machine['serviceMode'] == 'amc' ? 'AMC' : 'On call'}\nLast service: ${machine['lastServiceDate'] ?? '—'} · counter: ${machine['lastServiceMeterReading'] ?? '—'}',
                          ),
                          isThreeLine: true,
                          trailing: Wrap(
                            spacing: 0,
                            children: [
                              Switch.adaptive(
                                value: machine['serviceMode'] == 'amc',
                                onChanged: (enabled) =>
                                    _setMachineAmc(machine, enabled),
                              ),
                              IconButton(
                                tooltip: 'Edit machine',
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () => _edit(machine),
                              ),
                              IconButton(
                                tooltip: 'Move machine to Deleted',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => _trashMachine(machine),
                              ),
                            ],
                          ),
                        ),
                      if (organizationMachines.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('No machines match the current filters.'),
                        ),
                    ],
                  ),
                );
              }),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Text('${data['total'] ?? rows.length} matching machine(s)'),
                if (_offset > 0)
                  OutlinedButton(
                    onPressed: () {
                      _offset = (_offset - 100).clamp(0, 10000000);
                      _reload();
                    },
                    child: const Text('Previous page'),
                  ),
                if (data['nextOffset'] is num)
                  OutlinedButton(
                    onPressed: () {
                      _offset = (data['nextOffset'] as num).toInt();
                      _reload();
                    },
                    child: const Text('Next page'),
                  ),
                if (widget.administrator)
                  OutlinedButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => const MachineInsightsPage(),
                      ),
                    ),
                    icon: const Icon(Icons.bar_chart),
                    label: const Text('Usage & trends'),
                  ),
                if (widget.administrator)
                  OutlinedButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => const MachineReviewQueuePage(),
                      ),
                    ),
                    icon: const Icon(Icons.rule_folder_outlined),
                    label: const Text('Verification queue'),
                  ),
              ],
            ),
            if (widget.administrator &&
                showMachineResults &&
                rows.isEmpty)
              const Padding(
                padding: EdgeInsets.all(40),
                child: Text('No machines match the selected filters.'),
              ),
            if (widget.administrator &&
                !showMachineResults &&
                !_showTrash &&
                organizations.isEmpty)
              const Padding(
                padding: EdgeInsets.all(40),
                child: Text('No machines match this view.'),
              ),
            if ((!widget.administrator || _showTrash) && rows.isEmpty)
              const Padding(
                padding: EdgeInsets.all(40),
                child: Text(
                  'No machines match this view. Register a machine or collect a counter photo.',
                ),
              ),
            if (!widget.administrator || _showTrash || showMachineResults)
              ...rows.map(
                (m) => Card(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ListTile(
                        contentPadding: const EdgeInsets.all(16),
                        leading: CircleAvatar(
                          child: Icon(
                            m['brand'] == 'UNIDENTIFIED'
                                ? Icons.help_outline
                                : Icons.print_outlined,
                          ),
                        ),
                        title: Text(
                          '${m['customerName'] ?? 'Organization not recorded'} · ${m['model'] ?? m['machineMake'] ?? 'Machine name pending'}',
                        ),
                        subtitle: Text(
                          '${m['machineMake'] ?? machineBrandLabel(m['brand'])} · Serial ${m['serialNumber'] ?? 'pending'}\n${m['location'] ?? m['siteAddress'] ?? ''}\n${m['verificationStatus'] ?? 'Needs verification'} · ${m['serviceMode'] == 'amc' ? 'AMC' : 'On call'}\nLast service: ${m['lastServiceDate'] ?? '—'} · meter ${m['lastServiceMeterReading'] ?? '—'} · verified counter: ${workflowTime(m['lastCounterObservedAt'])}',
                        ),
                        isThreeLine: true,
                        trailing: widget.administrator && _showTrash
                            ? IconButton(
                                tooltip: 'Restore machine',
                                icon: const Icon(Icons.restore),
                                onPressed: () =>
                                    _trashMachine(m, restore: true),
                              )
                            : widget.administrator
                            ? PopupMenuButton<String>(
                                onSelected: (action) {
                                  if (action == 'edit') _edit(m);
                                  if (action == 'delete') _trashMachine(m);
                                  if (action == 'restore')
                                    _trashMachine(m, restore: true);
                                },
                                itemBuilder: (_) => _showTrash
                                    ? const [
                                        PopupMenuItem(
                                          value: 'restore',
                                          child: Text('Restore'),
                                        ),
                                      ]
                                    : const [
                                        PopupMenuItem(
                                          value: 'edit',
                                          child: Text('Edit machine'),
                                        ),
                                        PopupMenuItem(
                                          value: 'delete',
                                          child: Text('Move to Deleted'),
                                        ),
                                      ],
                              )
                            : const Icon(Icons.chevron_right),
                        onTap: () =>
                            Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                builder: (_) => MachineLifecycleDetail(
                                  machineId: '${m['id']}',
                                  administrator: widget.administrator,
                                ),
                              ),
                            ).then((_) {
                              if (mounted) _reload();
                            }),
                      ),
                      if (widget.administrator && !_showTrash)
                        SwitchListTile.adaptive(
                          dense: true,
                          secondary: const Icon(
                            Icons.assignment_turned_in_outlined,
                          ),
                          title: const Text('AMC for this machine'),
                          subtitle: Text(
                            m['serviceMode'] == 'amc'
                                ? 'Covered under AMC'
                                : 'On-call service',
                          ),
                          value: m['serviceMode'] == 'amc',
                          onChanged: (enabled) => _setMachineAmc(m, enabled),
                        ),
                      if (widget.administrator && _showTrash)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.schedule_outlined),
                          title: Text(
                            'Permanently deleted after ${m['purgeAfter'] ?? 'one month'} unless restored',
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
}

class MachineLifecycleDetail extends StatefulWidget {
  const MachineLifecycleDetail({
    super.key,
    required this.machineId,
    required this.administrator,
  });
  final String machineId;
  final bool administrator;
  @override
  State<MachineLifecycleDetail> createState() => _MachineLifecycleDetailState();
}

class _MachineLifecycleDetailState extends State<MachineLifecycleDetail> {
  late Future<Map<String, dynamic>> _data;
  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() => setState(() {
    _data = callFsmBackend('machineDetails', {'machineId': widget.machineId});
  });

  Future<void> _setPrimaryContact(String contactId) async {
    try {
      await callFsmBackend('machineUpsert', {
        'machine': {'id': widget.machineId, 'primaryContactId': contactId},
      });
      if (mounted) _reload();
    } catch (error) {
      if (mounted) workflowMessage(context, error);
    }
  }

  Future<void> _activity() async {
    final types = [
      'preventive_maintenance',
      'fault_reported',
      'part_replaced',
      'consumable_replaced',
      if (widget.administrator) ...[
        'relocated',
        'contract_updated',
        'customer_reassigned',
        'deactivated',
        'reactivated',
        'decommissioned',
      ],
    ];
    final choice = await workflowForm(
      context,
      'Record machine activity',
      {'Activity': types.first},
      choices: {'Activity': types},
    );
    if (choice == null || !mounted) return;
    final type = choice['Activity']!;
    final fields = <String, String>{
      'Reason / work performed': '',
      if (type == 'part_replaced' || type == 'consumable_replaced') ...{
        'Part name': '',
        'Part number': '',
        'Quantity': '1',
        'Meter reading': '',
      },
      if (type == 'fault_reported') ...{
        'Error code': '',
        'Fault description': '',
      },
      if (type == 'preventive_maintenance') ...{
        'Meter reading': '',
        'Next service date': '',
      },
      if (type == 'relocated') ...{'Location': '', 'Site address': ''},
      if (type == 'contract_updated') ...{
        'Contract number': '',
        'Service mode': 'on_call',
        'AMC start date': '',
        'AMC end date': '',
      },
      if (type == 'customer_reassigned') 'Registered customer ID': '',
    };
    final f = await workflowForm(
      context,
      '${type.replaceAll('_', ' ')}',
      fields,
      multiline: {
        'Reason / work performed',
        'Fault description',
        'Site address',
      },
      dates: {'Next service date', 'AMC start date', 'AMC end date'},
      numeric: {'Quantity', 'Meter reading'},
      choices: {
        if (type == 'contract_updated') 'Service mode': ['on_call', 'amc'],
      },
    );
    if (f == null) return;
    try {
      await callFsmBackend('machineLifecycleEvent', {
        'machineId': widget.machineId,
        'idempotencyKey': 'activity_${DateTime.now().microsecondsSinceEpoch}',
        'type': type,
        'reason': f['Reason / work performed'],
        'details': {
          for (final key in fields.keys.where(
            (k) => k != 'Reason / work performed',
          ))
            const {
              'Part name': 'partName',
              'Part number': 'partNumber',
              'Quantity': 'quantity',
              'Meter reading': 'meterReading',
              'Error code': 'errorCode',
              'Fault description': 'fault',
              'Next service date': 'nextServiceDate',
              'Location': 'location',
              'Site address': 'siteAddress',
              'Contract number': 'contractNumber',
              'Service mode': 'serviceMode',
              'AMC start date': 'amcStartDate',
              'AMC end date': 'amcEndDate',
              'Registered customer ID': 'customerId',
            }[key]!: f[key],
        },
      });
      if (mounted) _reload();
    } catch (e) {
      if (mounted) workflowMessage(context, e);
    }
  }

  Future<void> _selectOtherMachine({Map<String, dynamic>? reading}) async {
    try {
      final result = await callFsmBackend('machineDirectory', {
        'pageSize': 500,
      });
      final labels = <String, String>{
        for (final m in workflowRows(
          result['rows'],
        ).where((r) => r['id'] != widget.machineId))
          '${m['machineMake'] ?? m['brand']} · ${m['serialNumber'] ?? 'Serial pending'} · ${m['model'] ?? ''} · ${m['customerName'] ?? ''} (${m['id']})':
              '${m['id']}',
      };
      if (!mounted) return;
      if (labels.isEmpty) {
        workflowMessage(context, 'Register the destination machine first.');
        return;
      }
      final f = await workflowForm(
        context,
        reading == null
            ? 'Merge machine histories'
            : 'Reassign pending counter',
        {'Destination': labels.keys.first, 'Reason': ''},
        choices: {'Destination': labels.keys.toList()},
        multiline: {'Reason'},
      );
      if (f == null) return;
      await callFsmBackend(
        reading == null ? 'machineMerge' : 'counterReassign',
        reading == null
            ? {
                'sourceId': widget.machineId,
                'targetId': labels[f['Destination']],
                'reason': f['Reason'],
              }
            : {
                'machineId': widget.machineId,
                'counterId': reading['id'],
                'targetMachineId': labels[f['Destination']],
                'reason': f['Reason'],
              },
      );
      if (mounted) {
        workflowMessage(
          context,
          reading == null
              ? 'Histories merged; original records retained.'
              : 'Reading reassigned for verification.',
        );
        _reload();
      }
    } catch (e) {
      if (mounted) workflowMessage(context, e);
    }
  }

  Future<void> _review(Map<String, dynamic> reading, String decision) async {
    final result = await workflowForm(
      context,
      decision == 'verified' ? 'Verify counter reading' : 'Reject reading',
      {
        'Reason': '',
        if (decision == 'verified') 'Counter reset or replacement': 'No',
      },
      multiline: {'Reason'},
      choices: {
        if (decision == 'verified')
          'Counter reset or replacement': ['No', 'Yes — start a new epoch'],
      },
    );
    if (result == null) return;
    final warnings =
        reading['warnings'] is List && (reading['warnings'] as List).isNotEmpty;
    if (warnings && decision == 'verified' && mounted) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Acknowledge counter warnings'),
          content: Text(
            '${(reading['warnings'] as List).join('\n')}\n\nVerify only after checking the photo and previous reading.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Acknowledge and verify'),
            ),
          ],
        ),
      );
      if (yes != true) return;
    }
    try {
      await callFsmBackend('counterReview', {
        'machineId': widget.machineId,
        'counterId': reading['id'],
        'decision': decision,
        'reason': result['Reason'],
        'acknowledgeAnomalies': warnings,
        'newEpoch':
            result['Counter reset or replacement'] == 'Yes — start a new epoch',
      });
      if (mounted) _reload();
    } catch (e) {
      if (mounted) workflowMessage(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Machine record'),
      actions: [
        IconButton(onPressed: _reload, icon: const Icon(Icons.refresh)),
      ],
    ),
    body: WorkflowFuture(
      future: _data,
      retry: _reload,
      builder: (data) {
        final m = workflowMap(data['machine']);
        final counters = workflowRows(data['counters']);
        final contacts = workflowRows(m['contactPersons']);
        if (contacts.isEmpty &&
            ('${m['contactName'] ?? ''}'.isNotEmpty ||
                '${m['contactPhone'] ?? ''}'.isNotEmpty)) {
          contacts.add({
            'name': m['contactName'],
            'phone': m['contactPhone'] ?? '',
            'email': m['contactEmail'] ?? '',
          });
        }
        for (final person in contacts) {
          person['id'] ??=
              '${'${person['phone'] ?? ''}'.replaceAll(RegExp(r'\D'), '')}|${'${person['name'] ?? ''}'.trim().toLowerCase()}';
        }
        final contactIds = contacts.map((person) => '${person['id']}').toSet();
        final selectedPrimaryContact =
            contactIds.contains('${m['primaryContactId'] ?? ''}')
            ? '${m['primaryContactId']}'
            : '';
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              '${m['machineMake'] ?? machineBrandLabel(m['brand'])} ${m['model'] ?? ''}',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text(
              '${m['customerName'] ?? 'Organization pending'} · ${m['serialNumber'] ?? 'Serial pending'}',
            ),
            const SizedBox(height: 16),
            if (m['needsReview'] == true)
              Card(
                color: Theme.of(context).colorScheme.tertiaryContainer,
                child: const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'This machine requires verification. Counter submissions and history remain available while missing details are reviewed.',
                  ),
                ),
              ),
            Wrap(
              spacing: 12,
              children: [
                FilledButton.icon(
                  onPressed: () =>
                      Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => CounterCollectionPage(machine: m),
                        ),
                      ).then((_) {
                        if (mounted) _reload();
                      }),
                  icon: const Icon(Icons.add_a_photo_outlined),
                  label: const Text('Add counter'),
                ),
                OutlinedButton.icon(
                  onPressed: _activity,
                  icon: const Icon(Icons.build_outlined),
                  label: const Text('Record activity'),
                ),
                if (widget.administrator)
                  TextButton(
                    onPressed: () => _selectOtherMachine(),
                    child: const Text('Merge duplicate history'),
                  ),
                if (widget.administrator)
                  OutlinedButton(
                    onPressed: () async {
                      final f = await workflowForm(context, 'Verify machine', {
                        'Model': '${m['model'] ?? ''}',
                        'Serial number': '${m['serialNumber'] ?? ''}',
                        'Brand': '${m['brand'] ?? 'UNIDENTIFIED'}',
                        'Organization': '${m['customerName'] ?? ''}',
                        'Reason': '',
                      });
                      if (f == null) return;
                      try {
                        await callFsmBackend('machineUpsert', {
                          'machine': {
                            'id': widget.machineId,
                            'model': f['Model'],
                            'serialNumber': f['Serial number'],
                            'brand': f['Brand'],
                            'customerName': f['Organization'],
                            'organizationName': f['Organization'],
                            'reason': f['Reason'],
                            'confirmVerifiedChange': true,
                          },
                        });
                        if (mounted) _reload();
                      } catch (e) {
                        if (mounted) workflowMessage(context, e);
                      }
                    },
                    child: const Text('Complete / verify details'),
                  ),
              ],
            ),
            for (final source in workflowRows(data['imports']))
              Card(
                child: ExpansionTile(
                  title: const Text('Imported source data'),
                  subtitle: Text(
                    'By @${source['importedByUsername']} · ${workflowTime(source['createdAt'])}',
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        workflowMap(
                          workflowMap(
                            source['originalInput'],
                          )['importOriginalColumns'],
                        ).entries.map((e) => '${e.key}: ${e.value}').join('\n'),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          MachineInsightsPage(machineId: widget.machineId),
                    ),
                  ),
                  icon: const Icon(Icons.bar_chart),
                  label: const Text('Verified usage'),
                ),
                if (widget.administrator &&
                    '${m['customerId'] ?? ''}'.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            Customer360Page(customerId: '${m['customerId']}'),
                      ),
                    ),
                    icon: const Icon(Icons.business_outlined),
                    label: const Text('Customer 360°'),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Text(
              'Machine details',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (widget.administrator && contacts.isNotEmpty)
              DropdownButtonFormField<String>(
                initialValue: selectedPrimaryContact,
                decoration: const InputDecoration(
                  labelText: 'Primary service contact',
                  prefixIcon: Icon(Icons.contacts_outlined),
                ),
                items: [
                  const DropdownMenuItem<String>(
                    value: '',
                    child: Text('Select primary contact'),
                  ),
                  ...contacts.map(
                    (person) => DropdownMenuItem<String>(
                      value: '${person['id']}',
                      child: Text(
                        '${'${person['name'] ?? ''}'.trim().isEmpty ? 'Contact name not recorded' : person['name']} · ${'${person['phone'] ?? ''}'.isEmpty ? 'Number not recorded' : person['phone']}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: (id) {
                  if (id != null) _setPrimaryContact(id);
                },
              )
            else if (contacts.isNotEmpty)
              ListTile(
                dense: true,
                leading: const Icon(Icons.contacts_outlined),
                title: const Text('Primary service contact'),
                subtitle: Text(
                  '${m['primaryContactName'] ?? 'Not selected'} · ${m['primaryContactPhone'] ?? ''}',
                ),
              ),
            if (contacts.isNotEmpty)
              ExpansionTile(
                leading: const Icon(Icons.groups_outlined),
                title: Text('All reported contacts · ${contacts.length}'),
                children: [
                  for (final person in contacts)
                    ListTile(
                      dense: true,
                      title: Text(
                        '${'${person['name'] ?? ''}'.trim().isEmpty ? 'Name not recorded' : person['name']}',
                      ),
                      subtitle: Text(
                        '${'${person['phone'] ?? ''}'.isEmpty ? 'Number not recorded' : person['phone']}',
                      ),
                    ),
                ],
              ),
            ...[
                  'branch',
                  'siteAddress',
                  'location',
                  'contactName',
                  'contactPhone',
                  'contactEmail',
                  'primaryContactName',
                  'primaryContactPhone',
                  'serviceMode',
                  'installationDate',
                  'lastServiceDate',
                  'lastServiceMeterReading',
                  'amcStartDate',
                  'amcEndDate',
                  'contractNumber',
                  'verificationStatus',
                  'category',
                  'machineType',
                  'colourMode',
                  'assetId',
                  'firmwareVersion',
                  'department',
                  'city',
                  'state',
                  'postalCode',
                  'billingAddress',
                  'ownershipType',
                  'purchaseOrRental',
                  'warrantyStartDate',
                  'warrantyEndDate',
                  'contractType',
                  'contractStatus',
                  'billingCycle',
                  'perPageBwRate',
                  'perPageColourRate',
                  'assignedEngineerUsername',
                  'installationEngineerUsername',
                  'nextServiceDate',
                  'nextCounterDueDate',
                ]
                .where((k) => '${m[k] ?? ''}'.isNotEmpty)
                .map(
                  (k) => ListTile(
                    dense: true,
                    title: Text(
                      k.replaceAllMapped(RegExp('[A-Z]'), (v) => ' ${v[0]}'),
                    ),
                    subtitle: Text('${m[k]}'),
                  ),
                ),
            const Divider(),
            Text(
              'Counter readings',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (workflowMap(m['lastReportedCounters']).isNotEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Latest uploaded counters · ${workflowTime(m['lastReportedCounterAt'])}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        children: workflowMap(m['lastReportedCounters']).entries
                            .map(
                              (entry) => Chip(
                                label: Text(
                                  '${counterLabel(entry.key)}: ${entry.value}',
                                ),
                              ),
                            )
                            .toList(),
                      ),
                      Text(
                        'Source: ${m['lastReportedCounterSource'] ?? 'upload'} · ${m['lastReportedCounterStatus'] ?? 'reported'}',
                      ),
                    ],
                  ),
                ),
              ),
            if (counters.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('No counter readings yet.'),
              ),
            ...counters.map(
              (r) => Card(
                child: ExpansionTile(
                  title: Text(workflowTime(r['observedAt'])),
                  subtitle: Text(
                    '${r['submittedByUsername'] ?? r['engineerName'] ?? ''} · ${r['status']}',
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            workflowMap(r['counters']).entries
                                .map(
                                  (e) => '${counterLabel(e.key)}: ${e.value}',
                                )
                                .join('\n'),
                          ),
                          if ('${r['originalText'] ?? ''}'.isNotEmpty)
                            ExpansionTile(
                              title: const Text(
                                'Original OCR text and extra fields',
                              ),
                              children: [
                                SelectableText(
                                  '${r['originalText']}\n${workflowMap(r['extendedAttributes']).entries.map((e) => '${e.key}: ${e.value}').join('\n')}',
                                ),
                              ],
                            ),
                          for (final attachment
                              in r['attachmentIds'] as List? ?? [])
                            TextButton.icon(
                              onPressed: () => openWorkflowAttachment(
                                context,
                                '$attachment',
                                machineId: widget.machineId,
                              ),
                              icon: const Icon(Icons.attachment),
                              label: const Text('View original attachment'),
                            ),
                          if ((r['warnings'] as List? ?? []).isNotEmpty)
                            Text(
                              'Review: ${(r['warnings'] as List).join(', ')}',
                            ),
                          if (widget.administrator &&
                              r['status'] == 'pending_verification')
                            Wrap(
                              spacing: 8,
                              children: [
                                FilledButton(
                                  onPressed: () => _review(r, 'verified'),
                                  child: const Text('Verify'),
                                ),
                                OutlinedButton(
                                  onPressed: () => _review(r, 'rejected'),
                                  child: const Text('Reject'),
                                ),
                                TextButton(
                                  onPressed: () =>
                                      _selectOtherMachine(reading: r),
                                  child: const Text('Wrong machine? Reassign'),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Service and parts history',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            ...workflowRows(data['service']).map(
              (r) => Card(
                child: ListTile(
                  onTap: (r['workOrderId'] ?? r['sourceWorkOrderId']) == null
                      ? null
                      : () => openMachineWorkReport(
                          context,
                          '${r['workOrderId'] ?? r['sourceWorkOrderId']}',
                        ),
                  trailing: (r['workOrderId'] ?? r['sourceWorkOrderId']) == null
                      ? const Icon(Icons.history)
                      : const Icon(Icons.picture_as_pdf_outlined),
                  title: Text(
                    '${r['serviceCallNumber'] ?? (r['sourcePage'] != null ? 'Handwritten page ${r['sourcePage']}' : r['workType'] ?? 'Service report')} · ${r['status'] ?? 'completed'}',
                  ),
                  subtitle: Text(
                    '${workflowTime(r['performedAt'] ?? r['completedAt'])}\n${r['issue'] ?? ''}\n${r['diagnosis'] ?? ''}\n${r['action'] ?? r['remarks'] ?? ''}\nMeter: ${r['meterReading'] ?? 'not recorded'} · Parts: ${r['replacementParts'] ?? r['parts'] ?? []}${r['technician'] == null ? '' : '\nEngineer: ${r['technician']}'}${r['totalCharge'] == null ? '' : '\nRecorded total: ₹${r['totalCharge']}'}${r['partsSubtotal'] == null && r['serviceCharge'] == null && r['gst'] == null ? '' : '\nCharges: parts ₹${r['partsSubtotal'] ?? 0}, service ₹${r['serviceCharge'] ?? 0}, GST ₹${r['gst'] ?? 0}'}',
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Lifecycle timeline',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            ...workflowRows(data['timeline']).map(
              (r) => ListTile(
                leading: const Icon(Icons.timeline),
                title: Text('${r['type'] ?? 'Update'}'.replaceAll('_', ' ')),
                subtitle: Text(
                  '${workflowTime(r['createdAt'])} · ${r['actorUsername'] ?? ''}\n${r['reason'] ?? r['remarks'] ?? ''}',
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class AttendanceWorkflowPage extends StatefulWidget {
  const AttendanceWorkflowPage({
    super.key,
    this.userId,
    this.administrator = false,
  });
  final String? userId;
  final bool administrator;
  @override
  State<AttendanceWorkflowPage> createState() => _AttendanceWorkflowPageState();
}

class _AttendanceWorkflowPageState extends State<AttendanceWorkflowPage> {
  DateTime _month = DateTime(
    DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30)).year,
    DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30)).month,
  );
  late Future<Map<String, dynamic>> _data;
  String get _period =>
      '${_month.year}-${_month.month.toString().padLeft(2, '0')}';
  bool _busy = false;
  String _department = '';
  final Set<String> _selectedMonths = {};
  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() => setState(() {
    _data = callFsmBackend(
      widget.userId == null && widget.administrator
          ? 'attendanceDashboard'
          : 'attendanceMonth',
      {'userId': widget.userId, 'period': _period},
    );
  });
  Future<void> _run(String action, Map<String, dynamic> input) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await callFsmBackend(action, input);
      if (mounted) {
        workflowMessage(context, 'Saved.');
        _reload();
      }
    } catch (e) {
      if (mounted) workflowMessage(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reviewDay(Map<String, dynamic> row) async {
    final decision = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text('${row['date']} · ${row['code']}'),
                subtitle: Text(
                  'In: ${workflowTime(workflowMap(row['originalCheckIn'])['eventAt'])}\nOut: ${workflowTime(workflowMap(row['originalCheckOut'])['eventAt'])}\nCheck-in location: ${workflowMap(row['originalCheckIn'])['latitude'] ?? 'Unavailable'}, ${workflowMap(row['originalCheckIn'])['longitude'] ?? 'Unavailable'}\nCheck-out location: ${workflowMap(row['originalCheckOut'])['latitude'] ?? 'Unavailable'}, ${workflowMap(row['originalCheckOut'])['longitude'] ?? 'Unavailable'}\nOfficial: ${workflowMinute(row['officialStartMinute'])}–${workflowMinute(row['officialEndMinute'])}\nLate: ${row['minutesLate']} min · Early: ${row['minutesEarly']} min\n${row['minutesWorked']} working minutes\n${row['leaveConflict'] ?? ''}',
                ),
              ),
              for (final d in [
                'approve_violation',
                'waive',
                'reject_violation',
                'approve_present',
                'approve_half_day',
                'approve_lop',
                'request_clarification',
              ])
                ListTile(
                  title: Text(d.replaceAll('_', ' ')),
                  onTap: () => Navigator.pop(ctx, d),
                ),
            ],
          ),
        ),
      ),
    );
    if (decision == null || !mounted) return;
    final f = await workflowForm(
      context,
      'Attendance decision',
      {'Reason': ''},
      multiline: {'Reason'},
    );
    if (f == null) return;
    await _run('reviewAttendanceViolation', {
      'userId': widget.userId,
      'date': row['date'],
      'decision': decision,
      'reason': f['Reason'],
    });
  }

  Future<void> _bulkDays(List<Map<String, dynamic>> rows) async {
    final selected = <String>{};
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Select attendance dates'),
          content: SizedBox(
            width: 520,
            height: 400,
            child: ListView(
              children: rows
                  .where((r) => r['active'] == true && r['future'] != true)
                  .map(
                    (r) => CheckboxListTile(
                      value: selected.contains(r['date']),
                      title: Text('${r['date']} · ${r['code']}'),
                      subtitle: Text('Late ${r['late']} · Early ${r['early']}'),
                      onChanged: (v) => set(
                        () => v == true
                            ? selected.add('${r['date']}')
                            : selected.remove('${r['date']}'),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Review selected dates'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || selected.isEmpty || !mounted) return;
    const labels = {
      'Approve recorded violation': 'approve_violation',
      'Waive timing violation': 'waive',
      'Present / regularized': 'approve_present',
      'Half day': 'approve_half_day',
      'Loss of pay': 'approve_lop',
      'Request clarification': 'request_clarification',
    };
    final f = await workflowForm(
      context,
      'Bulk attendance review',
      {'Decision': labels.keys.first, 'Reason': ''},
      choices: {'Decision': labels.keys.toList()},
      multiline: {'Reason'},
    );
    if (f == null) return;
    try {
      final result = await callFsmBackend('bulkAttendanceReview', {
        'userId': widget.userId,
        'dates': selected.toList(),
        'decision': labels[f['Decision']],
        'reason': f['Reason'],
      });
      if (mounted) {
        final results = workflowRows(result['results']);
        workflowMessage(
          context,
          '${results.where((r) => r['saved'] == true).length} dates reviewed. ${results.where((r) => r['saved'] != true).map((r) => '${r['date']}: ${r['message']}').join(' ')}',
        );
        _reload();
      }
    } catch (e) {
      if (mounted) workflowMessage(context, e);
    }
  }

  Future<void> _approveSelectedMonths(List<Map<String, dynamic>> rows) async {
    final selected = rows
        .where((r) => _selectedMonths.contains(r['userId']))
        .toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Approve ${selected.length} attendance months?'),
        content: SingleChildScrollView(
          child: Text(
            'Confirm that you reviewed the attendance for $_period for these employees:\n\n${selected.map((r) => '${r['employeeName']} (@${r['username']})').join('\n')}\n\nSuccessful approvals lock their attendance. Any unresolved review or changed record is rejected separately.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reviewed · approve & lock'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final response = await callFsmBackend('bulkApproveAttendanceMonths', {
        'period': _period,
        'employees': selected
            .map((r) => {'userId': r['userId'], 'inputHash': r['inputHash']})
            .toList(),
        'reason':
            'Administrator reviewed and approved selected monthly attendance',
      });
      if (!mounted) return;
      final results = workflowRows(response['results']);
      for (final r in results.where((r) => r['approved'] == true))
        _selectedMonths.remove('${r['userId']}');
      workflowMessage(
        context,
        '${results.where((r) => r['approved'] == true).length} approved. ${results.where((r) => r['approved'] != true).map((r) => '${selected.where((s) => s['userId'] == r['userId']).first['username']}: ${r['message']}').join(' ')}',
      );
      _reload();
    } catch (e) {
      if (mounted) workflowMessage(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _adjust() async {
    final f = await workflowForm(
      context,
      'Leave / payroll decision',
      {
        'Decision': 'Carry forward',
        'Days': '0',
        'Credit amount': '0',
        'Reason': '',
        'Employee remarks': '',
      },
      multiline: {'Reason', 'Employee remarks'},
      numeric: {'Days', 'Credit amount'},
      choices: {
        'Decision': [
          'Carry forward',
          'Approve loss of pay',
          'Waive',
          'Offset future leave',
          'Reject',
          'Approve credit',
        ],
      },
    );
    if (f == null) return;
    await _run('decidePayrollDeduction', {
      'userId': widget.userId,
      'period': _period,
      'decision': {
        'Carry forward': 'carry_forward',
        'Approve loss of pay': 'approve_lop',
        'Waive': 'waive',
        'Offset future leave': 'future_leave',
        'Reject': 'reject',
        'Approve credit': 'approve_credit',
      }[f['Decision']],
      'days': num.tryParse(f['Days'] ?? '0'),
      'amount': num.tryParse(f['Credit amount'] ?? '0'),
      'reason': f['Reason'],
      'employeeRemarks': f['Employee remarks'],
      'idempotencyKey':
          '${widget.userId}_${_period}_${DateTime.now().microsecondsSinceEpoch}',
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.administrator ? 'Attendance approval' : 'My attendance calendar',
      ),
      actions: [
        IconButton(onPressed: _reload, icon: const Icon(Icons.refresh)),
      ],
    ),
    body: Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              onPressed: () {
                _month = DateTime(_month.year, _month.month - 1);
                _reload();
              },
              icon: const Icon(Icons.chevron_left),
            ),
            Text(_period, style: Theme.of(context).textTheme.titleLarge),
            IconButton(
              onPressed: () {
                _month = DateTime(_month.year, _month.month + 1);
                _reload();
              },
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
        Expanded(
          child: WorkflowFuture(
            future: _data,
            retry: _reload,
            builder: (data) {
              if (data['rows'] is List) {
                final all = workflowRows(data['rows']);
                final departments =
                    all
                        .map((r) => '${r['department'] ?? ''}')
                        .where((d) => d.isNotEmpty)
                        .toSet()
                        .toList()
                      ..sort();
                final rows = all
                    .where(
                      (r) =>
                          _department.isEmpty || r['department'] == _department,
                    )
                    .toList();
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text(
                        'Review attendance before selecting employees. Every month is independently checked and locked; unresolved discrepancies block approval.',
                      ),
                    ),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: 260,
                          child: DropdownButtonFormField<String>(
                            initialValue: departments.contains(_department)
                                ? _department
                                : '',
                            decoration: const InputDecoration(
                              labelText: 'Department',
                            ),
                            items: [
                              const DropdownMenuItem(
                                value: '',
                                child: Text('All departments'),
                              ),
                              ...departments.map(
                                (d) =>
                                    DropdownMenuItem(value: d, child: Text(d)),
                              ),
                            ],
                            onChanged: (v) =>
                                setState(() => _department = v ?? ''),
                          ),
                        ),
                        FilledButton.icon(
                          onPressed: _busy || _selectedMonths.isEmpty
                              ? null
                              : () => _approveSelectedMonths(all),
                          icon: const Icon(Icons.lock_outline),
                          label: Text(
                            'Approve selected (${_selectedMonths.length})',
                          ),
                        ),
                      ],
                    ),
                    ...rows.map(
                      (r) => Card(
                        child: Row(
                          children: [
                            Checkbox(
                              value: _selectedMonths.contains(r['userId']),
                              onChanged:
                                  _busy ||
                                      [
                                        'attendance_locked',
                                        'payroll_finalized',
                                      ].contains(r['status'])
                                  ? null
                                  : (v) => setState(
                                      () => v == true
                                          ? _selectedMonths.add(
                                              '${r['userId']}',
                                            )
                                          : _selectedMonths.remove(
                                              '${r['userId']}',
                                            ),
                                    ),
                            ),
                            Expanded(
                              child: ListTile(
                                title: Text(
                                  '${r['employeeName']} · @${r['username']}',
                                ),
                                subtitle: Text(
                                  '${r['employeeId']} · ${r['department']}\n${r['status']} · Late ${r['lateArrivals']} · Early ${r['earlyDepartures']}\nPending reviews ${r['pendingMandatoryReviews']} · Payable ${r['payableDays']} days',
                                ),
                                isThreeLine: true,
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () =>
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute<void>(
                                        builder: (_) => AttendanceWorkflowPage(
                                          userId: '${r['userId']}',
                                          administrator: true,
                                        ),
                                      ),
                                    ).then((_) {
                                      if (mounted) _reload();
                                    }),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              }
              final approval = workflowMap(data['approval']);
              final rows = workflowRows(data['days']);
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    '${data['employeeName']} · @${data['username']}',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'Status: ${approval['status']}\nPresent ${data['presentDays']} · Absent ${data['absentDays']} · Half days ${data['halfDays']}\nLate ${data['lateArrivals']} · Early ${data['earlyDepartures']}\nCarried late arrivals ${data['lateCarryForwardCount'] ?? 0} · Threshold ${data['lateThresholdEvery'] ?? 3} · Remaining ${data['remainingBeforeLateProposal'] ?? 3}\nPending reviews ${data['pendingMandatoryReviews']} · Regularizations ${data['pendingRegularizations']}\nApproved leave deductions ${data['approvedLeaveDeductionDays']} · Proposed ${data['proposedLeaveDays']}\nPayable ${data['payableDays']} · Unpaid ${data['unpaidDays']} days\nLeave balance: ${workflowRows(data['leaveBalanceSnapshot']).map((r) => '${r['name']} ${r['closing']}').join(' · ')}',
                      ),
                    ),
                  ),
                  if (data['sourceInputsChanged'] == true)
                    Card(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text(
                          data['payrollStatus'] == 'processed' ||
                                  data['payrollStatus'] == 'paid'
                              ? 'Source records changed after finalization. The finalized record remains unchanged. Corrections require a later payroll adjustment.'
                              : 'Source records changed after approval. This calendar shows the locked snapshot. Reopen and review attendance before payroll can proceed.',
                        ),
                      ),
                    ),
                  if (widget.administrator)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (approval['locked'] != true)
                          OutlinedButton.icon(
                            onPressed: () => _bulkDays(rows),
                            icon: const Icon(Icons.checklist),
                            label: const Text('Review multiple dates'),
                          ),
                        if (approval['locked'] != true)
                          FilledButton.icon(
                            onPressed: _busy
                                ? null
                                : () => _run('approveAttendanceMonth', {
                                    'userId': widget.userId,
                                    'period': _period,
                                    'inputHash': data['inputHash'],
                                  }),
                            icon: const Icon(Icons.lock_outline),
                            label: const Text('Approve & lock month'),
                          ),
                        if (approval['locked'] == true &&
                            data['payrollStatus'] != 'paid' &&
                            data['payrollStatus'] != 'processed')
                          OutlinedButton(
                            onPressed: () async {
                              final f = await workflowForm(
                                context,
                                'Reopen attendance',
                                {'Reason': ''},
                                multiline: {'Reason'},
                              );
                              if (f != null)
                                await _run('reopenAttendanceMonth', {
                                  'userId': widget.userId,
                                  'period': _period,
                                  'reason': f['Reason'],
                                });
                            },
                            child: const Text('Reopen for correction'),
                          ),
                        OutlinedButton(
                          onPressed: approval['locked'] == true
                              ? null
                              : _adjust,
                          child: const Text('Leave / deduction decision'),
                        ),
                      ],
                    ),
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: rows
                        .map(
                          (r) => SizedBox(
                            width: 95,
                            height: 88,
                            child: Card(
                              color: r['active'] == false
                                  ? Theme.of(context)
                                        .colorScheme
                                        .surfaceContainerHighest
                                  : r['needsReview'] == true ||
                                        r['late'] == true ||
                                        r['early'] == true
                                  ? Theme.of(context)
                                        .colorScheme
                                        .tertiaryContainer
                                  : null,
                              child: InkWell(
                                onTap:
                                    r['future'] == true || r['active'] == false
                                    ? null
                                    : widget.administrator &&
                                          approval['locked'] != true
                                    ? () => _reviewDay(r)
                                    : () => showDialog<void>(
                                        context: context,
                                        builder: (ctx) => AlertDialog(
                                          title: Text(
                                            '${r['date']} · ${attendanceCalendarCode(r['code'])}',
                                          ),
                                          content: SingleChildScrollView(
                                            child: Text(
                                              'In: ${workflowTime(workflowMap(r['originalCheckIn'])['eventAt'])}\nOut: ${workflowTime(workflowMap(r['originalCheckOut'])['eventAt'])}\nOffice ${workflowMinute(r['officialStartMinute'])}–${workflowMinute(r['officialEndMinute'])}\nGrace: ${workflowMinute(r['permittedStartMinute'])} / ${workflowMinute(r['permittedEndMinute'])}\nLate ${r['minutesLate']} min · Early ${r['minutesEarly']} min\n${workflowMap(r['review'])['reason'] ?? ''}\n${r['leaveConflict'] ?? ''}',
                                            ),
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(ctx),
                                              child: const Text('Close'),
                                            ),
                                          ],
                                        ),
                                      ),
                                child: Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '${r['date']}'.substring(8),
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium,
                                      ),
                                      Text(
                                        r['future'] == true
                                            ? 'Upcoming'
                                            : r['active'] == false
                                            ? 'Outside service'
                                            : '${attendanceCalendarCode(r['code'])}${r['late'] == true ? ' · LA' : ''}${r['early'] == true ? ' · ED' : ''}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'P Present · A Absent · HD Half day · L Leave · WO Weekly off · H Holiday · LA Late · ED Early · MC Missing check-in · MO Missing checkout',
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    ),
  );
}

class EmployeeDeductionsPage extends StatefulWidget {
  const EmployeeDeductionsPage({super.key});
  @override
  State<EmployeeDeductionsPage> createState() => _EmployeeDeductionsPageState();
}

class _EmployeeDeductionsPageState extends State<EmployeeDeductionsPage> {
  late Future<Map<String, dynamic>> _data;
  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() => setState(() {
    _data = callFsmBackend('employeeDeductions', {});
  });
  Future<void> _downloadStatement(Map<String, dynamic> entry) async {
    try {
      if (!['processed', 'paid'].contains(entry['status']))
        throw StateError('Only finalized statements can be downloaded.');
      final doc = pw.Document();
      String money(Object? n) => 'INR ${((n as num?) ?? 0).toStringAsFixed(2)}';
      doc.addPage(
        pw.MultiPage(
          margin: const pw.EdgeInsets.all(32),
          build: (_) => [
            pw.Text(
              'ECH EL BEE PIXEL 2 PAPER',
              style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 8),
            pw.Text('Finalized deduction statement - ${entry['period']}'),
            pw.Text(
              '${entry['employeeName']} | @${entry['username']} | ${entry['employeeId']}',
            ),
            pw.Text('Payroll reference: ${entry['payrollReference']}'),
            pw.SizedBox(height: 16),
            pw.TableHelper.fromTextArray(
              headers: ['Gross pay', 'Deductions', 'Net pay', 'Per-day salary'],
              data: [
                [
                  money(entry['grossPay']),
                  money(entry['deductionPay']),
                  money(entry['netPay']),
                  money(entry['perDaySalary']),
                ],
              ],
              cellStyle: const pw.TextStyle(fontSize: 9),
            ),
            pw.SizedBox(height: 16),
            ...workflowRows(entry['deductions']).map(
              (d) => pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 12),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      '${d['description']} - ${money(d['amount'])}',
                      style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                    ),
                    pw.Text(
                      'Category: ${d['category']} | Days: ${d['days']} | Rate: ${money(d['rate'])}',
                    ),
                    pw.Text(
                      'Attendance dates: ${(d['dates'] as List? ?? []).join(', ')}',
                    ),
                    pw.Text(
                      'Approval reference: ${d['approvalReference'] ?? 'Salary configuration'}',
                    ),
                    pw.Text('Remarks: ${d['remarks'] ?? ''}'),
                  ],
                ),
              ),
            ),
            pw.SizedBox(height: 12),
            pw.Text('Leave balance'),
            pw.TableHelper.fromTextArray(
              headers: ['Type', 'Opening', 'Credited', 'Used', 'Closing'],
              data: workflowRows(entry['leaveBalanceSnapshot'])
                  .map(
                    (l) => [
                      l['name'],
                      l['opening'],
                      l['due'],
                      l['taken'],
                      l['closing'],
                    ],
                  )
                  .toList(),
              cellStyle: const pw.TextStyle(fontSize: 9),
            ),
            pw.SizedBox(height: 18),
            pw.Text(
              'For a clarification, open My deductions in the application and select the relevant deduction. This statement does not change the finalized payroll ledger.',
            ),
            pw.SizedBox(height: 12),
            pw.Text(
              'This is a system generated statement and does not require a signature.',
              style: const pw.TextStyle(fontSize: 9),
            ),
          ],
        ),
      );
      final bytes = await doc.save();
      if (mounted)
        await saveAndOfferPdf(
          context,
          name: 'Echelbee_Deductions_${entry['period']}',
          bytes: bytes,
        );
    } catch (e) {
      if (mounted) workflowMessage(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('My deductions'),
      actions: [
        IconButton(onPressed: _reload, icon: const Icon(Icons.refresh)),
      ],
    ),
    body: WorkflowFuture(
      future: _data,
      retry: _reload,
      builder: (data) {
        final entries = workflowRows(data['entries']);
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Only finalized payroll is displayed. Attendance warnings and proposed deductions are reviewed separately.',
            ),
            if (entries.isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Text('No finalized payroll statements yet.'),
              ),
            ...entries.map(
              (e) => Card(
                child: ExpansionTile(
                  title: Text('${e['period']} · Net ₹${e['netPay']}'),
                  subtitle: Text(
                    '${e['payrollReference'] ?? ''} · ${e['status']}',
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Gross ₹${e['grossPay']}\nTotal deductions ₹${e['deductionPay']}\nPer-day salary ₹${e['perDaySalary'] ?? '—'}\nPayable ${e['paidBasisDays']} days · Unpaid ${e['unpaidLeaveDays']} days',
                          ),
                          ...workflowRows(e['deductions']).asMap().entries.map((
                            entry,
                          ) {
                            final d = entry.value;
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                '${d['description']} · ₹${d['amount']}',
                              ),
                              subtitle: Text(
                                '${d['category']} · ${d['days']} days × ₹${d['rate']}\nDates: ${(d['dates'] as List? ?? []).join(', ')}\nApproval: ${d['approvalReference'] ?? 'Salary configuration'}\n${d['remarks'] ?? ''}',
                              ),
                              trailing: IconButton(
                                tooltip: 'Ask about this deduction',
                                icon: const Icon(Icons.help_outline),
                                onPressed: () => raisePayrollClarification(
                                  context,
                                  e,
                                  deductionIndex: entry.key,
                                ),
                              ),
                            );
                          }),
                          OutlinedButton.icon(
                            onPressed: () => _downloadStatement(e),
                            icon: const Icon(Icons.picture_as_pdf_outlined),
                            label: const Text('Download deduction statement'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () =>
                                raisePayrollClarification(context, e),
                            icon: const Icon(Icons.help_outline),
                            label: const Text('Request clarification'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

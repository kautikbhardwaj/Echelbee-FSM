import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:excel/excel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'fsm_backend.dart';

/// RFC-style delimited records, including quoted newlines and escaped quotes.
List<List<String>> readMachineCsv(String text) {
  final rows = <List<String>>[], row = <String>[];
  var field = StringBuffer(), quoted = false;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (c == '"') {
      if (quoted && i + 1 < text.length && text[i + 1] == '"') {
        field.write('"');
        i++;
      } else {
        quoted = !quoted;
      }
    } else if (c == ',' && !quoted) {
      row.add(field.toString().trim());
      field = StringBuffer();
    } else if ((c == '\n' || c == '\r') && !quoted) {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(field.toString().trim());
      if (row.any((v) => v.isNotEmpty)) rows.add(List.of(row));
      row.clear();
      field = StringBuffer();
    } else {
      field.write(c);
    }
  }
  if (quoted)
    throw const FormatException('An import cell has an unclosed quote.');
  row.add(field.toString().trim());
  if (row.any((v) => v.isNotEmpty)) rows.add(row);
  return rows;
}

Future<void> importMachineSpreadsheet(BuildContext context) async {
  const fields = {
    'customerName': 'Organization',
    'siteAddress': 'Site address',
    'brand': 'Manufacturer / brand',
    'model': 'Model',
    'serialNumber': 'Serial number',
    'location': 'Machine location',
    'contactName': 'Contact person',
    'contactPhone': 'Contact phone',
    'contactEmail': 'Contact email',
    'contactPersons': 'Contact people (JSON)',
    'counterSnapshot': 'Counter readings (JSON)',
    'total': 'Total counter',
    'bwTotal': 'Black & white total',
    'colorTotal': 'Colour total',
    'copierBw': 'Copier black & white',
    'copierColor': 'Copier colour',
    'printerBw': 'Printer black & white',
    'printerColor': 'Printer colour',
    'scanner': 'Scans',
    'fax': 'Fax',
    'duplex': 'Duplex counter',
    'a3': 'A3 counter',
    'a4': 'A4 counter',
    'serviceHistory': 'Past service visits (JSON)',
    'serviceMode': 'AMC / on call',
    'lastServiceDate': 'Last service date',
    'lastServiceMeterReading': 'Latest meter reading',
    'remarks': 'Service notes',
    'installationDate': 'Installation date',
    'contractNumber': 'Contract reference',
  };
  try {
    final selected = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv', 'xlsx'],
    );
    if (selected.isEmpty) return;
    final file = selected.single;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty || bytes.length > 10 * 1024 * 1024)
      throw StateError('Choose a CSV or XLSX file smaller than 10 MB.');
    List<List<String>> rows;
    if (file.extension?.toLowerCase() == 'csv') {
      rows = readMachineCsv(utf8.decode(bytes).replaceFirst('\uFEFF', ''));
    } else {
      final book = Excel.decodeBytes(bytes);
      rows = [];
      for (final table in book.tables.values) {
        rows = table.rows
            .map((r) => r.map((c) => c?.value?.toString() ?? '').toList())
            .where((r) => r.any((v) => v.trim().isNotEmpty))
            .toList();
        if (rows.isNotEmpty) break;
      }
    }
    if (rows.length < 2 || rows.length > 5001)
      throw StateError(
        'The file must contain a header and between one and 5,000 machine rows.',
      );
    final headers = rows.first, mapping = <String, int>{};
    String norm(String s) =>
        s.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
    for (final e in fields.entries) {
      final index = headers.indexWhere(
        (h) => norm(h) == norm(e.key) || norm(h) == norm(e.value),
      );
      if (index >= 0) mapping[e.key] = index;
    }
    if (!context.mounted) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('Import ${rows.length - 1} machines'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Map the file columns. Incomplete records enter the review queue. Existing verified details are preserved when an imported value conflicts.',
                  ),
                  const SizedBox(height: 12),
                  for (final e in fields.entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: DropdownButtonFormField<int>(
                        initialValue: mapping[e.key] ?? -1,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: e.value),
                        items: [
                          const DropdownMenuItem(
                            value: -1,
                            child: Text('Not supplied'),
                          ),
                          for (var i = 0; i < headers.length; i++)
                            DropdownMenuItem(
                              value: i,
                              child: Text(
                                '${i + 1}. ${headers[i]}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (v) => set(() => mapping[e.key] = v ?? -1),
                      ),
                    ),
                  Text('First row: ${rows[1].join(' | ')}'),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Import reviewed columns'),
            ),
          ],
        ),
      ),
    );
    if (accepted != true || !context.mounted) return;
    if (!mapping.values.any((i) => i >= 0))
      throw StateError(
        'Map at least one identifying machine or organization column.',
      );
    final batch = sha256
        .convert(utf8.encode('${sha256.convert(bytes)}|${jsonEncode(mapping)}'))
        .toString();
    var saved = 0;
    final errors = <String>[];
    final progress = ValueNotifier<int>(0);
    final dialog = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('Importing machines'),
          content: ValueListenableBuilder<int>(
            valueListenable: progress,
            builder: (_, n, child) =>
                Text('$n of ${rows.length - 1} rows checked.'),
          ),
        ),
      ),
    );
    try {
      for (var offset = 0; offset < rows.length - 1; offset += 50) {
        final chunk = rows.skip(offset + 1).take(50).map((r) {
          final values = <String, dynamic>{
            for (final e in mapping.entries)
              if (e.value >= 0 &&
                  e.value < r.length &&
                  e.key != 'contactPersons' &&
                  e.key != 'counterSnapshot' &&
                  e.key != 'serviceHistory')
                e.key: r[e.value],
            if (mapping['contactPersons'] != null &&
                mapping['contactPersons']! >= 0 &&
                mapping['contactPersons']! < r.length &&
                r[mapping['contactPersons']!].trim().isNotEmpty)
              'contactPersons': jsonDecode(r[mapping['contactPersons']!]),
            if (mapping['counterSnapshot'] != null &&
                mapping['counterSnapshot']! >= 0 &&
                mapping['counterSnapshot']! < r.length &&
                r[mapping['counterSnapshot']!].trim().isNotEmpty)
              'counterSnapshot': jsonDecode(r[mapping['counterSnapshot']!]),
            if (mapping['serviceHistory'] != null &&
                mapping['serviceHistory']! >= 0 &&
                mapping['serviceHistory']! < r.length &&
                r[mapping['serviceHistory']!].trim().isNotEmpty)
              'serviceHistory': jsonDecode(r[mapping['serviceHistory']!]),
            'importOriginalColumns': {
              for (var i = 0; i < headers.length && i < r.length; i++)
                '${i + 1}. ${headers[i]}': r[i],
            },
          };
          return values;
        }).toList();
        final result = await callFsmBackend('machineBulkImport', {
          'batchId': batch,
          'offset': offset,
          'rows': chunk,
        });
        for (final value in result['results'] as List? ?? []) {
          final row = value as Map;
          if (row['saved'] == true) {
            saved++;
          } else {
            errors.add('Row ${row['row']}: ${row['message']}');
          }
        }
        progress.value = offset + chunk.length;
      }
    } finally {
      if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
      await dialog;
      progress.dispose();
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$saved machine rows imported'),
        content: SingleChildScrollView(
          child: Text(
            errors.isEmpty
                ? 'All rows are saved. Check the machine verification queue for incomplete or conflicting records.'
                : errors.join('\n'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  } catch (e) {
    if (context.mounted)
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Machine import: $e')));
  }
}

Map<String, dynamic>? machineFromCustomerImport(
  String customerId,
  Map<String, dynamic> customer,
) {
  final raw = customer['customFields'] is Map
      ? Map<String, dynamic>.from(customer['customFields'] as Map)
      : <String, dynamic>{};
  final normalized = {
    for (final e in raw.entries)
      e.key.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), ''): '${e.value}',
  };
  String value(List<String> aliases) => aliases
      .map((key) => normalized[key] ?? '')
      .firstWhere((s) => s.isNotEmpty, orElse: () => '');
  final model = value(['machinemodel', 'model', 'modelnumber']),
      serial = value([
        'machineserialnumber',
        'serialnumber',
        'serialno',
        'serial',
        'sn',
      ]),
      brand = value(['manufacturer', 'brand', 'make']);
  if (model.isEmpty && serial.isEmpty && brand.isEmpty) return null;
  return {
    'customerId': customerId,
    'customerName': customer['name'] ?? '',
    'siteAddress': customer['siteAddress'] ?? '',
    'contactName': customer['contactPerson'] ?? '',
    'contactPhone': customer['phone'] ?? '',
    'contactEmail': customer['email'] ?? '',
    'model': model,
    'serialNumber': serial,
    'brand': brand,
    'serviceMode': value(['servicemode', 'agreement', 'contracttype']),
    'location': value(['machinelocation', 'location']),
    'importOriginalColumns': raw,
  };
}

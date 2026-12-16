import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:excel/excel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:xml/xml.dart';

import 'customer_pdf_reader.dart' as customer_pdf_reader;
import 'trash_center.dart';
import 'machine_import.dart';
import 'fsm_backend.dart';
import 'primary_data_store.dart';

/// Creates or updates the canonical customer record and returns its document ID.
/// Imported records and work orders use the same stable customer key.
Future<String> upsertCustomerRecord({
  required FirebaseFirestore database,
  required String administratorUid,
  required Map<String, dynamic> customer,
  String? existingCustomerId,
  bool preserveEmptyFields = true,
  bool matchOrganizationSite = false,
}) async {
  final name = '${customer['name'] ?? customer['customerName'] ?? ''}'.trim();
  if (name.isEmpty) throw StateError('Customer name is required.');

  final customerCode = '${customer['customerCode'] ?? ''}'.trim();
  final phone = '${customer['phone'] ?? customer['customerPhone'] ?? ''}'
      .trim();
  final address = '${customer['siteAddress'] ?? customer['address'] ?? ''}'
      .trim();
  final key = _customerKey(
    customerCode: customerCode,
    name: name,
    phone: phone,
    address: address,
  );
  final organizationSiteKey = matchOrganizationSite && address.isNotEmpty
      ? '${_normalizeCustomerValue(name)}|${_normalizeCustomerValue(address)}'
      : '';
  final collection = database.collection('customers');
  DocumentReference<Map<String, dynamic>>? existingReference;
  Map<String, dynamic>? existingData;
  if (existingCustomerId != null) {
    final current = await collection.doc(existingCustomerId).get();
    if (current.exists) {
      existingReference = current.reference;
      existingData = current.data();
    }
  }
  final keyed = existingReference == null
      ? await collection.where('customerKey', isEqualTo: key).limit(1).get()
      : null;
  QueryDocumentSnapshot<Map<String, dynamic>>? existing =
      keyed == null || keyed.docs.isEmpty ? null : keyed.docs.first;

  if (existingReference == null &&
      existing == null &&
      organizationSiteKey.isNotEmpty) {
    final sameSite = await collection
        .where('organizationSiteKey', isEqualTo: organizationSiteKey)
        .limit(1)
        .get();
    if (sameSite.docs.isNotEmpty) existing = sameSite.docs.first;
  }

  // Match older directory entries that predate stable customer keys.
  if (existingReference == null && existing == null) {
    final sameName = await collection
        .where('name', isEqualTo: name)
        .limit(50)
        .get();
    final activeSameName = sameName.docs
        .where((candidate) => candidate.data()['isDeleted'] != true)
        .toList();
    for (final candidate in sameName.docs) {
      final data = candidate.data();
      if (data['isDeleted'] == true) continue;
      final samePhone =
          phone.isNotEmpty &&
          _normalizeCustomerValue('${data['phone'] ?? ''}') ==
              _normalizeCustomerValue(phone);
      final sameAddress =
          address.isNotEmpty &&
          _normalizeCustomerValue('${data['siteAddress'] ?? ''}') ==
              _normalizeCustomerValue(address);
      final uniqueNameOnlyMatch =
          phone.isEmpty && address.isEmpty && activeSameName.length == 1;
      if (samePhone ||
          ((matchOrganizationSite || phone.isEmpty) &&
              address.isNotEmpty &&
              sameAddress) ||
          uniqueNameOnlyMatch) {
        existing = candidate;
        existingReference = candidate.reference;
        existingData = candidate.data();
        break;
      }
    }
  }

  existingData ??= existing?.data();
  existingReference ??= existing?.reference;
  if (existingData?['isDeleted'] == true) {
    throw StateError(
      'This customer is in Trash. Restore it before linking it.',
    );
  }
  final ref =
      existingReference ??
      collection.doc(
        _customerDocumentId(
          organizationSiteKey.isEmpty ? key : 'site:$organizationSiteKey',
        ),
      );
  final savedCustomerKey =
      preserveEmptyFields &&
          existingData?['customerKey'] is String &&
          (existingData?['customerCode'] as String?)?.trim().isNotEmpty ==
              true &&
          customerCode.isEmpty
      ? existingData!['customerKey'] as String
      : key;
  final values = <String, dynamic>{
    'name': name,
    'customerKey': savedCustomerKey,
    if (organizationSiteKey.isNotEmpty)
      'organizationSiteKey': organizationSiteKey,
    'isDeleted': false,
    'updatedByUid': administratorUid,
    'updatedAt': FieldValue.serverTimestamp(),
    for (final field in const [
      'customerCode',
      'contactPerson',
      'phone',
      'alternatePhone',
      'email',
      'siteAddress',
      'city',
      'state',
      'postalCode',
      'gstNumber',
      'notes',
    ])
      if (!preserveEmptyFields ||
          '${customer[field] ?? (field == 'phone' ? customer['customerPhone'] : '')}'
              .trim()
              .isNotEmpty)
        field:
            '${customer[field] ?? (field == 'phone' ? customer['customerPhone'] : '')}'
                .trim(),
    if (existingReference == null) ...{
      'createdByUid': administratorUid,
      'createdAt': FieldValue.serverTimestamp(),
    },
  };
  await ref.set(values, SetOptions(merge: true));
  return ref.id;
}

class AdminCustomerDirectoryPage extends StatefulWidget {
  const AdminCustomerDirectoryPage({super.key, required this.administratorUid});

  final String administratorUid;

  @override
  State<AdminCustomerDirectoryPage> createState() =>
      _AdminCustomerDirectoryPageState();
}

class _AdminCustomerDirectoryPageState
    extends State<AdminCustomerDirectoryPage> {
  final _search = TextEditingController();
  List<Map<String, String>> _preview = const [];
  String? _selectedFileName;
  String? _parseMessage;
  bool _working = false;
  int _imported = 0;
  final _primary = const PrimaryDataStore();

  Future<List<Map<String, dynamic>>> _allPrimaryCustomers() async {
    const pageSize = 500;
    final records = <Map<String, dynamic>>[];
    var offset = 0;
    while (true) {
      final page = await _primary.query(
        collectionPath: 'customers',
        limit: pageSize,
        offset: offset,
      );
      records.addAll(page);
      if (page.length < pageSize) return records;
      offset += page.length;
    }
  }

  Stream<List<Map<String, dynamic>>> _watchPrimaryCustomers() async* {
    while (true) {
      try {
        yield await _allPrimaryCustomers();
      } catch (error, stackTrace) {
        yield* Stream<List<Map<String, dynamic>>>.error(error, stackTrace);
      }
      await Future<void>.delayed(const Duration(seconds: 15));
    }
  }

  Future<String> _upsertPrimaryCustomer({
    required Map<String, dynamic> customer,
    String? existingCustomerId,
    bool preserveEmptyFields = true,
  }) async {
    final name = '${customer['name'] ?? customer['customerName'] ?? ''}'.trim();
    if (name.isEmpty) throw StateError('Customer name is required.');
    final customerCode = '${customer['customerCode'] ?? ''}'.trim();
    final phone = '${customer['phone'] ?? customer['customerPhone'] ?? ''}'
        .trim();
    final address = '${customer['siteAddress'] ?? customer['address'] ?? ''}'
        .trim();
    final key = _customerKey(
      customerCode: customerCode,
      name: name,
      phone: phone,
      address: address,
    );
    Map<String, dynamic>? existing;
    String? existingId = existingCustomerId;
    if (existingCustomerId != null) {
      try {
        final record = await _primary.getDocument(
          'customers/$existingCustomerId',
        );
        existing = Map<String, dynamic>.from(
          (record['data'] as Map?) ?? const {},
        );
      } on FirebaseException catch (error) {
        if (error.code != 'not-found') rethrow;
      }
    }
    if (existing == null) {
      final keyed = await _primary.query(
        collectionPath: 'customers',
        filters: [
          {'field': 'customerKey', 'operator': '==', 'value': key},
        ],
        limit: 1,
      );
      if (keyed.isNotEmpty) {
        existing = Map<String, dynamic>.from(
          (keyed.first['data'] as Map?) ?? const {},
        );
        existingId = '${keyed.first['id']}';
      }
    }
    final siteKey = address.isEmpty
        ? ''
        : '${_normalizeCustomerValue(name)}|${_normalizeCustomerValue(address)}';
    if (existing == null && siteKey.isNotEmpty) {
      final sameSite = await _primary.query(
        collectionPath: 'customers',
        filters: [
          {'field': 'organizationSiteKey', 'operator': '==', 'value': siteKey},
        ],
        limit: 1,
      );
      if (sameSite.isNotEmpty) {
        existing = Map<String, dynamic>.from(
          (sameSite.first['data'] as Map?) ?? const {},
        );
        existingId = '${sameSite.first['id']}';
      }
    }
    if (existing == null) {
      final sameName = await _primary.query(
        collectionPath: 'customers',
        filters: [
          {'field': 'name', 'operator': '==', 'value': name},
        ],
        limit: 50,
      );
      final activeSameName = sameName
          .where((row) => ((row['data'] as Map?)?['isDeleted']) != true)
          .toList();
      for (final rowRecord in activeSameName) {
        final row = Map<String, dynamic>.from(
          (rowRecord['data'] as Map?) ?? const {},
        );
        final samePhone =
            phone.isNotEmpty &&
            _normalizeCustomerValue('${row['phone'] ?? ''}') ==
                _normalizeCustomerValue(phone);
        final sameAddress =
            address.isNotEmpty &&
            _normalizeCustomerValue('${row['siteAddress'] ?? ''}') ==
                _normalizeCustomerValue(address);
        if (samePhone ||
            sameAddress ||
            (phone.isEmpty && address.isEmpty && activeSameName.length == 1)) {
          existing = row;
          existingId = '${rowRecord['id']}';
          break;
        }
      }
    }
    if (existing?['isDeleted'] == true) {
      throw StateError(
        'This customer is in Trash. Restore it before linking it.',
      );
    }
    final id =
        existingId ??
        _customerDocumentId(siteKey.isEmpty ? key : 'site:$siteKey');
    final now = DateTime.now().toUtc();
    final preserveExistingKey =
        preserveEmptyFields &&
        '${existing?['customerCode'] ?? ''}'.trim().isNotEmpty &&
        customerCode.isEmpty;
    final values = <String, dynamic>{
      'name': name,
      'customerKey': preserveExistingKey
          ? (existing?['customerKey'] ?? key)
          : key,
      if (siteKey.isNotEmpty) 'organizationSiteKey': siteKey,
      'isDeleted': false,
      'updatedByUid': widget.administratorUid,
      'updatedAt': now,
      for (final field in const [
        'customerCode',
        'contactPerson',
        'phone',
        'alternatePhone',
        'email',
        'siteAddress',
        'city',
        'state',
        'postalCode',
        'gstNumber',
        'notes',
      ])
        if (!preserveEmptyFields ||
            '${customer[field] ?? (field == 'phone' ? customer['customerPhone'] : '')}'
                .trim()
                .isNotEmpty)
          field:
              '${customer[field] ?? (field == 'phone' ? customer['customerPhone'] : '')}'
                  .trim(),
      if (existing == null) ...{
        'createdByUid': widget.administratorUid,
        'createdAt': now,
        'source': 'customer_directory',
      },
    };
    await _primary.commitAdminChanges([
      {
        'path': 'customers/$id',
        'operation': 'set',
        'merge': true,
        'data': values,
      },
    ]);
    return id;
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _message(String value) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(value)));
    }
  }

  Future<void> _chooseImportFile() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['xlsx', 'csv', 'docx', 'pdf'],
      );
      if (result.isEmpty) return;
      final file = result.single;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) throw StateError('The selected file is empty.');
      if (bytes.length > 20 * 1024 * 1024) {
        throw StateError('Choose a customer file smaller than 20 MB.');
      }
      setState(() {
        _working = true;
        _selectedFileName = file.name;
        _preview = const [];
        _parseMessage = null;
        _imported = 0;
      });
      final extension = (file.extension ?? '').toLowerCase();
      final rows = extension == 'pdf'
          ? await _readPdfRows(bytes)
          : extension == 'docx'
          ? _readWordRows(bytes)
          : _readSpreadsheetRows(bytes, extension);
      final records = _recordsFromRows(rows);
      if (records.isEmpty) {
        throw StateError(
          extension == 'pdf'
              ? 'No customer rows could be read. Use a text-selectable PDF with a header row, or upload an Excel or Word table.'
              : 'No customer rows were found. Include a header such as Customer Name and at least one contact or address column.',
        );
      }
      if (!mounted) return;
      setState(() {
        _preview = records;
        _parseMessage =
            '${records.length} customer rows ready. Review the sample, then import.';
      });
    } catch (error) {
      if (mounted) {
        setState(
          () =>
              _parseMessage = error.toString().replaceFirst('Bad state: ', ''),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  List<List<String>> _readSpreadsheetRows(Uint8List bytes, String extension) {
    if (extension == 'csv') {
      final text = utf8.decode(bytes).replaceFirst('\uFEFF', '');
      if (text.split(RegExp(r'\r?\n')).first.contains(','))
        return readMachineCsv(text);
      return text
          .split(RegExp(r'\r?\n'))
          .where((line) => line.trim().isNotEmpty)
          .map((line) => _splitDelimitedLine(line))
          .toList();
    }
    final workbook = Excel.decodeBytes(bytes);
    for (final table in workbook.tables.values) {
      final rows = table.rows
          .map(
            (row) => row
                .map((cell) => cell?.value?.toString().trim() ?? '')
                .toList(),
          )
          .where((row) => row.any((value) => value.isNotEmpty))
          .toList();
      if (rows.isNotEmpty) return rows;
    }
    return const [];
  }

  Future<List<List<String>>> _readPdfRows(Uint8List bytes) =>
      customer_pdf_reader.readCustomerPdfRows(bytes);

  List<List<String>> _readWordRows(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final documentFile = archive.findFile('word/document.xml');
    final content = documentFile?.content;
    if (content is! List<int>) {
      throw StateError('This Word document could not be opened.');
    }
    final document = XmlDocument.parse(utf8.decode(content));
    Iterable<XmlElement> directChildren(XmlElement element, String name) =>
        element.children.whereType<XmlElement>().where(
          (child) => child.name.local == name,
        );

    String textIn(XmlElement element) => element.descendants
        .whereType<XmlElement>()
        .where((node) => node.name.local == 't')
        .map((node) => node.innerText)
        .join()
        .trim();

    final rows = <List<String>>[];
    for (final table in document.descendants.whereType<XmlElement>().where(
      (element) => element.name.local == 'tbl',
    )) {
      for (final row in directChildren(table, 'tr')) {
        final cells = directChildren(row, 'tc').map(textIn).toList();
        if (cells.any((cell) => cell.isNotEmpty)) rows.add(cells);
      }
    }
    if (rows.isNotEmpty) return rows;

    return document.descendants
        .whereType<XmlElement>()
        .where((element) => element.name.local == 'p')
        .map(textIn)
        .where((paragraph) => paragraph.isNotEmpty)
        .map(_splitDelimitedLine)
        .toList();
  }

  List<String> _splitDelimitedLine(String line) {
    final delimiters = ['\t', '|', ';', ','];
    var quoted = false;
    final counts = <String, int>{
      for (final delimiter in delimiters) delimiter: 0,
    };
    for (var index = 0; index < line.length; index++) {
      final char = line[index];
      if (char == '"') {
        if (quoted && index + 1 < line.length && line[index + 1] == '"') {
          index++;
        } else {
          quoted = !quoted;
        }
      } else if (!quoted && counts.containsKey(char)) {
        counts[char] = counts[char]! + 1;
      }
    }
    final delimiter = counts.entries
        .where((entry) => entry.value > 0)
        .fold<MapEntry<String, int>?>(
          null,
          (best, entry) =>
              best == null || entry.value > best.value ? entry : best,
        )
        ?.key;
    if (delimiter == null) return [line.trim()];
    final fields = <String>[];
    final current = StringBuffer();
    quoted = false;
    for (var index = 0; index < line.length; index++) {
      final char = line[index];
      if (char == '"') {
        if (quoted && index + 1 < line.length && line[index + 1] == '"') {
          current.write('"');
          index++;
        } else {
          quoted = !quoted;
        }
      } else if (char == delimiter && !quoted) {
        fields.add(current.toString().trim());
        current.clear();
      } else {
        current.write(char);
      }
    }
    fields.add(current.toString().trim());
    return fields;
  }

  List<Map<String, String>> _recordsFromRows(List<List<String>> rows) {
    var headerIndex = -1;
    Map<String, int> columns = const {};
    var bestScore = 0;
    for (
      var rowIndex = 0;
      rowIndex < rows.length && rowIndex < 30;
      rowIndex++
    ) {
      final found = <String, int>{};
      for (
        var columnIndex = 0;
        columnIndex < rows[rowIndex].length;
        columnIndex++
      ) {
        final field = _headerField(rows[rowIndex][columnIndex]);
        if (field != null) found.putIfAbsent(field, () => columnIndex);
      }
      final score = found.length + (found.containsKey('name') ? 5 : 0);
      if (found.containsKey('name') && score > bestScore) {
        bestScore = score;
        headerIndex = rowIndex;
        columns = found;
      }
    }
    if (headerIndex < 0) return const [];
    final records = <Map<String, String>>[];
    final seen = <String>{};
    for (final row in rows.skip(headerIndex + 1)) {
      String value(String field) {
        final index = columns[field];
        return index == null || index >= row.length ? '' : row[index].trim();
      }

      final name = value('name');
      if (name.isEmpty || _headerField(name) != null) continue;
      final record = <String, String>{
        'name': name,
        'customerCode': value('customerCode'),
        'contactPerson': value('contactPerson'),
        'phone': value('phone'),
        'alternatePhone': value('alternatePhone'),
        'email': value('email'),
        'siteAddress': value('siteAddress'),
        'city': value('city'),
        'state': value('state'),
        'postalCode': value('postalCode'),
        'gstNumber': value('gstNumber'),
      };
      final customFields = <String, String>{};
      for (var index = 0; index < rows[headerIndex].length; index++) {
        final header = rows[headerIndex][index].trim();
        if (header.isEmpty ||
            _headerField(header) != null ||
            index >= row.length) {
          continue;
        }
        final content = row[index].trim();
        if (content.isNotEmpty) customFields[header] = content;
      }
      record['_customFields'] = jsonEncode(customFields);
      final key = _customerKey(
        customerCode: record['customerCode']!,
        name: name,
        phone: record['phone']!,
        address: record['siteAddress']!,
      );
      if (seen.add('$key|${record['_customFields']}')) records.add(record);
    }
    return records;
  }

  String? _headerField(String raw) {
    final value = raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    const aliases = <String, List<String>>{
      'name': [
        'organizationname',
        'organisationname',
        'organization',
        'organisation',
        'customername',
        'customer',
        'companyname',
        'company',
        'clientname',
        'client',
      ],
      'customerCode': [
        'customercode',
        'customerno',
        'customerid',
        'accountcode',
        'accountno',
      ],
      'contactPerson': [
        'contactperson',
        'contactname',
        'personname',
        'representative',
      ],
      'phone': [
        'phone',
        'mobile',
        'mobileno',
        'phonenumber',
        'contactnumber',
        'telephone',
      ],
      'alternatePhone': [
        'alternatephone',
        'alternatemobile',
        'secondaryphone',
        'otherphone',
      ],
      'email': ['email', 'emailid', 'mail'],
      'siteAddress': [
        'siteaddress',
        'address',
        'billingaddress',
        'location',
        'fulladdress',
      ],
      'city': ['city', 'town'],
      'state': ['state', 'province'],
      'postalCode': ['postalcode', 'pincode', 'zipcode', 'postal', 'pin'],
      'gstNumber': ['gst', 'gstnumber', 'gstin', 'taxid'],
    };
    for (final entry in aliases.entries) {
      if (entry.value.contains(value)) return entry.key;
    }
    return null;
  }

  Future<void> _importPreview() async {
    if (_preview.isEmpty || _working) return;
    setState(() {
      _working = true;
      _imported = 0;
    });
    try {
      final existingCustomers = await _allPrimaryCustomers();
      final machineBatchId = sha256
          .convert(utf8.encode(jsonEncode(_preview)))
          .toString();
      final machineFailures = <String>[];
      var imported = 0;
      var skippedDeleted = 0;
      for (var start = 0; start < _preview.length; start += 200) {
        final chunk = _preview.skip(start).take(200).toList();
        final prepared = <(String, Map<String, dynamic>)>[];
        for (final customer in chunk) {
          final key = _customerKey(
            customerCode: customer['customerCode'] ?? '',
            name: customer['name'] ?? '',
            phone: customer['phone'] ?? '',
            address: customer['siteAddress'] ?? '',
          );
          final code = _normalizeCustomerValue(customer['customerCode'] ?? '');
          final name = _normalizeCustomerValue(customer['name'] ?? '');
          final phone = _normalizeCustomerValue(customer['phone'] ?? '');
          final address = _normalizeCustomerValue(
            customer['siteAddress'] ?? '',
          );
          final sameName = existingCustomers.where((candidate) {
            final data = (candidate['data'] as Map?) ?? const {};
            return _normalizeCustomerValue('${data['name'] ?? ''}') == name;
          });
          final sameNameList = sameName.toList();
          final match = existingCustomers
              .cast<Map<String, dynamic>?>()
              .firstWhere((candidate) {
                if (candidate == null) return false;
                final data = (candidate['data'] as Map?) ?? const {};
                if (data['customerKey'] == key) return true;
                final oldCode = _normalizeCustomerValue(
                  '${data['customerCode'] ?? ''}',
                );
                final oldPhone = _normalizeCustomerValue(
                  '${data['phone'] ?? ''}',
                );
                final oldAddress = _normalizeCustomerValue(
                  '${data['siteAddress'] ?? ''}',
                );
                if (code.isNotEmpty && oldCode == code) return true;
                if (name.isEmpty ||
                    _normalizeCustomerValue('${data['name'] ?? ''}') != name)
                  return false;
                if (phone.isNotEmpty) return oldPhone == phone;
                if (address.isNotEmpty) return oldAddress == address;
                return sameNameList.length == 1;
              }, orElse: () => null);
          final oldData = (match?['data'] as Map?)?.cast<String, dynamic>();
          if (oldData?['isDeleted'] == true) {
            skippedDeleted++;
            continue;
          }
          final id = '${match?['id'] ?? _customerDocumentId(key)}';
          final customerValues = <String, dynamic>{
            for (final field in customer.entries)
              if (field.key != '_customFields') field.key: field.value,
            'customFields': jsonDecode(customer['_customFields'] ?? '{}'),
          };
          prepared.add((
            id,
            {
              ...customerValues,
              'customerKey':
                  (customer['customerCode'] ?? '').isEmpty &&
                      (oldData?['customerCode'] as String?)
                              ?.trim()
                              .isNotEmpty ==
                          true
                  ? oldData!['customerKey'] ?? key
                  : key,
              'createdByUid':
                  oldData?['createdByUid'] ?? widget.administratorUid,
              'createdAt': oldData?['createdAt'] ?? DateTime.now().toUtc(),
            },
          ));
          existingCustomers.add({
            'id': id,
            'data': {...customerValues, 'customerKey': key, 'isDeleted': false},
          });
        }
        if (prepared.isNotEmpty) {
          await _primary.commitAdminChanges([
            for (final entry in prepared)
              {
                'path': 'customers/${entry.$1}',
                'operation': 'set',
                'merge': true,
                'data': {
                  for (final field in entry.$2.entries)
                    if (field.key != 'createdByUid' &&
                        field.key != 'createdAt' &&
                        field.key != 'customerKey' &&
                        (field.key == 'name' ||
                            (field.value is String &&
                                (field.value as String).trim().isNotEmpty) ||
                            (field.value is Map &&
                                (field.value as Map).isNotEmpty)))
                      field.key: field.value,
                  'customerKey':
                      entry.$2['customerKey'] ??
                      _customerKey(
                        customerCode: entry.$2['customerCode'] ?? '',
                        name: entry.$2['name'] ?? '',
                        phone: entry.$2['phone'] ?? '',
                        address: entry.$2['siteAddress'] ?? '',
                      ),
                  'createdByUid': entry.$2['createdByUid'],
                  'createdAt': entry.$2['createdAt'],
                  'isDeleted': false,
                  'source': 'customer_import',
                  'updatedByUid': widget.administratorUid,
                  'updatedAt': DateTime.now().toUtc(),
                },
              },
          ]);
          imported += prepared.length;
          final machineRows = prepared
              .map((entry) => machineFromCustomerImport(entry.$1, entry.$2))
              .whereType<Map<String, dynamic>>()
              .toList();
          for (var offset = 0; offset < machineRows.length; offset += 50) {
            final result = await callFsmBackend('machineBulkImport', {
              'batchId': machineBatchId,
              'offset': start + offset,
              'rows': machineRows.skip(offset).take(50).toList(),
            });
            for (final value in result['results'] as List? ?? []) {
              final row = value as Map;
              if (row['saved'] != true)
                machineFailures.add('Row ${row['row']}: ${row['message']}');
            }
          }
        }
        if (mounted) setState(() => _imported = imported);
      }
      if (mounted) {
        setState(() {
          _preview = const [];
          _parseMessage = skippedDeleted == 0
              ? 'Imported $imported customer records. ${machineFailures.isEmpty ? 'Available machine details were linked to the machine register.' : machineFailures.join(' ')}'
              : 'Imported $imported records. $skippedDeleted in Trash were skipped.';
        });
      }
    } on FirebaseException catch (error) {
      if (mounted)
        setState(
          () => _parseMessage =
              'Import stopped after $_imported records: ${error.message ?? error.code}',
        );
    } catch (error) {
      if (mounted)
        setState(
          () =>
              _parseMessage = 'Import stopped after $_imported records: $error',
        );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _editCustomer(
    String? customerId,
    Map<String, dynamic>? current,
  ) async {
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => _CustomerEditDialog(current: current),
    );
    if (result == null) return;
    try {
      final id = await _upsertPrimaryCustomer(
        customer: result,
        existingCustomerId: customerId,
        preserveEmptyFields: false,
      );
      if (mounted)
        _message(customerId == null ? 'Customer added.' : 'Customer saved.');
      assert(id.isNotEmpty);
    } on FirebaseException catch (error) {
      if (mounted)
        _message('Could not save customer: ${error.message ?? error.code}');
    } catch (error) {
      if (mounted) _message(error.toString().replaceFirst('Bad state: ', ''));
    }
  }

  Future<void> _moveCustomerToTrash(
    String customerId,
    Map<String, dynamic> customer,
  ) async {
    final name = '${customer['name'] ?? 'Customer'}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Move customer to Trash?'),
        content: Text(
          '$name will be removed from the active customer directory and can be restored for 60 days.',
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
        sourceCollection: 'customers',
        sourceId: customerId,
        itemType: 'customer',
        displayName: name,
        displayDetails:
            '${customer['phone'] ?? ''} · ${customer['siteAddress'] ?? ''}',
        administratorUid: widget.administratorUid,
      );
      if (mounted) _message('Customer moved to Trash.');
    } on StateError catch (error) {
      if (mounted) _message(error.message.toString());
    } on FirebaseException catch (error) {
      if (mounted)
        _message(
          'Could not move customer to Trash: ${error.message ?? error.code}',
        );
    }
  }

  Future<void> _showCustomerDetails(
    String customerId,
    Map<String, dynamic> data,
  ) async {
    final standardFields = const [
      'customerCode',
      'contactPerson',
      'phone',
      'alternatePhone',
      'email',
      'siteAddress',
      'city',
      'state',
      'postalCode',
      'gstNumber',
      'notes',
    ];
    final customFields = data['customFields'] is Map
        ? Map<String, dynamic>.from(data['customFields'] as Map)
        : const <String, dynamic>{};
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('${data['name'] ?? 'Customer'}'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final field in standardFields)
                  if ('${data[field] ?? ''}'.trim().isNotEmpty)
                    _customerDetailRow(
                      _customerFieldLabel(field),
                      '${data[field]}',
                    ),
                if (customFields.isNotEmpty) ...[
                  const Divider(height: 24),
                  Text(
                    'Other imported fields',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  for (final entry in customFields.entries)
                    if ('${entry.value}'.trim().isNotEmpty)
                      _customerDetailRow(entry.key, '${entry.value}'),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.pop(dialogContext);
              _editCustomer(customerId, data);
            },
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Edit'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
        child: Column(
          children: [
            TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search customers, phone, code or address',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _working ? null : _chooseImportFile,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('Import customer file'),
                ),
                OutlinedButton.icon(
                  onPressed: _working ? null : () => _editCustomer(null, null),
                  icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('Add customer'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Excel (.xlsx), CSV, Word (.docx) or text-based PDF. Include a header row such as Customer Name, Phone and Address.',
                style: TextStyle(fontSize: 12),
              ),
            ),
            if (_selectedFileName != null) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: Text('File: $_selectedFileName'),
              ),
            ],
            if (_parseMessage != null) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(_parseMessage!),
              ),
            ],
            if (_working) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: _preview.isEmpty
                    ? null
                    : (_imported / _preview.length).clamp(0.0, 1.0),
              ),
            ],
            if (_preview.isNotEmpty) ...[
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Preview · ${_preview.length} customers',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      ..._preview
                          .take(4)
                          .map(
                            (customer) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Text(
                                '${customer['name']} · ${customer['phone']?.isNotEmpty == true ? customer['phone'] : 'No phone'} · ${customer['siteAddress']?.isNotEmpty == true ? customer['siteAddress'] : 'No address'}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        onPressed: _working ? null : _importPreview,
                        icon: const Icon(Icons.cloud_upload_outlined),
                        label: Text('Import ${_preview.length} customers'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      Expanded(
        child: StreamBuilder<List<Map<String, dynamic>>>(
          stream: _watchPrimaryCustomers(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Center(
                child: Text('Customer records could not be loaded.'),
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final query = _search.text.trim().toLowerCase();
            final customers =
                snapshot.data!.where((record) {
                  final data = Map<String, dynamic>.from(
                    (record['data'] as Map?) ?? const {},
                  );
                  if (data['isDeleted'] == true) return false;
                  if (query.isEmpty) return true;
                  return [
                    data['name'],
                    data['customerCode'],
                    data['phone'],
                    data['email'],
                    data['siteAddress'],
                    data['city'],
                    data['gstNumber'],
                    if (data['customFields'] is Map)
                      ...(data['customFields'] as Map).entries.expand(
                        (entry) => [entry.key, entry.value],
                      ),
                  ].whereType<Object>().join(' ').toLowerCase().contains(query);
                }).toList()..sort((a, b) {
                  final aData = (a['data'] as Map?) ?? const {};
                  final bData = (b['data'] as Map?) ?? const {};
                  return '${aData['name'] ?? ''}'.toLowerCase().compareTo(
                    '${bData['name'] ?? ''}'.toLowerCase(),
                  );
                });
            if (customers.isEmpty) {
              return const Center(
                child: Text(
                  'No customer records yet. Upload your customer file to start the directory.',
                ),
              );
            }
            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
              itemCount: customers.length,
              itemBuilder: (context, index) {
                final record = customers[index];
                final id = '${record['id'] ?? ''}';
                final data = Map<String, dynamic>.from(
                  (record['data'] as Map?) ?? const {},
                );
                final detail =
                    [data['phone'], data['email'], data['siteAddress']]
                        .whereType<String>()
                        .where((value) => value.trim().isNotEmpty)
                        .join(' · ');
                return Card(
                  child: ListTile(
                    leading: const CircleAvatar(
                      child: Icon(Icons.business_outlined),
                    ),
                    title: Text('${data['name'] ?? 'Customer'}'),
                    onTap: () => _showCustomerDetails(id, data),
                    subtitle: Text(
                      '${data['customerCode'] is String && (data['customerCode'] as String).isNotEmpty ? '${data['customerCode']} · ' : ''}$detail',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: PopupMenuButton<String>(
                      tooltip: 'Customer actions',
                      onSelected: (action) {
                        if (action == 'edit') _editCustomer(id, data);
                        if (action == 'trash') _moveCustomerToTrash(id, data);
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: 'edit',
                          child: ListTile(
                            leading: Icon(Icons.edit_outlined),
                            title: Text('Edit'),
                          ),
                        ),
                        PopupMenuItem(
                          value: 'trash',
                          child: ListTile(
                            leading: Icon(Icons.delete_outline),
                            title: Text('Move to Trash'),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    ],
  );
}

class _CustomerEditDialog extends StatefulWidget {
  const _CustomerEditDialog({this.current});
  final Map<String, dynamic>? current;

  @override
  State<_CustomerEditDialog> createState() => _CustomerEditDialogState();
}

class _CustomerEditDialogState extends State<_CustomerEditDialog> {
  late final Map<String, TextEditingController> _fields = {
    for (final field in const [
      'name',
      'customerCode',
      'contactPerson',
      'phone',
      'alternatePhone',
      'email',
      'siteAddress',
      'city',
      'state',
      'postalCode',
      'gstNumber',
      'notes',
    ])
      field: TextEditingController(text: '${widget.current?[field] ?? ''}'),
  };

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.current == null ? 'Add customer' : 'Edit customer'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in _fields.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: TextField(
                  controller: entry.value,
                  onChanged: entry.key == 'name'
                      ? (_) => setState(() {})
                      : null,
                  maxLines: entry.key == 'siteAddress' || entry.key == 'notes'
                      ? 3
                      : 1,
                  decoration: InputDecoration(
                    labelText: _customerFieldLabel(entry.key),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _fields['name']!.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, {
                for (final entry in _fields.entries)
                  entry.key: entry.value.text.trim(),
              }),
        child: const Text('Save customer'),
      ),
    ],
  );
}

String _customerFieldLabel(String key) => switch (key) {
  'name' => 'Customer / company name *',
  'customerCode' => 'Customer code',
  'contactPerson' => 'Contact person',
  'phone' => 'Phone',
  'alternatePhone' => 'Alternate phone',
  'email' => 'Email',
  'siteAddress' => 'Address / service site',
  'postalCode' => 'Postal code',
  'gstNumber' => 'GST number',
  _ => key[0].toUpperCase() + key.substring(1),
};

Widget _customerDetailRow(String label, String value) => Padding(
  padding: const EdgeInsets.only(bottom: 9),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      const SizedBox(height: 2),
      SelectableText(value),
    ],
  ),
);

String _customerKey({
  required String customerCode,
  required String name,
  required String phone,
  required String address,
}) {
  final stable = customerCode.trim().isNotEmpty
      ? 'code:${_normalizeCustomerValue(customerCode)}'
      : 'record:${_normalizeCustomerValue(name)}|${_normalizeCustomerValue(phone)}|${_normalizeCustomerValue(address)}';
  return stable;
}

String _customerDocumentId(String key) {
  var firstHash = 0x45d9f3b;
  var secondHash = 0x119de1f3;
  for (final unit in key.codeUnits) {
    firstHash = (firstHash * 65599 + unit) & 0x7fffffff;
    secondHash = (secondHash * 131 + unit) & 0x7fffffff;
  }
  return 'customer_${firstHash.toRadixString(16)}_${secondHash.toRadixString(16)}';
}

String _normalizeCustomerValue(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
    .trim()
    .replaceAll(RegExp(r'\s+'), ' ');

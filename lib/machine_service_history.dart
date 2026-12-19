import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'primary_data_store.dart';

import 'customer_directory.dart';
import 'fsm_backend.dart';
import 'work_order_policy.dart';

String _clean(Object? value) => value is String ? value.trim() : '';
DateTime? _historyDate(Object? value) {
  if (value is Timestamp) return value.toDate();
  if (value is DateTime) return value;
  if (value is String) return DateTime.tryParse(value);
  return null;
}

String _first(Iterable<Object?> values) =>
    values.map(_clean).firstWhere((v) => v.isNotEmpty, orElse: () => '');
Map<String, dynamic> _asMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : {};

Map<String, dynamic> machineIdentity(Map<String, dynamic> job) {
  final report = _asMap(job['reportData']);
  final fields = _asMap(report['templateValues']);
  return {
    'customerName': _first([
      job['customerName'],
      job['organizationName'],
      job['customer'],
      report['organizationName'],
      fields['OrganizationName'],
      report['customerName'],
      fields['CustomerName'],
    ]),
    'address': _first([
      job['address'],
      job['siteAddress'],
      job['organizationAddress'],
      report['organizationAddress'],
      fields['OrganizationAddress'],
      fields['CustomerAddress'],
      fields['FullAddress'],
      job['location'],
    ]),
    'machineModel': _first([
      job['machineModel'],
      job['model'],
      fields['MachineModel'],
      fields['Model'],
    ]),
    'machineSerialNumber': _first([
      job['machineSerialNumber'],
      job['serialNumber'],
      fields['MachineSerialNumber'],
      fields['SerialNumber'],
    ]),
  };
}

/// Reuses existing machine IDs so older QR labels continue to work.
Future<DocumentReference<Map<String, dynamic>>> registerMachine({
  required FirebaseFirestore database,
  required String customerId,
  required String administratorUid,
  required Map<String, dynamic> details,
  String? preferredId,
}) async {
  final candidate =
      '${details['brand'] ?? details['manufacturer'] ?? details['model'] ?? ''}';
  final upper = candidate.toUpperCase();
  final result = await callFsmBackend('machineUpsert', {
    'machine': {
      ...details,
      'id': preferredId,
      'customerId': customerId,
      if (upper.contains('RICOH') ||
          upper.contains('SHARP') ||
          upper.contains('KONICA') ||
          upper.contains('MINOLTA'))
        'brand': upper.contains('RICOH')
            ? 'RICOH'
            : upper.contains('SHARP')
            ? 'SHARP'
            : 'KONICA_MINOLTA',
    },
  });
  return database.collection('machines').doc(result['machineId'] as String);
}

Future<void> indexWorkOrderMachine({
  required DocumentReference<Map<String, dynamic>> jobRef,
  required Map<String, dynamic> job,
  required String administratorUid,
}) async {
  final identity = machineIdentity(job);
  final name = identity['customerName'] as String;
  final address = identity['address'] as String;
  final model = identity['machineModel'] as String;
  final serial = identity['machineSerialNumber'] as String;
  if (name.isEmpty || job['isDeleted'] == true) return;
  final database = jobRef.firestore;
  final oldCustomerId = _clean(job['customerId']);
  final customerId = oldCustomerId.isNotEmpty
      ? oldCustomerId
      : await upsertCustomerRecord(
          database: database,
          administratorUid: administratorUid,
          matchOrganizationSite: true,
          customer: {
            'name': name,
            'customerCode': job['customerCode'],
            'contactPerson': job['contactPerson'],
            'phone': job['customerPhone'] ?? job['phone'],
            'email': job['customerEmail'] ?? job['email'],
            'siteAddress': address,
          },
        );
  if (model.isEmpty && serial.isEmpty) {
    await database.runTransaction((transaction) async {
      final current = (await transaction.get(jobRef)).data();
      if (current == null || current['isDeleted'] == true) return;
      transaction.update(jobRef, {
        'customerId': customerId,
        'customerName': name,
        if (address.isNotEmpty) 'address': address,
      });
    });
    return;
  }
  final serviceMode = _clean(job['serviceMode']);
  final machine = await registerMachine(
    database: database,
    customerId: customerId,
    administratorUid: administratorUid,
    preferredId: _first([job['machineId'], 'work_${jobRef.id}']),
    details: {
      'customerName': name,
      'siteAddress': address,
      'location': _clean(job['location']),
      if (model.isNotEmpty) 'model': model,
      if (serial.isNotEmpty) 'serialNumber': serial,
      if (const {'amc', 'on_call'}.contains(serviceMode))
        'serviceMode': serviceMode,
      'sourceWorkOrderId': jobRef.id,
    },
  );
  await database.runTransaction((transaction) async {
    final current = (await transaction.get(jobRef)).data();
    if (current == null || current['isDeleted'] == true) return;
    final finished =
        current['status'] == 'completed' && current['reportData'] is Map;
    final alreadyIndexed = current['machineHistoryIndexed'] == true;
    final report = _asMap(current['reportData']);
    final readers = engineeringAssignees(current);
    transaction.update(machine, {
      if (readers.isNotEmpty)
        'historyReaderUids': FieldValue.arrayUnion(readers.toList()),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    if (finished && !alreadyIndexed) {
      transaction.set(
        machine.collection('serviceHistory').doc(jobRef.id),
        machineHistoryEntry(
          job: current,
          report: report,
          engineerUid: _clean(current['reportSubmittedByUid']),
          completedAt: current['reportSubmittedAt'] is Timestamp
              ? current['reportSubmittedAt']
              : current['statusUpdatedAt'] is Timestamp
              ? current['statusUpdatedAt']
              : FieldValue.serverTimestamp(),
        ),
      );
    }
    transaction.update(jobRef, {
      'customerId': customerId,
      'customerName': name,
      if (address.isNotEmpty) 'address': address,
      'machineId': machine.id,
      'machineSerialNumber': serial,
      if (model.isNotEmpty) 'machineModel': model,
      'machineRegistrySynced': true,
      if (finished) 'machineHistoryIndexed': true,
    });
  });
}

Map<String, dynamic> machineHistoryEntry({
  required Map<String, dynamic> job,
  required Map<String, dynamic> report,
  required String engineerUid,
  required Object completedAt,
}) {
  final fields = _asMap(report['templateValues']);
  final workDate = _first([
    fields['CompletedDate'],
    fields['EquipmentInstalledDate'],
  ]);
  final workTime = _clean(fields['CompletedTime']);
  final reportedTime = [
    workDate,
    workTime,
  ].where((v) => v.isNotEmpty).join(' ');
  final replacementParts = <Map<String, dynamic>>[];
  final partsForReview = <Map<String, dynamic>>[];
  for (var i = 1; i <= 11; i++) {
    final prefix = 'SparePart$i';
    final description = _clean(fields['${prefix}Description']);
    final number = _clean(fields['${prefix}PartNumber']);
    final serial = _clean(fields['${prefix}SerialNumber']);
    final quantity = _clean(fields['${prefix}QuantityUsed']);
    if (description.isEmpty && number.isEmpty && serial.isEmpty) continue;
    final used = double.tryParse(quantity);
    final part = {
      if (description.isNotEmpty) 'description': description,
      if (number.isNotEmpty) 'partNumber': number,
      if (serial.isNotEmpty) 'serialNumber': serial,
      if (quantity.isNotEmpty) 'quantityUsed': quantity,
    };
    if (used != null && used > 0) {
      replacementParts.add(part);
    } else {
      partsForReview.add(part);
    }
  }
  final photoParts = _clean(report['photoPartsReplaced']);
  if (photoParts.isNotEmpty) {
    replacementParts.addAll(
      photoParts
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .take(30)
          .map((line) => {'description': line}),
    );
  }
  return {
    'workType': _clean(job['workType']),
    'completedAt': completedAt,
    'reportedServiceTime': reportedTime,
    'engineerUid': engineerUid,
    'engineerName': _clean(report['engineerName']),
    'action': _first([report['workPerformed'], report['engineerRemarks']]),
    'meterReadings': {
      for (final field in fields.entries)
        if (field.key.startsWith('Meter') && _clean(field.value).isNotEmpty)
          field.key: _clean(field.value),
      if (_clean(report['photoMeterReadings']).isNotEmpty)
        'MeterTotal': _clean(report['photoMeterReadings']),
    },
    'replacementParts': replacementParts,
    'partsForReview': partsForReview,
  };
}

void showMachineHistory(
  BuildContext context, {
  required String machineId,
  required Map<String, dynamic> details,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (context) => FractionallySizedBox(
      heightFactor: .88,
      child: _MachineHistory(machineId: machineId, details: details),
    ),
  );
}

class _MachineServiceOrders extends StatelessWidget {
  const _MachineServiceOrders({required this.machineId});
  final String machineId;

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<List<Map<String, dynamic>>>(
    stream: const PrimaryDataStore().watchQuery(
      collectionPath: 'serviceCalls',
      filters: [
        {'field': 'machineId', 'operator': '==', 'value': machineId},
      ],
      orderBy: 'createdAt',
      descending: true,
      limit: 200,
    ),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Center(child: Text('Service call status is unavailable.'));
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final rows = snapshot.data!
          .where(
            (row) =>
                row['isDeleted'] != true &&
                (row['workType'] ?? 'service') != 'installation',
          )
          .toList();
      if (rows.isEmpty) {
        return const Center(
          child: Text('No service calls recorded for this machine.'),
        );
      }
      final completed = rows
          .where((row) => row['status'] == 'completed')
          .length;
      final held = rows
          .where((row) => const {'hold', 'on_hold'}.contains(row['status']))
          .length;
      final pending = rows.length - completed - held;
      final scheme = Theme.of(context).colorScheme;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Service calls', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            children: [
              Chip(
                label: Text('Pending · $pending'),
                visualDensity: VisualDensity.compact,
              ),
              Chip(
                label: Text('Completed · $completed'),
                visualDensity: VisualDensity.compact,
              ),
              Chip(
                label: Text('On hold · $held'),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          Expanded(
            child: ListView.builder(
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final row = rows[index];
                final status = row['status'] == 'completed'
                    ? 'Completed'
                    : const {'hold', 'on_hold'}.contains(row['status'])
                    ? 'On hold'
                    : 'Pending';
                final when = _historyDate(row['createdAt']);
                final issue = _first([
                  row['description'],
                  row['scope'],
                  row['issue'],
                ]);
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '${row['serviceCallNumber'] ?? row['callNumber'] ?? row['title'] ?? 'Service call'}',
                  ),
                  subtitle: Text(
                    [
                      if (issue.isNotEmpty) issue,
                      if (when != null)
                        MaterialLocalizations.of(context)
                            .formatShortDate(when.toLocal()),
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Text(
                    status,
                    style: TextStyle(
                      color: status == 'Completed'
                          ? scheme.tertiary
                          : status == 'On hold'
                          ? scheme.error
                          : scheme.primary,
                      fontWeight: FontWeight.w700,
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

class _MachineHistory extends StatelessWidget {
  const _MachineHistory({required this.machineId, required this.details});
  final String machineId;
  final Map<String, dynamic> details;

  @override
  Widget build(BuildContext context) {
    final serial = _first([
      details['machineSerialNumber'],
      details['serialNumber'],
    ]);
    final model = _first([
      details['machineModel'],
      details['model'],
      'Machine',
    ]);
    final customer = _clean(details['customerName']);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Service history',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 5),
          Text(
            [
              customer,
              model,
              if (serial.isNotEmpty) 'S/N $serial',
            ].where((v) => v.isNotEmpty).join(' · '),
          ),
          const Divider(height: 24),
          SizedBox(
            height: 210,
            child: _MachineServiceOrders(machineId: machineId),
          ),
          const Divider(height: 20),
          Expanded(
            child: StreamBuilder<List<Map<String, dynamic>>>(
              stream: const PrimaryDataStore().watchQuery(
                collectionPath: 'machines/$machineId/serviceHistory',
                orderBy: 'completedAt',
                descending: true,
                limit: 500,
              ),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(
                    child: Text(
                      'Service history is unavailable. Refresh the work order or ask your administrator.',
                    ),
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final entries = [...snapshot.data!]
                  ..sort((a, b) {
                    final aData = Map<String, dynamic>.from(
                      (a['data'] as Map?) ?? const {},
                    );
                    final bData = Map<String, dynamic>.from(
                      (b['data'] as Map?) ?? const {},
                    );
                    return _visitSortTime(bData)
                        .compareTo(_visitSortTime(aData));
                  });
                final latestService = entries.indexWhere(
                  (doc) => (doc['data'] as Map?)?['workType'] != 'installation',
                );
                if (entries.isEmpty) {
                  return const Center(
                    child: Text(
                      'No completed visits recorded for this machine.',
                    ),
                  );
                }
                return ListView.builder(
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    final entry = Map<String, dynamic>.from(
                      (entries[index]['data'] as Map?) ?? const {},
                    );
                    final type = entry['workType'] == 'installation'
                        ? 'Installation'
                        : 'Service visit';
                    final replacements =
                        entry['replacementParts'] as List? ?? [];
                    final listed = entry['partsForReview'] as List? ?? [];
                    final meters = _asMap(entry['meterReadings']);
                    final time = _visitTime(context, entry);
                    return Card(
                      child: ExpansionTile(
                        key: PageStorageKey(entries[index]['id']),
                        initiallyExpanded: index == 0 || index == latestService,
                        title: Text(
                          index == latestService
                              ? 'Last service · $time'
                              : '$type · $time',
                        ),
                        subtitle: Text(
                          '${replacements.length} part(s) replaced'
                          '${meters.isNotEmpty ? ' · Meter: ${meters['MeterTotal'] ?? meters.values.first}' : ''}',
                        ),
                        expandedCrossAxisAlignment: CrossAxisAlignment.start,
                        childrenPadding: const EdgeInsets.fromLTRB(
                          16,
                          0,
                          16,
                          14,
                        ),
                        children: [
                          if (_clean(entry['engineerName']).isNotEmpty)
                            Text('Engineer · ${entry['engineerName']}'),
                          if (_clean(entry['action']).isNotEmpty)
                            Text('Work performed · ${entry['action']}'),
                          if (meters.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              'Meter readings',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            for (final reading in meters.entries)
                              Text(
                                '${reading.key == 'MeterTotal' ? 'Total' : reading.key.replaceFirst('Meter_', '').replaceAll('_', ' ')} · ${reading.value}',
                              ),
                          ],
                          if (replacements.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              'Parts replaced',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            for (final part in replacements)
                              _PartLine(
                                part: _asMap(part),
                                icon: Icons.check_circle_outline,
                              ),
                          ],
                          if (listed.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              'Parts listed without confirmed use',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            for (final part in listed)
                              _PartLine(
                                part: _asMap(part),
                                icon: Icons.info_outline,
                              ),
                          ],
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  DateTime _visitSortTime(Map<String, dynamic> entry) {
    final stamp = entry['completedAt'];
    final fallback = _historyDate(stamp) ?? DateTime(1970);
    final match = RegExp(
      r'^(\d{1,2})/(\d{1,2})/(\d{2}|\d{4})(?: (\d{1,2}):(\d{2}))?$',
    ).firstMatch(_clean(entry['reportedServiceTime']));
    if (match == null) return fallback;
    final rawYear = int.parse(match[3]!);
    final year = rawYear < 100 ? 2000 + rawYear : rawYear;
    final month = int.parse(match[2]!);
    final day = int.parse(match[1]!);
    final hour = int.tryParse(match[4] ?? '') ?? 0;
    final minute = int.tryParse(match[5] ?? '') ?? 0;
    final time = DateTime(year, month, day, hour, minute);
    return time.month == month && time.day == day && hour < 24 && minute < 60
        ? time
        : fallback;
  }

  String _visitTime(BuildContext context, Map<String, dynamic> entry) {
    final reported = _clean(entry['reportedServiceTime']);
    if (reported.isNotEmpty) return reported;
    final stamp = entry['completedAt'];
    final date = _historyDate(stamp);
    if (date == null) return 'Time unavailable';
    final format = MaterialLocalizations.of(context);
    return '${format.formatShortDate(date)} ${format.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
  }
}

class _PartLine extends StatelessWidget {
  const _PartLine({required this.part, required this.icon});
  final Map<String, dynamic> part;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final number = _clean(part['partNumber']);
    final serial = _clean(part['serialNumber']);
    final quantity = _clean(part['quantityUsed']);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              [
                _first([part['description'], 'Part']),
                if (number.isNotEmpty) '#$number',
                if (serial.isNotEmpty) 'S/N $serial',
                if (quantity.isNotEmpty) 'Qty $quantity',
              ].join(' · '),
            ),
          ),
        ],
      ),
    );
  }
}

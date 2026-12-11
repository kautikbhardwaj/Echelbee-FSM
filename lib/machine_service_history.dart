import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'customer_directory.dart';
import 'work_order_policy.dart';

String _clean(Object? value) => value is String ? value.trim() : '';
String _first(Iterable<Object?> values) =>
    values.map(_clean).firstWhere((v) => v.isNotEmpty, orElse: () => '');
String _normalized(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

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
  final machines = database.collection('machines');
  final serial = _clean(details['serialNumber']);
  final key = _normalized(serial);
  final modelKey = _normalized(_clean(details['model']));
  final siteKey = _normalized(_clean(details['siteAddress']));
  final preferredKey = _clean(preferredId);
  final matches = await machines
      .where('customerId', isEqualTo: customerId)
      .get();
  if (matches.docs.any(
    (doc) => doc.id == preferredKey && doc.data()['isDeleted'] == true,
  )) {
    throw StateError('This machine is in Trash. Restore it before linking it.');
  }
  final serialMatches = key.isEmpty
      ? <QueryDocumentSnapshot<Map<String, dynamic>>>[]
      : matches.docs
            .where(
              (doc) => _normalized(_clean(doc.data()['serialNumber'])) == key,
            )
            .toList();
  final active = matches.docs
      .where((doc) => doc.data()['isDeleted'] != true)
      .toList();
  final preferred = active.where((doc) => doc.id == preferredKey).firstOrNull;
  final weakMatches = modelKey.isEmpty
      ? <QueryDocumentSnapshot<Map<String, dynamic>>>[]
      : active.where((doc) {
          final data = doc.data();
          return _clean(data['serialNumber']).isEmpty &&
              _normalized(_clean(data['model'])) == modelKey &&
              (siteKey.isEmpty ||
                  _normalized(_clean(data['siteAddress'])) == siteKey);
        }).toList();
  final reusableWeakMatch = weakMatches.length == 1 ? weakMatches.single : null;
  final identity = key.isNotEmpty
      ? 'serial:$key'
      : preferredKey.isNotEmpty
      ? 'source:$preferredKey'
      : 'new:${DateTime.now().microsecondsSinceEpoch}';
  final encoded = base64Url
      .encode(utf8.encode('$customerId\u0000$identity'))
      .replaceAll('=', '');
  final fallback = key.isNotEmpty
      ? machines.doc('serial_$encoded')
      : preferredKey.isNotEmpty
      ? machines.doc('asset_$encoded')
      : machines.doc();
  final ref =
      preferred?.reference ??
      reusableWeakMatch?.reference ??
      active.where((doc) => doc.id == fallback.id).firstOrNull?.reference ??
      fallback;
  await database.runTransaction((transaction) async {
    final data = (await transaction.get(ref)).data();
    if (data?['isDeleted'] == true ||
        serialMatches.any((doc) => doc.data()['isDeleted'] == true)) {
      throw StateError(
        'This machine is in Trash. Restore it before linking it.',
      );
    }
    final serviceMode = _clean(details['serviceMode']);
    transaction.set(ref, {
      'customerId': customerId,
      for (final field in details.entries)
        if (field.value != null &&
            (field.value is! String || _clean(field.value).isNotEmpty))
          field.key: field.value,
      'serialKey': key,
      'serviceMode': const {'amc', 'on_call'}.contains(serviceMode)
          ? serviceMode
          : _clean(data?['serviceMode']).isNotEmpty
          ? data!['serviceMode']
          : 'on_call',
      'status': data?['status'] ?? 'installed',
      'isDeleted': false,
      'createdByUid': data?['createdByUid'] ?? administratorUid,
      'createdAt': data?['createdAt'] ?? FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  });
  return ref;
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
      if (model.isNotEmpty) 'model': model,
      if (const {'amc', 'on_call'}.contains(serviceMode))
        'serviceMode': serviceMode,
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

class _MachineHistory extends StatelessWidget {
  const _MachineHistory({required this.machineId, required this.details});
  final String machineId;
  final Map<String, dynamic> details;

  @override
  Widget build(BuildContext context) {
    final machine = FirebaseFirestore.instance
        .collection('machines')
        .doc(machineId);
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
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: machine
                  .collection('serviceHistory')
                  .orderBy('completedAt', descending: true)
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(
                    child: Text(
                      'Service history is unavailable. Refresh the work order or ask your administrator.',
                    ),
                  );
                }
                if (!snapshot.hasData)
                  return const Center(child: CircularProgressIndicator());
                final entries = snapshot.data!.docs.toList()
                  ..sort(
                    (a, b) =>
                        _visitSortTime(b.data())
                            .compareTo(_visitSortTime(a.data())),
                  );
                final latestService = entries.indexWhere(
                  (doc) => doc.data()['workType'] != 'installation',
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
                    final entry = entries[index].data();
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
                        key: PageStorageKey(entries[index].id),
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
    final fallback = stamp is Timestamp ? stamp.toDate() : DateTime(1970);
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
    if (stamp is! Timestamp) return 'Time unavailable';
    final date = stamp.toDate();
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

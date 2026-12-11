import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fsm/machine_service_history.dart';

void main() {
  final reportedAt = Timestamp.fromDate(DateTime.utc(2026, 11, 28, 10));

  test('uses intake serial and organization when the report disagrees', () {
    final identity = machineIdentity({
      'customerName': 'Jaipur Office',
      'address': 'Mahaveer Nagar',
      'location': 'Jaipur',
      'machineModel': 'IM 2500',
      'machineSerialNumber': 'M-001',
      'reportData': {
        'templateValues': {
          'CustomerName': 'Edited report name',
          'MachineSerialNumber': 'M-002',
        },
      },
    });

    expect(identity, {
      'customerName': 'Jaipur Office',
      'address': 'Mahaveer Nagar',
      'machineModel': 'IM 2500',
      'machineSerialNumber': 'M-001',
    });
  });

  test('older reports recover missing machine details from the PDF fields', () {
    final identity = machineIdentity({
      'reportData': {
        'templateValues': {
          'CustomerName': 'Legacy organization',
          'FullAddress': 'Legacy office',
          'Model': 'IM 3000',
          'MachineSerialNumber': ' Z9 ',
        },
      },
    });

    expect(identity['customerName'], 'Legacy organization');
    expect(identity['address'], 'Legacy office');
    expect(identity['machineModel'], 'IM 3000');
    expect(identity['machineSerialNumber'], 'Z9');
  });

  test('digital history keeps meters and confirmed replacements apart from parts only listed', () {
    final entry = machineHistoryEntry(
      job: {'workType': 'service'},
      engineerUid: 'engineer-a',
      completedAt: reportedAt,
      report: {
        'engineerName': 'Engineer A',
        'workPerformed': 'Replaced the feed roller.',
        'customerSignatureBase64': 'private-signature-data',
        'templateValues': {
          'CompletedDate': '28/11/26',
          'CompletedTime': '15:30',
          'MeterTotal': '25491',
          'Meter_MFPBW_CPR': '25000',
          'SparePart1Description': 'Feed roller',
          'SparePart1PartNumber': 'R-100',
          'SparePart1SerialNumber': 'P-001',
          'SparePart1QuantityUsed': '1',
          'SparePart2Description': 'Sensor',
          'SparePart2QuantityRequired': '1',
        },
      },
    );

    expect(entry['reportedServiceTime'], '28/11/26 15:30');
    expect(entry['completedAt'], reportedAt);
    expect(entry['meterReadings'], {
      'MeterTotal': '25491',
      'Meter_MFPBW_CPR': '25000',
    });
    expect(entry['replacementParts'], [
      {
        'description': 'Feed roller',
        'partNumber': 'R-100',
        'serialNumber': 'P-001',
        'quantityUsed': '1',
      },
    ]);
    expect(entry['partsForReview'], [
      {'description': 'Sensor'},
    ]);
    expect(entry.containsKey('customerSignatureBase64'), isFalse);
  });

  test(
    'photo uploads retain the manually recorded meters and replacements',
    () {
      final entry = machineHistoryEntry(
        job: {'workType': 'service'},
        engineerUid: 'engineer-b',
        completedAt: reportedAt,
        report: {
          'photoPartsReplaced': 'Drum unit\n\n Cleaning blade ',
          'photoMeterReadings': '40215',
          'engineerRemarks': 'Installed both replacement parts.',
        },
      );

      expect(entry['completedAt'], reportedAt);
      expect(entry['meterReadings'], {'MeterTotal': '40215'});
      expect(entry['replacementParts'], [
        {'description': 'Drum unit'},
        {'description': 'Cleaning blade'},
      ]);
    },
  );
}

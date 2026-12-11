import 'dart:convert';
import 'dart:io';

import 'package:fsm/field_report_templates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'loads the complete supplied service and installation field maps',
    () async {
      final installation = await FieldReportTemplate.load('installation');
      final service = await FieldReportTemplate.load('service');

      expect(installation.fields, hasLength(49));
      expect(service.fields, hasLength(131));
      for (final template in [installation, service]) {
        for (final field in template.fields) {
          expect(field.left, greaterThanOrEqualTo(0));
          expect(field.top, greaterThanOrEqualTo(0));
          expect(field.width, greaterThan(0));
          expect(field.height, greaterThan(0));
          expect(
            field.left + field.width,
            lessThanOrEqualTo(template.width + 0.1),
          );
          expect(
            field.top + field.height,
            lessThanOrEqualTo(template.height + 0.1),
          );
        }
      }
    },
  );

  test('generates a one-page template PDF for both work types', () async {
    final service = await FieldReportTemplate.load('service');
    final installation = await FieldReportTemplate.load('installation');
    final serviceBytes = await buildFieldReportPdf(
      template: service,
      values: const {
        'CustomerName': 'SYNTHETIC CUSTOMER',
        'SymptomDescription': 'Synthetic paper feed issue',
        'ActionDescription': 'Synthetic test: cleaned paper path',
        'EngineerTechnicianNumber': 'QA-ENG-001',
      },
      checkValues: const {'ServiceEntry1Inc': true},
      customerSignature: null,
      engineerSignature: null,
      physicalSignaturePending: true,
    );
    final installationBytes = await buildFieldReportPdf(
      template: installation,
      values: const {
        'CustomerName': 'SYNTHETIC CUSTOMER',
        'Model': 'SYNTHETIC MODEL',
        'MachineSerialNumber': 'SYNTHETIC-SERIAL',
      },
      checkValues: const {'CVTStabilizerPresent': true},
      customerSignature: null,
      engineerSignature: null,
      physicalSignaturePending: true,
    );

    expect(ascii.decode(serviceBytes.sublist(0, 5)), '%PDF-');
    expect(ascii.decode(installationBytes.sublist(0, 5)), '%PDF-');
    expect(serviceBytes.length, greaterThan(100000));
    expect(installationBytes.length, greaterThan(100000));

    final outputDirectory = Platform.environment['FSM_PHASE2_QA_OUTPUT'];
    if (outputDirectory != null && outputDirectory.isNotEmpty) {
      final directory = Directory(outputDirectory)..createSync(recursive: true);
      File('${directory.path}/synthetic_service_report.pdf')
          .writeAsBytesSync(serviceBytes);
      File('${directory.path}/synthetic_installation_report.pdf')
          .writeAsBytesSync(installationBytes);
    }
  });
}



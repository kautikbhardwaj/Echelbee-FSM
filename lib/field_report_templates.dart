import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

const _reportMapAsset = 'assets/report_templates/report_field_maps.json';

class FieldReportTemplateField {
  const FieldReportTemplateField({
    required this.name,
    required this.label,
    required this.group,
    required this.type,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    required this.multiline,
    required this.maxLength,
  });

  final String name;
  final String label;
  final String group;
  final String type;
  final double left;
  final double top;
  final double width;
  final double height;
  final bool multiline;
  final int maxLength;

  factory FieldReportTemplateField.fromJson(Map<String, dynamic> json) =>
      FieldReportTemplateField(
        name: json['name'] as String,
        label: json['label'] as String,
        group: json['group'] as String,
        type: json['type'] as String,
        left: (json['left'] as num).toDouble(),
        top: (json['top'] as num).toDouble(),
        width: (json['width'] as num).toDouble(),
        height: (json['height'] as num).toDouble(),
        multiline: json['multiline'] as bool? ?? false,
        maxLength: json['maxLength'] as int? ?? 0,
      );
}

class FieldReportTemplate {
  const FieldReportTemplate({
    required this.id,
    required this.width,
    required this.height,
    required this.backgroundAsset,
    required this.fields,
  });

  final String id;
  final double width;
  final double height;
  final String backgroundAsset;
  final List<FieldReportTemplateField> fields;

  static Future<FieldReportTemplate> load(String workType) async {
    final templateId = workType == 'installation' ? 'installation' : 'service';
    final decoded = jsonDecode(await rootBundle.loadString(_reportMapAsset));
    final source =
        (decoded as Map<String, dynamic>)[templateId] as Map<String, dynamic>;
    final fields = (source['fields'] as List<dynamic>)
        .map(
          (field) =>
              FieldReportTemplateField.fromJson(field as Map<String, dynamic>),
        )
        .toList(growable: false);
    return FieldReportTemplate(
      id: '${templateId}_v1',
      width: (source['width'] as num).toDouble(),
      height: (source['height'] as num).toDouble(),
      backgroundAsset: templateId == 'installation'
          ? 'assets/report_templates/installation_background-1.jpg'
          : 'assets/report_templates/service_background-1.jpg',
      fields: fields,
    );
  }
}

Future<Uint8List> buildFieldReportPdf({
  required FieldReportTemplate template,
  required Map<String, String> values,
  required Map<String, bool> checkValues,
  required Uint8List? customerSignature,
  Uint8List? machineWorkingSignature,
  required Uint8List? engineerSignature,
  Uint8List? trainingOneSignature,
  Uint8List? trainingTwoSignature,
  required bool physicalSignaturePending,
}) async {
  final backgroundData = await rootBundle.load(template.backgroundAsset);
  final background = pw.MemoryImage(
    backgroundData.buffer.asUint8List(
      backgroundData.offsetInBytes,
      backgroundData.lengthInBytes,
    ),
  );
  final customerImage = customerSignature == null
      ? null
      : pw.MemoryImage(customerSignature);
  final machineWorkingImage = machineWorkingSignature == null
      ? null
      : pw.MemoryImage(machineWorkingSignature);
  final engineerImage = engineerSignature == null
      ? null
      : pw.MemoryImage(engineerSignature);
  final trainingOneImage = trainingOneSignature == null
      ? null
      : pw.MemoryImage(trainingOneSignature);
  final trainingTwoImage = trainingTwoSignature == null
      ? null
      : pw.MemoryImage(trainingTwoSignature);

  final overlays = <pw.Widget>[
    pw.Positioned.fill(child: pw.Image(background, fit: pw.BoxFit.fill)),
  ];

  for (final field in template.fields) {
    final customerSignField = _customerSignatureFields.contains(field.name);
    final machineWorkingSignField = field.name == 'MachineWorkingSignature';
    final engineerSignField = field.name == 'EngineerTechnicianSignature';
    final trainingOneSignField = field.name == 'Training1Signature';
    final trainingTwoSignField = field.name == 'Training2Signature';
    if (field.type == 'checkbox') {
      if (checkValues[field.name] == true) {
        overlays.add(
          _positioned(
            field,
            pw.Center(
              child: pw.Text(
                'X',
                style: pw.TextStyle(
                  fontSize: math.min(9, math.max(5, field.height * .75)),
                  fontWeight: pw.FontWeight.bold,
                  color: const PdfColor.fromInt(0xFF173D3A),
                ),
              ),
            ),
          ),
        );
      }
      continue;
    }

    final signatureImage = customerSignField
        ? customerImage
        : (machineWorkingSignField
              ? machineWorkingImage
              : (engineerSignField
                    ? engineerImage
                    : (trainingOneSignField
                          ? trainingOneImage
                          : (trainingTwoSignField ? trainingTwoImage : null))));
    if (signatureImage != null) {
      overlays.add(
        _positioned(
          field,
          pw.Padding(
            padding: const pw.EdgeInsets.all(1),
            child: pw.Image(signatureImage, fit: pw.BoxFit.contain),
          ),
        ),
      );
      continue;
    }

    if ((customerSignField || machineWorkingSignField) &&
        physicalSignaturePending) {
      overlays.add(
        _positioned(
          field,
          pw.Center(
            child: pw.Text(
              'PHYSICAL SIGNATURE PENDING',
              maxLines: 1,
              style: const pw.TextStyle(
                fontSize: 5,
                color: PdfColors.deepOrange,
              ),
            ),
          ),
        ),
      );
      continue;
    }

    final text = (values[field.name] ?? '').trim();
    if (text.isEmpty) continue;
    overlays.add(_positioned(field, _fieldText(field, text)));
  }

  final document = pw.Document();
  document.addPage(
    pw.Page(
      pageFormat: PdfPageFormat(template.width, template.height, marginAll: 0),
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.Stack(children: overlays),
    ),
  );
  return Uint8List.fromList(await document.save());
}

const _customerSignatureFields = <String>{
  'CustomerSignatureAndSeal',
  'CustomerApprovalSignature',
};

pw.Widget _positioned(FieldReportTemplateField field, pw.Widget child) =>
    pw.Positioned(
      left: field.left,
      top: field.top,
      child: pw.SizedBox(
        width: field.width,
        height: field.height,
        child: child,
      ),
    );

pw.Widget _fieldText(FieldReportTemplateField field, String text) {
  final lines = field.multiline ? 4 : 1;
  final baseSize = math.min(8.0, math.max(4.0, field.height * .58));
  final capacity = math.max(
    1,
    (field.width * lines / (baseSize * .52)).floor(),
  );
  final displayed = text.length > capacity
      ? '${text.substring(0, math.max(0, capacity - 3))}...'
      : text;
  return pw.Padding(
    padding: const pw.EdgeInsets.symmetric(horizontal: 1, vertical: .5),
    child: pw.Align(
      alignment: field.multiline
          ? pw.Alignment.topLeft
          : pw.Alignment.centerLeft,
      child: pw.Text(
        displayed,
        maxLines: lines,
        style: pw.TextStyle(
          fontSize: baseSize,
          color: const PdfColor.fromInt(0xFF173D3A),
        ),
      ),
    ),
  );
}

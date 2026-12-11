import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';

import 'pdf_open_native.dart'
    if (dart.library.js_interop) 'pdf_open_web.dart'
    as platform;

Future<void> saveAndOfferPdf(
  BuildContext context, {
  required String name,
  required Uint8List bytes,
}) async {
  final saved = await FileSaver.instance.saveToDownloads(
    name: name,
    bytes: bytes,
    fileExtension: 'pdf',
    mimeType: MimeType.pdf,
    subfolder: 'EchElBeeFSM',
  );
  if (saved == null) throw StateError('The PDF download did not finish.');
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('PDF downloaded'),
      content: Text('$name.pdf'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Done'),
        ),
        FilledButton.icon(
          icon: const Icon(Icons.open_in_new),
          label: const Text('Open PDF'),
          onPressed: () async {
            Navigator.of(dialogContext).pop();
            bool opened;
            try {
              opened = await platform.openPdf(saved, bytes);
            } catch (_) {
              opened = false;
            }
            if (!opened && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Could not open the PDF. The file is in Downloads.',
                  ),
                ),
              );
            }
          },
        ),
      ],
    ),
  );
}

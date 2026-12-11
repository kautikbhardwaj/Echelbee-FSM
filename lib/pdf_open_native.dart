import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

Future<bool> openPdf(String saved, Uint8List _) async {
  if (defaultTargetPlatform == TargetPlatform.android) {
    return await const MethodChannel('in.echelbee.fsm/documents')
            .invokeMethod<bool>('openPdf', saved) ??
        false;
  }
  return launchUrl(Uri.file(saved));
}

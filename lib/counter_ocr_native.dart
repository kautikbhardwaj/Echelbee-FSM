import 'dart:typed_data';

import 'package:flutter/services.dart';

Future<Map<String, dynamic>> recognizeCounter(Uint8List bytes) async =>
    Map<String, dynamic>.from(
      (await const MethodChannel(
            'in.echelbee.fsm/counterCapture',
          ).invokeMapMethod<String, dynamic>('recognize', {'bytes': bytes})) ??
          {},
    );

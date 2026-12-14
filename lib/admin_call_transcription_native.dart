import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:whisper_ggml/whisper_ggml.dart';

/// Android-only bridge for transcribing recordings that the phone's own
/// recorder has already saved. Audio stays in the app cache and is never
/// uploaded; only the resulting transcript and call metadata are stored.
class AdminCallTranscriptionPanel extends StatefulWidget {
  const AdminCallTranscriptionPanel({
    super.key,
    required this.administratorUid,
    required this.excludedNumbers,
  });

  final String administratorUid;
  final Set<String> excludedNumbers;

  @override
  State<AdminCallTranscriptionPanel> createState() =>
      _AdminCallTranscriptionPanelState();
}

class _AdminCallTranscriptionPanelState
    extends State<AdminCallTranscriptionPanel> {
  static const _native = MethodChannel('in.echelbee.fsm/adminCallIntake');
  static const _model = WhisperModel.base;

  final _whisper = WhisperController();
  Map<String, dynamic>? _folder;
  bool _modelReady = false;
  bool _busy = false;
  bool _autoEnabled = false;
  double? _downloadProgress;
  int? _transcriptionProgress;
  String _status = 'Choose the phone recorder folder to begin.';
  final Set<String> _processing = <String>{};

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  @override
  void initState() {
    super.initState();
    if (_isAndroid) {
      _native.setMethodCallHandler(_onNativeEvent);
      unawaited(_loadSetup());
    }
  }

  Future<void> _loadSetup() async {
    try {
      final folder = await _native.invokeMapMethod<String, dynamic>(
        'getRecordingFolder',
      );
      final modelPath = await _whisper.getPath(_model);
      final modelFile = File(modelPath);
      final ready =
          await modelFile.exists() && await modelFile.length() > 100000000;
      if (!mounted) return;
      setState(() {
        _folder = folder;
        _modelReady = ready;
        _status = folder == null
            ? 'Choose the phone recorder folder to begin.'
            : ready
            ? 'Ready. New recordings will be transcribed on this phone.'
            : 'Folder connected. Download the free offline speech model once.';
      });
      if (folder != null && ready) await _drainPendingCalls();
    } on PlatformException catch (error) {
      if (mounted)
        setState(() {
          _status = error.message ?? 'Phone setup failed.';
        });
    }
  }

  Future<void> _chooseFolder() async {
    setState(() {
      _busy = true;
    });
    try {
      final folder = await _native.invokeMapMethod<String, dynamic>(
        'pickRecordingFolder',
      );
      if (!mounted) return;
      setState(() {
        _folder = folder;
        _status = folder == null
            ? 'No folder selected. Choose the folder where the phone saves call recordings.'
            : 'Folder connected: ${folder['name'] ?? 'Call recordings'}';
      });
      if (folder != null && _modelReady) await _drainPendingCalls();
    } on PlatformException catch (error) {
      if (mounted)
        setState(() {
          _status = error.message ?? 'Could not connect that folder.';
        });
    } finally {
      if (mounted)
        setState(() {
          _busy = false;
        });
    }
  }

  Future<void> _downloadModel() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _downloadProgress = 0;
      _status = 'Downloading the multilingual offline model…';
    });
    IOSink? sink;
    File? modelFile;
    HttpClient? client;
    try {
      final modelPath = await _whisper.getPath(_model);
      modelFile = File(modelPath);
      await modelFile.parent.create(recursive: true);
      client = HttpClient();
      final request = await client.getUrl(_model.modelUri);
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('Model download failed (${response.statusCode}).');
      }
      final total = response.contentLength;
      var received = 0;
      sink = modelFile.openWrite();
      await for (final chunk in response) {
        sink.add(chunk);
        received += chunk.length;
        if (mounted && total > 0) {
          setState(() {
            _downloadProgress = received / total;
          });
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (!await modelFile.exists() || await modelFile.length() < 1000000) {
        throw const FormatException('The downloaded model file is incomplete.');
      }
      if (mounted) {
        setState(() {
          _modelReady = true;
          _downloadProgress = 1;
          _status = 'Offline model ready. Audio will stay on this phone.';
        });
      }
      await _drainPendingCalls();
    } catch (error) {
      await sink?.close();
      if (modelFile != null && await modelFile.exists()) {
        await modelFile.delete();
      }
      if (mounted)
        setState(() {
          _status = 'Model download failed: $error';
        });
    } finally {
      client?.close(force: true);
      if (mounted)
        setState(() {
          _busy = false;
        });
    }
  }

  Future<void> _enableAutomaticProcessing() async {
    if (_folder == null || !_modelReady || _busy) return;
    setState(() {
      _busy = true;
    });
    try {
      final granted = await _native.invokeMapMethod<String, dynamic>(
        'requestCallIntakePermissions',
      );
      if (granted?['granted'] != true) {
        if (mounted) {
          setState(() {
            _status = 'Allow phone state and call history access to match a saved recording with its call details.';
          });
        }
        return;
      }
      final started = await _native.invokeMethod<bool>('startCallIntake');
      if (mounted) {
        setState(() {
          _autoEnabled = started == true;
          _status = started == true
              ? 'Automatic processing is on while Ech El Bee FSM remains active. The phone recorder must save the call file.'
              : 'Automatic call detection could not start.';
        });
      }
      await _drainPendingCalls();
    } on PlatformException catch (error) {
      if (mounted)
        setState(() {
          _status = error.message ?? 'Could not enable call processing.';
        });
    } finally {
      if (mounted)
        setState(() {
          _busy = false;
        });
    }
  }

  Future<void> _disableAutomaticProcessing() async {
    try {
      await _native.invokeMethod<bool>('stopCallIntake');
    } on PlatformException {
      // The UI still turns off; a later app start can re-register the listener.
    }
    if (mounted) {
      setState(() {
        _autoEnabled = false;
        _status = 'Automatic post-call detection is off.';
      });
    }
  }

  Future<void> _onNativeEvent(MethodCall call) async {
    if (call.method != 'callEnded' || call.arguments is! Map) return;
    await _processEndedCall(Map<String, dynamic>.from(call.arguments as Map));
  }

  Future<void> _drainPendingCalls() async {
    if (!_isAndroid || _folder == null || !_modelReady || _busy) return;
    try {
      final pending =
          await _native.invokeListMethod<dynamic>('getPendingCalls') ??
          const <dynamic>[];
      for (final item in pending) {
        if (item is Map) {
          await _processEndedCall(Map<String, dynamic>.from(item));
        }
      }
    } on PlatformException catch (error) {
      if (mounted)
        setState(() {
          _status = error.message ?? 'Could not check pending calls.';
        });
    }
  }

  Future<void> _processEndedCall(Map<String, dynamic> call) async {
    final callKey = '${call['callKey'] ?? ''}';
    if (callKey.isEmpty ||
        _processing.contains(callKey) ||
        _folder == null ||
        !_modelReady) {
      return;
    }
    _processing.add(callKey);
    if (mounted) {
      setState(() {
        _busy = true;
        _status = 'Looking for the phone recorder file…';
      });
    }
    String? temporaryAudioPath;
    try {
      Map<String, dynamic>? recording;
      for (var attempt = 0; attempt < 6; attempt++) {
        if (attempt > 0) await Future<void>.delayed(const Duration(seconds: 8));
        final recordings =
            await _native.invokeListMethod<dynamic>('listCallRecordings') ??
            const <dynamic>[];
        final callAt = _intValue(call['callAtMs']);
        final candidates =
            recordings
                .whereType<Map>()
                .map((entry) => Map<String, dynamic>.from(entry))
                .where((entry) => _isSupportedAudio('${entry['name'] ?? ''}'))
                .where((entry) {
                  final modified = _intValue(entry['modifiedAtMs']);
                  return modified <= 0 ||
                      modified >=
                          callAt - const Duration(minutes: 3).inMilliseconds;
                })
                .toList()
              ..sort(
                (a, b) =>
                    _intValue(b['modifiedAtMs'])
                        .compareTo(_intValue(a['modifiedAtMs'])),
              );
        if (candidates.isNotEmpty) {
          recording = candidates.first;
          break;
        }
      }
      if (recording == null) {
        await _saveCallWithoutAudio(call);
        if (mounted)
          setState(() {
            _status = 'Call details saved. No recording appeared yet; this call stays pending so it can be checked again.';
          });
        return;
      }

      final phone = _normalPhone('${call['phoneNumber'] ?? ''}');
      final excluded = widget.excludedNumbers.contains(phone);
      if (excluded) {
        await _saveCallWithoutAudio(call, excluded: true, recording: recording);
        await _acknowledge(callKey);
        if (mounted)
          setState(() {
            _status = 'Excluded number saved under Other; its recording was not opened or transcribed.';
          });
        return;
      }

      final copied = await _native.invokeMapMethod<String, dynamic>(
        'copyCallRecordingToCache',
        {'uri': recording['uri']},
      );
      final audioPath = copied?['path'] as String?;
      if (audioPath == null || audioPath.isEmpty) {
        throw StateError('The selected recording could not be read.');
      }
      temporaryAudioPath = audioPath;
      if (mounted)
        setState(() {
          _status = 'Transcribing in English/Hindi on this phone…';
        });
      final result = await _whisper.transcribe(
        model: _model,
        audioPath: audioPath,
        lang: 'auto',
        withSegments: true,
        keepModelLoaded: false,
        onProgress: (percent) {
          if (mounted)
            setState(() {
              _transcriptionProgress = percent;
            });
        },
      );
      final transcript = result?.transcription.text.trim() ?? '';
      if (transcript.isEmpty) {
        throw StateError(
          'Whisper did not return a transcript for this recording.',
        );
      }
      await _saveTranscribedCall(call, recording, transcript);
      await _acknowledge(callKey);
      if (mounted) {
        setState(() {
          _transcriptionProgress = null;
          _status = 'Transcript saved to the call dashboard. Audio stayed on this phone.';
        });
      }
    } catch (error) {
      if (mounted)
        setState(() {
          _status = 'Call is still pending: $error';
        });
    } finally {
      if (temporaryAudioPath != null) {
        try {
          await File(temporaryAudioPath).delete();
        } on FileSystemException {
          // Android may already have cleared the temporary cache file.
        }
      }
      _processing.remove(callKey);
      if (mounted)
        setState(() {
          _busy = false;
        });
    }
  }

  Future<void> _saveCallWithoutAudio(
    Map<String, dynamic> call, {
    bool excluded = false,
    Map<String, dynamic>? recording,
  }) async {
    final callKey = '${call['callKey']}';
    final ref = FirebaseFirestore.instance
        .collection('adminPhoneCalls')
        .doc(_documentId(callKey));
    final existing = await ref.get();
    if (existing.exists &&
        existing.data()?['analysisStatus'] != 'recording_missing') {
      return;
    }
    await ref.set({
      ..._callFields(call),
      'recordClass': excluded ? 'other' : 'analyzed',
      'category': excluded ? 'other' : 'other',
      'summary': '',
      'analysisStatus': excluded ? 'excluded' : 'recording_missing',
      'autoCaptured': true,
      if (recording != null) 'recordingName': '${recording['name'] ?? ''}',
      'recordedByUid': widget.administratorUid,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> _saveTranscribedCall(
    Map<String, dynamic> call,
    Map<String, dynamic> recording,
    String transcript,
  ) async {
    final ref = FirebaseFirestore.instance
        .collection('adminPhoneCalls')
        .doc(_documentId('${call['callKey']}'));
    final existing = await ref.get();
    if (existing.exists &&
        existing.data()?['analysisStatus'] != 'recording_missing') {
      return;
    }
    final concise = transcript.length <= 500
        ? transcript
        : '${transcript.substring(0, 500)}…';
    await ref.set({
      ..._callFields(call),
      'recordClass': 'analyzed',
      'category': _guessCategory(transcript),
      'summary': concise,
      'transcript': transcript.length <= 90000
          ? transcript
          : transcript.substring(0, 90000),
      'transcriptLanguage': 'auto',
      'transcriptionModel': 'whisper-base-multilingual',
      'analysisStatus': 'transcribed',
      'recordingName': '${recording['name'] ?? ''}'.substring(
        0,
        '${recording['name'] ?? ''}'.length.clamp(0, 180).toInt(),
      ),
      'recordingSizeBytes': _intValue(recording['sizeBytes']),
      'autoCaptured': true,
      'recordedByUid': widget.administratorUid,
      'createdAt': FieldValue.serverTimestamp(),
      'transcribedAt': FieldValue.serverTimestamp(),
    });
  }

  Map<String, dynamic> _callFields(Map<String, dynamic> call) {
    final callAt = DateTime.fromMillisecondsSinceEpoch(
      _intValue(call['callAtMs']),
    );
    return {
      'phoneNumber': _normalPhone('${call['phoneNumber'] ?? ''}'),
      'contactName': '${call['contactName'] ?? ''}'.trim(),
      'direction': call['direction'] == 'outgoing' ? 'outgoing' : 'incoming',
      'durationSeconds': _intValue(call['durationSeconds']).clamp(0, 86400),
      'callAt': Timestamp.fromDate(callAt),
    };
  }

  Future<void> _acknowledge(String callKey) async {
    await _native.invokeMethod<void>('acknowledgeCall', {'callKey': callKey});
  }

  @override
  void dispose() {
    if (_isAndroid) {
      _native.setMethodCallHandler(null);
      unawaited(_native.invokeMethod<void>('stopCallIntake'));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_isAndroid) {
      return const _ProcessingCard(
        icon: Icons.phone_android_outlined,
        title: 'Free call transcription runs on the Android phone',
        message: 'Connect the phone recorder folder and download the offline model in the Android app. Transcripts will appear here after syncing.',
      );
    }
    final folderName = '${_folder?['name'] ?? 'No folder selected'}';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.transcribe_outlined),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Free on-device call transcription',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                if (_autoEnabled)
                  const Chip(
                    avatar: Icon(Icons.radio_button_checked, size: 16),
                    label: Text('Auto detection on'),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'The phone’s own dialer must save call audio. This app does not record calls. Audio is transcribed on this phone; only call details and transcript are saved to the portal.',
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : _chooseFolder,
                  icon: const Icon(Icons.folder_open_outlined),
                  label: Text(folderName),
                ),
                if (!_modelReady)
                  FilledButton.icon(
                    onPressed: _busy ? null : _downloadModel,
                    icon: const Icon(Icons.download_outlined),
                    label: Text(
                      _downloadProgress == null
                          ? 'Download model · ~142 MB'
                          : 'Downloading ${((_downloadProgress ?? 0) * 100).round()}%',
                    ),
                  ),
                if (_modelReady && !_autoEnabled)
                  FilledButton.icon(
                    onPressed: _busy || _folder == null
                        ? null
                        : _enableAutomaticProcessing,
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Enable post-call processing'),
                  ),
                if (_autoEnabled)
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _disableAutomaticProcessing,
                    icon: const Icon(Icons.stop_circle_outlined),
                    label: const Text('Turn off'),
                  ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _drainPendingCalls,
                  icon: const Icon(Icons.sync),
                  label: const Text('Check pending calls'),
                ),
              ],
            ),
            if (_busy) ...[
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value:
                    _downloadProgress ??
                    (_transcriptionProgress == null
                        ? null
                        : _transcriptionProgress! / 100),
              ),
            ],
            const SizedBox(height: 8),
            Text(_status, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 4),
            Text(
              'English/Hindi are auto-detected. Keep the Calls dashboard open for automatic call-end detection; if Android stops the app, reopen it and check pending calls.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

bool _isSupportedAudio(String name) => const {
  '.m4a',
  '.mp3',
  '.3gp',
  '.amr',
  '.wav',
  '.aac',
  '.ogg',
  '.opus',
  '.mp4',
}.any(name.toLowerCase().endsWith);

String _normalPhone(String phone) => phone.replaceAll(RegExp(r'[^0-9+]'), '');

int _intValue(dynamic value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;

String _documentId(String value) =>
    base64Url.encode(utf8.encode(value)).replaceAll('=', '');

String _guessCategory(String transcript) {
  final text = transcript.toLowerCase();
  if (RegExp(
        r'\b(service|repair|toner|printer|machine|complaint|error|issue)\b',
      ).hasMatch(text) ||
      [
        'सेवा',
        'मरम्मत',
        'टोनर',
        'प्रिंटर',
        'मशीन',
        'शिकायत',
        'खराब',
      ].any(text.contains)) {
    return 'service';
  }
  if (RegExp(r'\b(install|installation|installing|setup)\b').hasMatch(text)) {
    return 'installation';
  }
  if (RegExp(r'\b(quotation|quote|price|purchase|buy|sale|sales)\b')
          .hasMatch(text) ||
      ['कोटेशन', 'कीमत', 'खरीद', 'बिक्री', 'रेट'].any(text.contains)) {
    return 'sales';
  }
  if (RegExp(r'\b(requirement|proposal|new work|project|need)\b')
          .hasMatch(text) ||
      ['जरूरत', 'आवश्यकता', 'प्रस्ताव', 'नया काम'].any(text.contains)) {
    return 'requirement';
  }
  if (RegExp(r'\b(payment|invoice|salary|account|bill)\b').hasMatch(text)) {
    return 'accounts';
  }
  if (['भुगतान', 'बिल', 'वेतन', 'खाता'].any(text.contains)) {
    return 'accounts';
  }
  return 'other';
}

class _ProcessingCard extends StatelessWidget {
  const _ProcessingCard({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(message),
    ),
  );
}

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import 'counter_ocr.dart';
import 'counter_parser.dart';
import 'fsm_backend.dart';
import 'workflow_portal.dart';
import 'workflow_insights.dart';

const _counterChannel = MethodChannel('in.echelbee.fsm/counterCapture');

class CounterCollectionPage extends StatefulWidget {
  const CounterCollectionPage({super.key, this.machine});
  final Map<String, dynamic>? machine;
  @override
  State<CounterCollectionPage> createState() => _CounterCollectionPageState();
}

class _CounterCollectionPageState extends State<CounterCollectionPage> {
  final _raw = TextEditingController(),
      _serial = TextEditingController(),
      _model = TextEditingController(),
      _organization = TextEditingController(),
      _correction = TextEditingController();
  final Map<String, TextEditingController> _counters = {};
  final List<Uint8List> _photos = [];
  String _brand = 'UNIDENTIFIED', _status = '';
  bool _busy = false, _submitted = false;
  DateTime _observedAt = DateTime.now().toUtc();
  double? _confidence;
  Map<String, dynamic> _extracted = {};
  final _id = List.generate(
    24,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  @override
  void initState() {
    super.initState();
    final m = widget.machine ?? {};
    _brand = '${m['brand'] ?? 'UNIDENTIFIED'}';
    if (!['RICOH', 'SHARP', 'UNIDENTIFIED'].contains(_brand))
      _brand = 'UNIDENTIFIED';
    _serial.text = '${m['serialNumber'] ?? ''}';
    _model.text = '${m['model'] ?? ''}';
    _organization.text = '${m['customerName'] ?? ''}';
    _pending();
  }

  @override
  void dispose() {
    for (final c in [
      _raw,
      _serial,
      _model,
      _organization,
      _correction,
      ..._counters.values,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pending() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final result = await _counterChannel.invokeMapMethod<String, dynamic>(
        'queueStatus',
      );
      if (mounted)
        setState(() {
          _status =
              '${result?['pending'] ?? 0} encrypted submission(s) waiting to sync.';
        });
    } catch (_) {}
  }

  Future<void> _pick(bool camera) async {
    try {
      final List<Uint8List> files = [];
      if (camera) {
        final file = await ImagePicker().pickImage(
          source: ImageSource.camera,
          imageQuality: 92,
          maxWidth: 3000,
        );
        if (file != null) files.add(await file.readAsBytes());
      } else {
        final result = await FilePicker.pickFiles(type: FileType.image);
        for (final file in result) {
          files.add(await file.readAsBytes());
        }
      }
      for (final bytes in files.take(10 - _photos.length)) {
        if (!mounted) return;
        final edited = await Navigator.push<Uint8List>(
          context,
          MaterialPageRoute(builder: (_) => _CounterImageEditor(bytes: bytes)),
        );
        if (edited == null) continue;
        if (edited.length > 8 * 1024 * 1024) {
          if (mounted)
            workflowMessage(context, 'Use an image smaller than 8 MB.');
          continue;
        }
        setState(() {
          _busy = true;
          _status = 'Reading photo on this device…';
          _photos.add(edited);
        });
        try {
          final result = await recognizeCounter(edited);
          _raw.text = [
            _raw.text,
            '${result['text'] ?? ''}',
          ].where((v) => v.isNotEmpty).join('\n');
          _confidence = (result['confidence'] as num?)?.toDouble();
          await _extract(result['lines']);
        } catch (e) {
          if (mounted)
            setState(() {
              _status = 'Photo saved in this form. OCR is unavailable; enter or correct the readings manually.';
            });
        } finally {
          if (mounted)
            setState(() {
              _busy = false;
            });
        }
      }
    } catch (e) {
      if (mounted) workflowMessage(context, e);
    }
  }

  Future<void> _extract([Object? lines]) async {
    final local = parseCounterLocally(
      _raw.text,
      lines: lines is List ? lines : const [],
    );
    setState(() {
      _extracted = local;
      if (_serial.text.isEmpty) _serial.text = '${local['serialNumber']}';
      if (_model.text.isEmpty) _model.text = '${local['model']}';
      if (_brand == 'UNIDENTIFIED') _brand = '${local['brand']}';
      for (final e in workflowMap(local['counters']).entries) {
        (_counters[e.key] ??= TextEditingController()).text = '${e.value}';
      }
    });
    try {
      final data = await callFsmBackend('counterExtract', {
        'text': _raw.text,
        'confidence': _confidence,
        'lines': lines ?? [],
      });
      if (!mounted) return;
      setState(() {
        _extracted = data;
        if (_serial.text.isEmpty)
          _serial.text = '${data['serialNumber'] ?? ''}';
        if (_model.text.isEmpty) _model.text = '${data['model'] ?? ''}';
        if (_brand == 'UNIDENTIFIED')
          _brand = '${data['brand'] ?? 'UNIDENTIFIED'}';
        for (final e in workflowMap(data['counters']).entries) {
          (_counters[e.key] ??= TextEditingController()).text = '${e.value}';
        }
        _status = 'Review every extracted value before submitting. A missing value is not zero.';
      });
    } catch (e) {
      if (mounted)
        setState(() {
          _status = 'Offline: OCR text is retained. Enter readings below; the encrypted submission will sync when connected.';
        });
    }
  }

  Future<void> _addCounter() async {
    final data = await workflowForm(context, 'Add counter', {
      'Field name (for example total or printerBw)': 'total',
      'Reading': '',
    });
    if (data == null) return;
    final key = data['Field name (for example total or printerBw)'] ?? '';
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]{0,50}$').hasMatch(key) ||
        int.tryParse(data['Reading'] ?? '') == null) {
      if (mounted)
        workflowMessage(
          context,
          'Enter a field name and a non-negative whole number.',
        );
      return;
    }
    setState(
      () =>
          (_counters[key] ??= TextEditingController()).text = data['Reading']!,
    );
  }

  Future<void> _submit() async {
    if (_busy || _submitted) return;
    final counters = <String, int>{};
    for (final e in _counters.entries) {
      if (e.value.text.trim().isEmpty) continue;
      final n = int.tryParse(e.value.text.replaceAll(',', ''));
      if (n == null || n < 0) {
        workflowMessage(
          context,
          '${e.key}: enter a non-negative whole number.',
        );
        return;
      }
      counters[e.key] = n;
    }
    if (counters.isEmpty) {
      workflowMessage(context, 'Add at least one counter reading.');
      return;
    }
    final payload = <String, dynamic>{
      'idempotencyKey': _id,
      'machine': {
        'id': widget.machine?['id'],
        'brand': _brand,
        'serialNumber': _serial.text.trim(),
        'model': _model.text.trim(),
        'customerName': _organization.text.trim(),
      },
      'counters': counters,
      'originalText': _raw.text,
      'confidence': _confidence,
      'observedAt': _observedAt.toIso8601String(),
      'correctionReason': _correction.text,
      'photos': _photos.map(base64Encode).toList(),
    };
    setState(() {
      _busy = true;
    });
    try {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        await _counterChannel.invokeMethod('enqueue', {
          'payload': jsonEncode(payload),
        });
        if (mounted)
          setState(() {
            _submitted = true;
            _status = 'Saved in the encrypted device queue. Server confirmation is pending.';
          });
      } else {
        final ids = <String>[];
        for (final p in _photos) {
          final uploaded = await callFsmBackend('machineAttachmentUpload', {
            'base64': base64Encode(p),
            'filename': 'counter.jpg',
          });
          ids.add('${uploaded['attachmentId']}');
        }
        payload.remove('photos');
        payload['attachmentIds'] = ids;
        final result = await callFsmBackend('counterSubmit', payload);
        _submitted = true;
        if (mounted)
          setState(() {
            _status =
                'Server confirmed submission ${result['submissionId']}. Awaiting administrator verification.';
          });
      }
    } catch (e) {
      if (mounted) workflowMessage(context, e);
    } finally {
      if (mounted)
        setState(() {
          _busy = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Collect machine counter'),
      actions: [IconButton(onPressed: _pending, icon: const Icon(Icons.sync))],
    ),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          'Photograph the counter sheet clearly. You can capture a machine with incomplete identification; it will be placed in the administrator review queue.',
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _busy ? null : () => _pick(true),
              icon: const Icon(Icons.camera_alt_outlined),
              label: const Text('Camera'),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _pick(false),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Gallery / multiple pages'),
            ),
            TextButton.icon(
              onPressed: _busy ? null : _addCounter,
              icon: const Icon(Icons.add),
              label: const Text('Manual reading'),
            ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_status.isNotEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(_status),
            ),
          ),
        if (_photos.isNotEmpty)
          SizedBox(
            height: 150,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: _photos.length,
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.all(8),
                child: Image.memory(
                  _photos[i],
                  width: 130,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          initialValue: _brand,
          decoration: const InputDecoration(labelText: 'Manufacturer'),
          items: [
            'RICOH',
            'SHARP',
            'UNIDENTIFIED',
          ].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
          onChanged: (v) => setState(() {
            _brand = v ?? 'UNIDENTIFIED';
          }),
        ),
        for (final row in [
          (_organization, 'Organization (if known)'),
          (_model, 'Machine model (if known)'),
          (_serial, 'Serial number (if known)'),
        ])
          Padding(
            padding: const EdgeInsets.only(top: 18),
            child: TextField(
              controller: row.$1,
              decoration: InputDecoration(labelText: row.$2),
            ),
          ),
        const SizedBox(height: 20),
        Text('Counter values', style: Theme.of(context).textTheme.titleLarge),
        for (final e in _counters.entries)
          Padding(
            padding: const EdgeInsets.only(top: 18),
            child: TextField(
              controller: e.value,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: counterLabel(e.key),
                suffixIcon: IconButton(
                  onPressed: () => setState(() => e.value.clear()),
                  icon: const Icon(Icons.clear),
                ),
              ),
            ),
          ),
        if ((_extracted['warnings'] as List? ?? []).isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              'Review warnings: ${(_extracted['warnings'] as List).join(', ')}',
            ),
          ),
        const SizedBox(height: 18),
        ListTile(
          title: const Text('Reading observed at'),
          subtitle: Text(workflowTime(_observedAt.toIso8601String())),
          trailing: const Icon(Icons.edit_calendar),
          onTap: _submitted
              ? null
              : () async {
                  final current = _observedAt.add(
                    const Duration(hours: 5, minutes: 30),
                  );
                  final date = await showDatePicker(
                    context: context,
                    initialDate: DateTime(
                      current.year,
                      current.month,
                      current.day,
                    ),
                    firstDate: DateTime(2000),
                    lastDate: DateTime.now().toUtc().add(
                      const Duration(hours: 5, minutes: 30),
                    ),
                  );
                  if (date == null || !mounted) return;
                  final time = await showTimePicker(
                    context: context,
                    initialTime: TimeOfDay(
                      hour: current.hour,
                      minute: current.minute,
                    ),
                  );
                  if (time != null && mounted)
                    setState(() {
                      _observedAt = DateTime.utc(
                        date.year,
                        date.month,
                        date.day,
                        time.hour,
                        time.minute,
                      ).subtract(const Duration(hours: 5, minutes: 30));
                    });
                },
        ),
        TextField(
          controller: _correction,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Correction or submission note',
          ),
        ),
        const SizedBox(height: 18),
        ExpansionTile(
          title: const Text('Original OCR text'),
          children: [
            TextField(
              controller: _raw,
              minLines: 5,
              maxLines: 12,
              decoration: const InputDecoration(
                hintText:
                    'OCR text appears here. You may also paste extracted text.',
              ),
            ),
            TextButton(
              onPressed: _busy ? null : () => _extract(),
              child: const Text('Extract fields again'),
            ),
          ],
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: _busy || _submitted ? null : _submit,
          icon: const Icon(Icons.cloud_upload_outlined),
          label: Text(
            _submitted ? 'Submission saved' : 'Submit for verification',
          ),
        ),
      ],
    ),
  );
}

class _CounterImageEditor extends StatefulWidget {
  const _CounterImageEditor({required this.bytes});
  final Uint8List bytes;
  @override
  State<_CounterImageEditor> createState() => _CounterImageEditorState();
}

class _CounterImageEditorState extends State<_CounterImageEditor> {
  img.Image? _image;
  double _top = 0, _bottom = 1, _left = 0, _right = 1;
  @override
  void initState() {
    super.initState();
    final decoded = img.decodeImage(widget.bytes);
    if (decoded != null) {
      _image = img.bakeOrientation(decoded);
      if (_image!.width > 3000) _image = img.copyResize(_image!, width: 3000);
    }
  }

  Uint8List _render() {
    final im = _image!;
    return Uint8List.fromList(
      img.encodeJpg(
        img.copyCrop(
          im,
          x: (_left * im.width).floor(),
          y: (_top * im.height).floor(),
          width: max(1, ((_right - _left) * im.width).floor()),
          height: max(1, ((_bottom - _top) * im.height).floor()),
        ),
        quality: 92,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Crop & rotate'),
      actions: [
        IconButton(
          onPressed: _image == null
              ? null
              : () => setState(() {
                  _image = img.copyRotate(_image!, angle: 90);
                  _top = 0;
                  _bottom = 1;
                  _left = 0;
                  _right = 1;
                }),
          icon: const Icon(Icons.rotate_right),
        ),
        TextButton(
          onPressed: _image == null
              ? null
              : () => Navigator.pop(context, _render()),
          child: const Text('Use photo'),
        ),
      ],
    ),
    body: _image == null
        ? const Center(child: Text('This image could not be opened.'))
        : Column(
            children: [
              Expanded(
                child: InteractiveViewer(
                  child: Image.memory(_render(), gaplessPlayback: true),
                ),
              ),
              const Text('Crop edges, then pinch to inspect the preview.'),
              Row(
                children: [
                  const SizedBox(width: 12),
                  const Text('Vertical'),
                  Expanded(
                    child: RangeSlider(
                      values: RangeValues(_top, _bottom),
                      onChanged: (v) {
                        if (v.end - v.start > .05)
                          setState(() {
                            _top = v.start;
                            _bottom = v.end;
                          });
                      },
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  const SizedBox(width: 12),
                  const Text('Horizontal'),
                  Expanded(
                    child: RangeSlider(
                      values: RangeValues(_left, _right),
                      onChanged: (v) {
                        if (v.end - v.start > .05)
                          setState(() {
                            _left = v.start;
                            _right = v.end;
                          });
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
  );
}

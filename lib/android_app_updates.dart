import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

DocumentReference<Map<String, dynamic>> get _androidRelease =>
    FirebaseFirestore.instance.collection('appReleases').doc('android');

class AndroidRelease {
  const AndroidRelease({
    required this.versionCode,
    required this.versionName,
    required this.sizeBytes,
    required this.sha256,
    required this.releaseNotes,
  });

  factory AndroidRelease.fromMap(Map<String, dynamic> data) {
    final code = data['versionCode'];
    final name = data['versionName'];
    final size = data['sizeBytes'];
    final checksum = data['sha256'];
    final notes = data['releaseNotes'] ?? '';
    if (code is! int ||
        code < 1 ||
        code > 2100000000 ||
        name is! String ||
        !RegExp(r'^[0-9][A-Za-z0-9.+-]{0,39}$').hasMatch(name) ||
        size is! int ||
        size < 1 ||
        size > 150 * 1024 * 1024 ||
        checksum is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(checksum) ||
        notes is! String ||
        notes.length > 1000) {
      throw const FormatException('Invalid Android release details.');
    }
    return AndroidRelease(
      versionCode: code,
      versionName: name,
      sizeBytes: size,
      sha256: checksum,
      releaseNotes: notes,
    );
  }

  final int versionCode;
  final String versionName;
  final int sizeBytes;
  final String sha256;
  final String releaseNotes;

  String get fileName => 'EchElBeeFSM_build_$versionCode.apk';
  Uri get downloadUri =>
      Uri.https('echelbee.in', '/fsm-portal/app-updates/$fileName');
  String get label => '$versionName (build $versionCode)';
  String get sizeLabel =>
      '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  Map<String, dynamic> toMap() => {
    'versionCode': versionCode,
    'versionName': versionName,
    'sizeBytes': sizeBytes,
    'sha256': sha256,
    'releaseNotes': releaseNotes,
  };
}

class AppUpdatesPage extends StatefulWidget {
  const AppUpdatesPage({super.key});

  @override
  State<AppUpdatesPage> createState() => _AppUpdatesPageState();
}

class _AppUpdatesPageState extends State<AppUpdatesPage> {
  static const _channel = MethodChannel('in.echelbee.fsm/app_updates');
  AndroidRelease? _update;
  String? _installed;
  String? _message;
  bool _checking = true;
  bool _failed = false;
  bool _downloading = false;
  bool _permissionNeeded = false;
  int? _progress;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'downloadProgress' && mounted && _downloading) {
        setState(() {
          _progress = call.arguments as int?;
        });
      }
    });
    _check();
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _failed = false;
      _update = null;
      _message = null;
      _permissionNeeded = false;
    });
    try {
      final installed = await _channel.invokeMapMethod<String, dynamic>(
        'installedVersion',
      );
      final code = installed?['code'] as int?;
      if (code == null || !mounted) return;
      setState(() {
        _installed = '${installed?['name'] ?? 'Current version'} (build $code)';
      });
      final latest = (await _androidRelease.get(
        const GetOptions(source: Source.server),
      )).data();
      final release = latest?['enabled'] == true
          ? AndroidRelease.fromMap(latest!)
          : null;
      if (!mounted) return;
      setState(() {
        _update = release != null && release.versionCode > code
            ? release
            : null;
      });
    } catch (_) {
      if (mounted)
        setState(() {
          _failed = true;
        });
    } finally {
      if (mounted)
        setState(() {
          _checking = false;
        });
    }
  }

  Future<void> _install(AndroidRelease release) async {
    setState(() {
      _downloading = true;
      _permissionNeeded = false;
      _progress = null;
      _message = null;
    });
    try {
      final latest = (await _androidRelease.get(
        const GetOptions(source: Source.server),
      )).data();
      if (!mounted) return;
      if (latest?['enabled'] != true ||
          latest?['versionCode'] != release.versionCode ||
          latest?['sha256'] != release.sha256) {
        await _check();
        return;
      }
      await _channel.invokeMethod<bool>('downloadAndInstall', release.toMap());
      if (mounted)
        setState(() {
          _message = 'Confirm the update in the Android installer.';
        });
    } on PlatformException catch (error) {
      if (mounted)
        setState(() {
          _permissionNeeded = error.code == 'install_permission';
          _message = error.message ?? 'The update could not be installed.';
        });
    } catch (_) {
      if (mounted)
        setState(() {
          _message = 'Could not check the release. Try again when connected.';
        });
    } finally {
      if (mounted)
        setState(() {
          _downloading = false;
        });
    }
  }

  Future<void> _openSettings() async {
    try {
      final allowed = await _channel.invokeMethod<bool>('allowInstalls');
      if (!mounted) return;
      setState(() {
        _permissionNeeded = false;
        _message = allowed == true ? 'Tap Download and install to continue.' : 'Turn on Allow from this source for Ech El Bee FSM, then return and tap Download and install.';
      });
    } on PlatformException catch (error) {
      if (mounted)
        setState(() {
          _message = error.message;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final update = _update;
    final progress = _progress;
    return Scaffold(
      appBar: AppBar(title: const Text('App updates')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (_installed != null) Text('Installed version · $_installed'),
              const SizedBox(height: 16),
              if (_checking) const LinearProgressIndicator(),
              if (_failed)
                const Text(
                  'Could not check for updates. Check your connection and try again.',
                ),
              if (!_checking && !_failed && update == null)
                const Text('You’re up to date.'),
              if (update != null) ...[
                Text(
                  'Update available',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 6),
                Text('${update.label} · ${update.sizeLabel}'),
                const SizedBox(height: 18),
                if (_downloading) ...[
                  LinearProgressIndicator(
                    value: progress == null || progress == 100
                        ? null
                        : progress / 100,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    progress == 100
                        ? 'Verifying APK…'
                        : 'Downloading… ${progress ?? 0}%',
                  ),
                ] else
                  FilledButton.icon(
                    onPressed: _permissionNeeded
                        ? _openSettings
                        : () => _install(update),
                    icon: Icon(
                      _permissionNeeded
                          ? Icons.settings_outlined
                          : Icons.system_update,
                    ),
                    label: Text(
                      _permissionNeeded
                          ? 'Open Android settings'
                          : 'Download and install',
                    ),
                  ),
              ],
              if (_message != null) ...[
                const SizedBox(height: 12),
                Text(_message!),
              ],
              if (!_checking && !_downloading)
                TextButton(onPressed: _check, child: const Text('Check again')),
            ],
          ),
        ),
      ),
    );
  }
}

class AndroidReleaseAdminPage extends StatefulWidget {
  const AndroidReleaseAdminPage({super.key, required this.administratorUid});
  final String administratorUid;

  @override
  State<AndroidReleaseAdminPage> createState() =>
      _AndroidReleaseAdminPageState();
}

class _AndroidReleaseAdminPageState extends State<AndroidReleaseAdminPage> {
  late final _releases = _androidRelease.snapshots();
  AndroidRelease? _draft;
  String? _message;
  bool _busy = false;

  Future<void> _loadRelease() async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (files.isEmpty || !mounted) return;
      final bytes = await files.single.readAsBytes();
      if (bytes.length > 8192) throw const FormatException();
      final raw = jsonDecode(utf8.decode(bytes));
      final release = AndroidRelease.fromMap(
        Map<String, dynamic>.from(raw as Map),
      );
      if (mounted)
        setState(() {
          _draft = release;
          _message = null;
        });
    } catch (_) {
      if (mounted)
        setState(() {
          _draft = null;
          _message = 'Choose the release JSON generated for the signed APK.';
        });
    }
  }

  Future<void> _publish(AndroidRelease release) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final response = await http
          .head(release.downloadUri)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200 ||
          int.tryParse(response.headers['content-length'] ?? '') !=
              release.sizeBytes) {
        throw StateError(
          'Upload ${release.fileName} to the app-updates folder and try again.',
        );
      }
      final ref = _androidRelease;
      await ref.firestore.runTransaction((transaction) async {
        final priorBuild = (await transaction.get(ref)).data()?['versionCode'];
        if (priorBuild is int && release.versionCode <= priorBuild) {
          throw StateError('Choose a build number higher than $priorBuild.');
        }
        transaction.set(ref, {
          ...release.toMap(),
          'enabled': true,
          'publishedByUid': widget.administratorUid,
          'publishedAt': FieldValue.serverTimestamp(),
        });
      });
      if (mounted)
        setState(() {
          _draft = null;
          _message = '${release.label} is available to employees.';
        });
    } on StateError catch (error) {
      if (mounted)
        setState(() {
          _message = '${error.message}';
        });
    } catch (_) {
      if (mounted)
        setState(() {
          _message = 'Could not publish the release. Check hosting and administrator access, then try again.';
        });
    } finally {
      if (mounted)
        setState(() {
          _busy = false;
        });
    }
  }

  Future<void> _withdraw(int versionCode) async {
    setState(() {
      _busy = true;
    });
    try {
      final ref = _androidRelease;
      await ref.firestore.runTransaction((transaction) async {
        final latest = (await transaction.get(ref)).data();
        if (latest?['versionCode'] != versionCode ||
            latest?['enabled'] != true) {
          throw StateError('A different release is now published.');
        }
        transaction.update(ref, {
          'enabled': false,
          'publishedByUid': widget.administratorUid,
          'publishedAt': FieldValue.serverTimestamp(),
        });
      });
      if (mounted)
        setState(() {
          _message = 'Build $versionCode withdrawn.';
        });
    } catch (_) {
      if (mounted)
        setState(() {
          _message = 'Could not withdraw this release. Refresh and try again.';
        });
    } finally {
      if (mounted)
        setState(() {
          _busy = false;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final draft = _draft;
    return Scaffold(
      appBar: AppBar(title: const Text('Android releases')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                stream: _releases,
                builder: (context, snapshot) {
                  if (snapshot.hasError)
                    return const Text('Could not load the current release.');
                  if (!snapshot.hasData) return const LinearProgressIndicator();
                  final data = snapshot.data?.data();
                  if (data == null)
                    return const Text('No Android release published.');
                  final version =
                      '${data['versionName']} (build ${data['versionCode']})';
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.system_update),
                        title: Text(version),
                        subtitle: Text(
                          data['enabled'] == true
                              ? 'Available to employees'
                              : 'Withdrawn',
                        ),
                        trailing: data['enabled'] == true
                            ? TextButton(
                                onPressed: _busy
                                    ? null
                                    : () =>
                                          _withdraw(data['versionCode'] as int),
                                child: const Text('Withdraw'),
                              )
                            : null,
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 16),
              const Text(
                'Upload the signed APK to /fsm-portal/app-updates/ on echelbee.in, then load its release JSON.',
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy ? null : _loadRelease,
                icon: const Icon(Icons.upload_file_outlined),
                label: const Text('Load release JSON'),
              ),
              if (draft != null) ...[
                const SizedBox(height: 12),
                Text('${draft.label} · ${draft.sizeLabel}'),
                SelectableText(draft.fileName),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _busy ? null : () => _publish(draft),
                  child: const Text('Publish update'),
                ),
              ],
              if (_busy) const LinearProgressIndicator(),
              if (_message != null) ...[
                const SizedBox(height: 12),
                Text(_message!),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

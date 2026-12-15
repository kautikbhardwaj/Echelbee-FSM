import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _accessChannel = MethodChannel('in.echelbee.fsm/monitoring');

Future<bool> showBackgroundAccessSetup(
  BuildContext context, {
  bool onlyIfIncomplete = false,
}) async {
  final status =
      await _accessChannel.invokeMapMethod<String, dynamic>(
        'monitoringAccessStatus',
      ) ??
      {};
  if (!context.mounted ||
      (onlyIfIncomplete &&
          status.isNotEmpty &&
          status.values.every((v) => v == true)))
    return false;
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _BackgroundAccessDialog(initial: status),
      ) ??
      false;
}

class _BackgroundAccessDialog extends StatefulWidget {
  const _BackgroundAccessDialog({required this.initial});
  final Map<String, dynamic> initial;
  @override
  State<_BackgroundAccessDialog> createState() =>
      _BackgroundAccessDialogState();
}

class _BackgroundAccessDialogState extends State<_BackgroundAccessDialog>
    with WidgetsBindingObserver {
  late Map<String, dynamic> status = widget.initial;
  String? error;
  bool busy = false;
  static const rows = <(String, String, String, String)>[
    (
      'preciseLocation',
      'Precise location',
      'Allow precise location in app permissions.',
      'app',
    ),
    (
      'backgroundLocation',
      'Allow all the time',
      'Select Location, then Allow all the time.',
      'app',
    ),
    (
      'systemLocation',
      'Device location',
      'Turn on location on this phone.',
      'location',
    ),
    (
      'batteryUnrestricted',
      'Unrestricted battery',
      'Allow the app to run when the screen is locked. Some phones also require Unrestricted under Battery.',
      'battery',
    ),
    (
      'powerSaverOff',
      'Battery Saver',
      'Turn off Battery Saver if it restricts work location updates.',
      'powerSaver',
    ),
    (
      'appBackgroundAllowed',
      'Background app use',
      'Set battery use to Unrestricted and allow background activity.',
      'app',
    ),
    (
      'backgroundData',
      'Background data',
      'Allow background data and unrestricted data when Data Saver is on.',
      'data',
    ),
    (
      'notifications',
      'Notifications',
      'Allow the active work notification.',
      'app',
    ),
    (
      'calls',
      'Phone and call log',
      'Allow phone and call log permissions for work call history.',
      'app',
    ),
  ];
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  Future<void> refresh() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final value = await _accessChannel.invokeMapMethod<String, dynamic>(
        'monitoringAccessStatus',
      );
      if (mounted)
        setState(() {
          status = value ?? {};
        });
    } on PlatformException catch (_) {
      if (mounted)
        setState(() {
          error = 'Could not check access. Open app settings and try again.';
        });
    } finally {
      if (mounted)
        setState(() {
          busy = false;
        });
    }
  }

  Future<void> open(String setting) async {
    try {
      await _accessChannel.invokeMethod<bool>('openMonitoringAccessSetting', {
        'setting': setting,
      });
    } on PlatformException catch (e) {
      if (mounted)
        setState(() {
          error = e.message ?? 'Open Android app settings manually.';
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = rows.every((row) => status[row.$1] == true);
    return AlertDialog(
      title: const Text('Set up work access'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Finish these Android settings on first use so work updates can reach the portal while the screen is locked. Tracking follows your permitted work period.',
              ),
              const SizedBox(height: 12),
              for (final row in rows)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    status[row.$1] == true
                        ? Icons.check_circle_outline
                        : Icons.error_outline,
                    color: status[row.$1] == true
                        ? Colors.green
                        : Theme.of(context).colorScheme.error,
                  ),
                  title: Text(row.$2),
                  subtitle: Text(status[row.$1] == true ? 'Allowed' : row.$3),
                  trailing: status[row.$1] == true
                      ? null
                      : TextButton(
                          onPressed: () => open(row.$4),
                          child: const Text('Open'),
                        ),
                ),
              const Text(
                'On phones with Auto-start or Sleeping apps controls, allow auto-start and keep Ech El Bee FSM out of Sleeping or Deep sleeping apps. Android does not provide one universal control for these settings.',
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : refresh,
          child: Text(busy ? 'Checking…' : 'Check again'),
        ),
        if (!ready)
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Continue for now'),
          ),
        if (ready)
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Finish setup'),
          ),
      ],
    );
  }
}

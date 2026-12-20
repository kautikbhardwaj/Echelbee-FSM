import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

const _milesIdentityStorage = FlutterSecureStorage();
const _milesIdentityTokenKey = 'milesweb_identity_access_token';
bool? _milesIdentityEnabledCache;
DateTime? _milesIdentityEnabledCheckedAt;
const _firebaseOnlyActions = {
  'claimEmployeeDevice',
  'endEmployeeDevices',
  'adminSetEmployeePassword',
  'claimEmployeeWeb',
  'invalidateOwnIdentityCredential',
};

Uri _backendUri(String path) =>
    !kReleaseMode && const bool.fromEnvironment('FSM_TEST_ENV')
    ? Uri.parse(
        'http://${kIsWeb ? '127.0.0.1' : '10.0.2.2'}:3001/fsm-api/$path',
      )
    : Uri.https('echelbee.in', '/fsm-api/$path');

Future<bool> _milesIdentityIsEnabled() async {
  final checkedAt = _milesIdentityEnabledCheckedAt;
  if (_milesIdentityEnabledCache != null &&
      checkedAt != null &&
      DateTime.now().difference(checkedAt) < const Duration(minutes: 1)) {
    return _milesIdentityEnabledCache!;
  }
  try {
    final response = await http
        .get(_backendUri('health'))
        .timeout(const Duration(seconds: 6));
    if (response.statusCode == 200) {
      final health = jsonDecode(response.body);
      if (health is Map && health['milesWebIdentityReady'] is bool) {
        _milesIdentityEnabledCache = health['milesWebIdentityReady'] as bool;
        _milesIdentityEnabledCheckedAt = DateTime.now();
        return _milesIdentityEnabledCache!;
      }
    }
  } catch (_) {
    // Treat an unknown configuration as enabled so an expired MilesWeb
    // session still follows the existing forced reauthentication behavior.
  }
  return true;
}

/// Creates the MilesWeb API session after the existing Firebase sign-in has
/// succeeded. Firebase remains the fallback while the remaining app screens
/// and background services are being migrated.
Future<void> establishMilesWebSession({
  required String username,
  required String password,
  required String platform,
}) async {
  final response = await http
      .post(
        _backendUri('v1/auth/sign-in'),
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({
          'username': username.trim().toLowerCase(),
          'password': password,
          'platform': platform,
        }),
      )
      .timeout(const Duration(seconds: 12));
  Map<String, dynamic> payload;
  try {
    payload = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
  } catch (_) {
    throw const FormatException('The sign-in response could not be verified.');
  }
  if (response.statusCode < 200 || response.statusCode >= 300) {
    final error = payload['error'];
    throw FirebaseException(
      plugin: 'milesweb-identity',
      code: error is Map
          ? error['code'] as String? ?? 'unavailable'
          : 'unavailable',
      message: error is Map
          ? error['message'] as String? ?? 'MilesWeb sign-in is not ready.'
          : 'MilesWeb sign-in is not ready.',
    );
  }
  final data = payload['data'];
  final accessToken = data is Map ? data['accessToken'] : null;
  if (accessToken is! String ||
      !RegExp(r'^[A-Za-z0-9_-]{40,64}$').hasMatch(accessToken)) {
    throw const FormatException(
      'The sign-in response did not contain a valid session.',
    );
  }
  await _milesIdentityStorage.write(
    key: _milesIdentityTokenKey,
    value: accessToken,
  );
}

/// Revokes the current MilesWeb session and removes its local bearer.
Future<void> clearMilesWebSession() async {
  String? token;
  try {
    token = await _milesIdentityStorage.read(key: _milesIdentityTokenKey);
    await _milesIdentityStorage.delete(key: _milesIdentityTokenKey);
  } catch (_) {
    return;
  }
  if (token == null) return;
  try {
    await http
        .post(
          _backendUri('v1/auth/sign-out'),
          headers: {'Authorization': 'Bearer $token'},
        )
        .timeout(const Duration(seconds: 5));
  } catch (_) {
    // Local sign-out still completes when the device is offline.
  }
}

/// Calls the authenticated backend hosted on the company's existing MilesWeb plan.
Future<Map<String, dynamic>> callFsmBackend(
  String action,
  Map<String, dynamic> data,
) async {
  const actions = {
    'claimEmployeeDevice',
    'endEmployeeDevices',
    'adminSetEmployeePassword',
    'setEmployeeWebAccess',
    'setEmployeeAttendanceExemption',
    'claimEmployeeWeb',
    'saveAttendancePolicy',
    'attendanceMonth',
    'attendanceDashboard',
    'reviewAttendanceViolation',
    'approveAttendanceMonth',
    'bulkApproveAttendanceMonths',
    'reopenAttendanceMonth',
    'decidePayrollDeduction',
    'finalizeApprovedPayroll',
    'previewApprovedPayroll',
    'employeeDeductions',
    'raisePayrollQuery',
    'reviewPayrollQuery',
    'reviewLateDeduction',
    'bulkAttendanceReview',
    'reviewLeaveRequest',
    'updateWorkOrder',
    'machineUpsert',
    'machineBulkImport',
    'machineDirectory',
    'machineDetails',
    'counterExtract',
    'saveCounterTemplate',
    'counterSubmit',
    'counterReview',
    'counterReassign',
    'machineAttachmentUpload',
    'machineAttachmentDownload',
    'machineLifecycleEvent',
    'machineReviewQueue',
    'reviewMachineConflict',
    'machineMerge',
    'machineCounterAnalytics',
    'registerNotificationDevice',
    'acknowledgeNotification',
    'retryWorkflowNotification',
    'primaryGetDocument',
    'primaryGetOwnProfile',
    'invalidateOwnIdentityCredential',
    'primaryQuery',
    'primaryCommitDocuments',
    'primarySyncEvent',
    'syncAdminMailboxes',
  };
  if (!actions.contains(action)) {
    throw ArgumentError.value(action, 'action', 'Unknown backend action');
  }
  final firebaseUser = FirebaseAuth.instance.currentUser;
  if (firebaseUser == null) {
    throw FirebaseException(
      plugin: 'fsm-backend',
      code: 'unauthenticated',
      message: 'Sign in again.',
    );
  }

  String? milesToken;
  if (!_firebaseOnlyActions.contains(action)) {
    try {
      milesToken = await _milesIdentityStorage.read(
        key: _milesIdentityTokenKey,
      );
    } catch (_) {
      milesToken = null;
    }
  }
  if (milesToken != null && !await _milesIdentityIsEnabled()) {
    try {
      await _milesIdentityStorage.delete(key: _milesIdentityTokenKey);
    } catch (_) {
      // Firebase remains the configured sign-in path when MilesWeb identity
      // is disabled; a stale local token should not block portal startup.
    }
    milesToken = null;
  }
  final token = milesToken ?? await firebaseUser.getIdToken();
  if (token == null) {
    throw FirebaseException(
      plugin: 'fsm-backend',
      code: 'unauthenticated',
      message: 'Sign in again.',
    );
  }
  http.Response response;
  try {
    response = await http
        .post(
          _backendUri(action),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(data),
        )
        .timeout(
          Duration(
            seconds:
                action == 'machineAttachmentUpload' ||
                    action == 'syncAdminMailboxes'
                ? 120
                : 60,
          ),
        );
  } catch (_) {
    throw FirebaseException(
      plugin: 'fsm-backend',
      code: 'unavailable',
      message: 'Connect to the internet and retry.',
    );
  }
  Map<String, dynamic> payload;
  try {
    payload = Map<String, dynamic>.from(jsonDecode(response.body) as Map);
  } catch (_) {
    throw FirebaseException(
      plugin: 'fsm-backend',
      code: 'unavailable',
      message: 'The server response could not be verified.',
    );
  }
  if (milesToken != null && response.statusCode == 401) {
    await clearMilesWebSession();
    await FirebaseAuth.instance.signOut();
    throw FirebaseException(
      plugin: 'fsm-backend',
      code: 'unauthenticated',
      message: 'Your sign-in session has expired. Sign in again.',
    );
  }
  if (response.statusCode < 200 ||
      response.statusCode >= 300 ||
      payload['error'] != null) {
    final error = payload['error'];
    throw FirebaseException(
      plugin: 'fsm-backend',
      code: error is Map ? error['code'] as String? ?? 'internal' : 'internal',
      message: error is Map
          ? error['message'] as String? ?? 'The action could not be completed.'
          : 'The action could not be completed.',
    );
  }
  final result = payload['data'];
  if (result is! Map) {
    throw FirebaseException(
      plugin: 'fsm-backend',
      code: 'internal',
      message: 'The server response could not be verified.',
    );
  }
  return Map<String, dynamic>.from(result);
}

import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';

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
    'primaryQuery',
    'primaryCommitDocuments',
    'primarySyncEvent',
  };
  if (!actions.contains(action)) {
    throw ArgumentError.value(action, 'action', 'Unknown backend action');
  }
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) {
    throw FirebaseException(
      plugin: 'fsm-backend',
      code: 'unauthenticated',
      message: 'Sign in again.',
    );
  }
  final token = await user.getIdToken();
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
          !kReleaseMode && const bool.fromEnvironment('FSM_TEST_ENV')
              ? Uri.parse(
                  'http://${kIsWeb ? '127.0.0.1' : '10.0.2.2'}:3001/fsm-api/$action',
                )
              : Uri.https('echelbee.in', '/fsm-api/$action'),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(data),
        )
        .timeout(
          Duration(seconds: action == 'machineAttachmentUpload' ? 90 : 60),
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

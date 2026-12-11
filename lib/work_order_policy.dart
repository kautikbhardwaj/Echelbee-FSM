bool adminCanCloseWorkOrder(Map<String, Object?> workOrder) {
  final report = workOrder['reportData'];
  final pdf = workOrder['reportPdfBase64'];
  return report is Map && pdf is String && pdf.trim().isNotEmpty;
}

Set<String> engineeringAssignees(Map<String, dynamic> data) => {
  if (data['assignedToUid'] case final String uid when uid.isNotEmpty) uid,
  if (data['assignedEngineerUids'] case final List uids)
    ...uids.whereType<String>().where((uid) => uid.isNotEmpty),
};

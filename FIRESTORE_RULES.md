rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    function signedIn() { return request.auth != null; }
    function userDoc(uid) { return /databases/$(database)/documents/users/$(uid); }
    function self(uid) { return signedIn() && request.auth.uid == uid; }
    function employeeData() { return get(userDoc(request.auth.uid)).data; }
    function admin() {
      return signedIn()
        && exists(userDoc(request.auth.uid))
        && get(userDoc(request.auth.uid)).data.accountStatus == 'active'
        && get(userDoc(request.auth.uid)).data.role == 'admin';
    }
    function excludedCommunicationValue(settingId, value) {
      let settingsPath = /databases/$(database)/documents/adminCommunicationSettings/$(settingId);
      return exists(settingsPath)
        && get(settingsPath).data.excludedValues is list
        && get(settingsPath).data.excludedValues.hasAny([value]);
    }
    function activeEmployee() {
      return signedIn()
        && exists(userDoc(request.auth.uid))
        && employeeData().accountStatus == 'active'
        && employeeData().role == 'employee'
        && (!('exitDateAt' in employeeData())
          || request.time < employeeData().exitDateAt);
    }
    function exitGraceEmployee() {
      return signedIn()
        && exists(userDoc(request.auth.uid))
        && employeeData().accountStatus == 'active'
        && employeeData().role == 'employee'
        && 'exitDateAt' in employeeData()
        && 'exitAccessUntil' in employeeData()
        && request.time >= employeeData().exitDateAt
        && request.time < employeeData().exitAccessUntil
        && request.time < employeeData().exitDateAt + duration.value(4, 'd');
    }
    function validProfile() {
      return request.resource.data.keys().hasAll([
          'fullName', 'username', 'employeeId', 'mobileNumber', 'department',
          'designation', 'role', 'accountStatus', 'createdByUid', 'createdAt', 'updatedAt',
          'dateOfJoining', 'employmentStartDate'
        ])
        && request.resource.data.keys().hasOnly([
          'fullName', 'username', 'authLoginEmail', 'employeeId', 'email', 'mobileNumber',
          'department', 'designation', 'role', 'accountStatus', 'createdByUid',
          'createdAt', 'updatedAt', 'dateOfJoining', 'employmentStartDate'
        ])
        && request.resource.data.fullName is string
        && request.resource.data.username is string
        && request.resource.data.employeeId is string
        && request.resource.data.dateOfJoining is string
        && request.resource.data.employmentStartDate is string
        && request.resource.data.mobileNumber is string
        && request.resource.data.department is string
        && request.resource.data.designation is string
        && request.resource.data.accountStatus == 'active'
        && request.resource.data.createdByUid == request.auth.uid
        && request.resource.data.createdAt == request.time
        && request.resource.data.updatedAt == request.time
        && (!('authLoginEmail' in request.resource.data)
          || (request.resource.data.authLoginEmail is string
            && (request.resource.data.authLoginEmail == 'support@echelbee.in'
              || request.resource.data.authLoginEmail.matches(
                '^[a-zA-Z0-9._+-]+@users\\.echelbee\\.invalid$'
              ))));
    }
    match /users/{uid} {
      allow create: if admin()
        && validProfile()
        && request.resource.data.role in ['employee', 'admin'];
      allow get: if admin()
        || (self(uid) && resource.data.get('isDeleted', false) != true);
      allow list: if admin();
      allow update: if admin()
        || (self(uid)
          && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
            'fullName', 'mobileNumber', 'emergencyContact', 'address', 'updatedAt'
          ])
          && request.resource.data.role == resource.data.role
          && request.resource.data.accountStatus == resource.data.accountStatus);
      // A profile is permanently removed only by the 60-day Trash purge.
      allow delete: if admin()
        && resource.data.get('isDeleted', false) == true
        && resource.data.purgeAt is timestamp
        && resource.data.purgeAt <= request.time
        && resource.data.username != 'echelbee';
    }

    // Public lookup exposes only an internal Firebase alias for username login.
    // It contains no employee contact details or password data.
    match /loginDirectory/{username} {
      allow get: if true;
      allow list: if false;
      allow create, update: if admin()
        && request.resource.data.keys().hasOnly(['uid', 'authEmail', 'updatedAt'])
        && request.resource.data.uid is string
        && request.resource.data.authEmail is string
        && request.resource.data.authEmail.matches(
          '^[a-zA-Z0-9._+-]+@users\\.echelbee\\.invalid$'
        )
        && request.resource.data.updatedAt == request.time
        && username.matches('^[a-z0-9._-]{3,32}$');
      allow delete: if admin();
    }

    function sameAttendanceNumber(before, after, field) {
      let original = before.get(field, null);
      let copied = after.get(field, null);
      return original == copied
        || (original is number && copied is number
          && original <= copied && original >= copied);
    }

    function sameAttendanceRecord(before, after) {
      return before.keys().hasAll(after.keys()) && before.keys().hasOnly(after.keys())
        && before.diff(after).affectedKeys().hasOnly(['latitude', 'longitude', 'accuracyMeters'])
        && sameAttendanceNumber(before, after, 'latitude')
        && sameAttendanceNumber(before, after, 'longitude')
        && sameAttendanceNumber(before, after, 'accuracyMeters');
    }

    match /attendance/{eventId} {
      allow get: if admin()
        || (activeEmployee() && eventId.matches('^' + request.auth.uid
          + '_[0-9]{4}-[0-9]{2}-[0-9]{2}_(in|out)$'));
      allow list: if admin()
        || (activeEmployee() && resource.data.userId == request.auth.uid);
      function validEmployeePunch() {
        return request.resource.data.keys().hasAll([
          'userId', 'eventType', 'workDate', 'eventAt', 'createdAt'
        ])
        && request.resource.data.keys().hasOnly([
          'userId', 'eventType', 'workDate', 'eventAt', 'createdAt',
          'capturedAt', 'locationStatus', 'devicePlatform', 'networkStatus',
          'latitude', 'longitude', 'accuracyMeters'
        ])
        && request.resource.data.userId == request.auth.uid
        && request.resource.data.eventType in ['checkIn', 'checkOut']
        && request.resource.data.workDate is string
        && request.resource.data.eventAt is timestamp
        && request.resource.data.eventAt <= request.time
        && request.resource.data.createdAt == request.time
        && (!('capturedAt' in request.resource.data)
          || request.resource.data.capturedAt == request.resource.data.eventAt)
        && (!('locationStatus' in request.resource.data)
          || request.resource.data.locationStatus in ['captured', 'unavailable'])
        && (!('devicePlatform' in request.resource.data)
          || request.resource.data.devicePlatform in ['android', 'iOS', 'linux', 'macOS', 'windows', 'fuchsia'])
        && (!('networkStatus' in request.resource.data)
          || request.resource.data.networkStatus in ['online', 'offline', 'unknown'])
        && eventId == request.auth.uid + '_' + request.resource.data.workDate + '_'
          + (request.resource.data.eventType == 'checkIn' ? 'in' : 'out')
        && ((!request.resource.data.keys().hasAny(['latitude', 'longitude', 'accuracyMeters']))
          || (request.resource.data.latitude is number
        && request.resource.data.latitude >= -90
        && request.resource.data.latitude <= 90
        && request.resource.data.longitude is number
        && request.resource.data.longitude >= -180
        && request.resource.data.longitude <= 180
        && request.resource.data.accuracyMeters is number));
      }
      function validAdminApprovedPunch() {
        return request.resource.data.keys().hasAll([
          'userId', 'eventType', 'workDate', 'eventAt', 'createdAt',
          'source', 'approvalRequestId'
        ])
        && request.resource.data.keys().hasOnly([
          'userId', 'eventType', 'workDate', 'eventAt', 'createdAt',
          'source', 'approvalRequestId'
        ])
        && request.resource.data.eventType in ['checkIn', 'checkOut']
        && request.resource.data.workDate is string
        && request.resource.data.eventAt is timestamp
        && request.resource.data.createdAt == request.time
        && request.resource.data.source == 'admin_approved_request'
        && request.resource.data.approvalRequestId is string
        && eventId == request.resource.data.userId + '_'
          + request.resource.data.workDate + '_'
          + (request.resource.data.eventType == 'checkIn' ? 'in' : 'out')
        && getAfter(/databases/$(database)/documents/attendanceChangeRequests/$(request.resource.data.approvalRequestId)).data.status == 'approved'
        && getAfter(/databases/$(database)/documents/attendanceChangeRequests/$(request.resource.data.approvalRequestId)).data.userId == request.resource.data.userId
        && getAfter(/databases/$(database)/documents/attendanceChangeRequests/$(request.resource.data.approvalRequestId)).data.workDate == request.resource.data.workDate
        && getAfter(/databases/$(database)/documents/attendanceChangeRequests/$(request.resource.data.approvalRequestId)).data.eventType == request.resource.data.eventType
        && getAfter(/databases/$(database)/documents/attendanceChangeRequests/$(request.resource.data.approvalRequestId)).data.requestedEventAt == request.resource.data.eventAt;
      }
      function validAdminStandardPunch() {
        return request.resource.data.keys().hasAll([
          'userId', 'eventType', 'workDate', 'eventAt', 'createdAt',
          'source', 'adminUid'
        ])
        && request.resource.data.keys().hasOnly([
          'userId', 'eventType', 'workDate', 'eventAt', 'createdAt',
          'source', 'adminUid'
        ])
        && request.resource.data.userId is string
        && get(userDoc(request.resource.data.userId)).data.role == 'employee'
        && request.resource.data.eventType in ['checkIn', 'checkOut']
        && request.resource.data.workDate is string
        && request.resource.data.eventAt is timestamp
        && request.resource.data.createdAt == request.time
        && request.resource.data.source == 'admin_standard_day'
        && request.resource.data.adminUid == request.auth.uid
        && eventId == request.resource.data.userId + '_'
          + request.resource.data.workDate + '_'
          + (request.resource.data.eventType == 'checkIn' ? 'in' : 'out');
      }
      function matchingArchive() {
        let archive = getAfter(/databases/$(database)/documents/attendanceArchives/$(eventId)).data;
        return sameAttendanceRecord(resource.data, archive.latest.punch)
          && archive.latest.archivedAt == request.time
          && archive.latest.archivedByUid == request.auth.uid;
      }
      allow create: if activeEmployee() && validEmployeePunch();
      allow create: if admin()
        && (validAdminApprovedPunch() || validAdminStandardPunch());
      allow update: if resource.data.get('voided', false) == true
        && request.resource.data.userId == resource.data.userId
        && request.resource.data.workDate == resource.data.workDate
        && request.resource.data.eventType == resource.data.eventType
        && ((activeEmployee() && validEmployeePunch())
          || (admin() && (validAdminApprovedPunch() || validAdminStandardPunch())))
        && matchingArchive();
      allow update: if admin()
        && (!('voided' in resource.data) || resource.data.voided != true)
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
          'voided', 'voidedByUid', 'voidedAt', 'voidRequestId'
        ])
        && request.resource.data.voided == true
        && request.resource.data.voidedByUid == request.auth.uid
        && request.resource.data.voidedAt == request.time
        && request.resource.data.voidRequestId is string;
      allow delete: if admin() && matchingArchive();
    }

    match /attendanceArchives/{eventId} {
      function sourcePunch() {
        return /databases/$(database)/documents/attendance/$(eventId);
      }
      function employeeOwnsVoidedPunch() {
        let original = get(sourcePunch()).data;
        return activeEmployee() && original.userId == request.auth.uid
          && original.get('voided', false) == true;
      }
      function validArchive() {
        let original = get(sourcePunch()).data;
        let archive = request.resource.data;
        let latest = archive.latest;
        return archive.keys().hasOnly(['userId', 'workDate', 'eventType', 'latest', 'history'])
          && archive.userId == original.userId
          && archive.workDate == original.workDate
          && archive.eventType == original.eventType
          && archive.history is list
          && latest.keys().hasOnly(['punch', 'archivedAt', 'archivedByUid', 'clearRequestId'])
          && sameAttendanceRecord(original, latest.punch)
          && latest.archivedAt == request.time
          && latest.archivedByUid == request.auth.uid
          && latest.clearRequestId is string
          && (!existsAfter(sourcePunch())
            || (original.get('voided', false) == true
              && getAfter(sourcePunch()).data.get('voided', false) == false
              && getAfter(sourcePunch()).data.eventAt != original.eventAt));
      }
      allow get: if admin() || employeeOwnsVoidedPunch();
      allow list: if admin();
      allow create: if (admin() || employeeOwnsVoidedPunch())
        && validArchive() && request.resource.data.history.size() == 0;
      allow update: if (admin() || employeeOwnsVoidedPunch()) && validArchive()
        && request.resource.data.history.size() == resource.data.history.size() + 1
        && request.resource.data.history[resource.data.history.size()] == resource.data.latest
        && request.resource.data.history.removeAll([resource.data.latest]) == resource.data.history;
    }

    match /leaveRequests/{requestId} {
      allow get, list: if admin()
        || (activeEmployee() && resource.data.userId == request.auth.uid);
      allow create: if activeEmployee()
        && request.resource.data.keys().hasAll([
          'userId', 'employeeName', 'employeeId', 'leaveType', 'startDate',
          'endDate', 'reason', 'status', 'createdAt', 'updatedAt'
        ])
        && request.resource.data.keys().hasOnly([
          'userId', 'employeeName', 'employeeId', 'leaveType', 'startDate',
          'endDate', 'reason', 'status', 'createdAt', 'updatedAt', 'leavePortion'
        ])
        && request.resource.data.userId == request.auth.uid
        && request.resource.data.status == 'pending'
        && request.resource.data.leaveType in [
          'Casual Leave', 'Sick Leave', 'Annual Leave', 'Unpaid Leave',
          'Special Paid Leave'
        ]
        && (request.resource.data.leaveType != 'Special Paid Leave'
          || (!exists(/databases/$(database)/documents/appSettings/organization)
            || get(/databases/$(database)/documents/appSettings/organization).data.specialLeaveEnabled == true))
        && request.resource.data.startDate is string
        && request.resource.data.endDate is string
        && (request.resource.data.get('leavePortion', 'full') == 'full'
          || (request.resource.data.leavePortion in ['first_half', 'second_half']
            && request.resource.data.startDate == request.resource.data.endDate))
        && request.resource.data.reason is string
        && request.resource.data.reason.size() >= 3
        && request.resource.data.createdAt == request.time
        && request.resource.data.updatedAt == request.time;
      allow update: if (admin()
        && request.resource.data.userId == resource.data.userId
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
          'status', 'reviewedByUid', 'reviewedAt', 'reviewerRemarks', 'updatedAt'
        ])
        && request.resource.data.status in ['approved', 'rejected', 'held', 'cancelled'])
        || (activeEmployee()
          && resource.data.userId == request.auth.uid
          && resource.data.status in ['pending', 'approved']
          && request.resource.data.status == 'cancelled'
          && request.resource.data.cancelledByUid == request.auth.uid
          && request.resource.data.cancelledAt == request.time
          && request.resource.data.updatedAt == request.time
          && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
            'status', 'cancelledByUid', 'cancelledAt', 'updatedAt'
          ]));
      allow delete: if false;
    }

    match /attendanceChangeRequests/{requestId} {
      allow get, list: if admin()
        || (activeEmployee() && resource.data.userId == request.auth.uid);
      allow create: if activeEmployee()
        && request.resource.data.keys().hasAll([
          'requestType', 'userId', 'employeeName', 'workDate', 'eventType',
          'requestedEventAt', 'reason', 'status', 'createdAt', 'updatedAt'
        ])
        && request.resource.data.keys().hasOnly([
          'requestType', 'userId', 'employeeName', 'workDate', 'eventType',
          'requestedEventAt', 'reason', 'status', 'createdAt', 'updatedAt'
        ])
        && request.resource.data.requestType == 'add'
        && request.resource.data.userId == request.auth.uid
        && request.resource.data.employeeName is string
        && request.resource.data.workDate is string
        && request.resource.data.eventType in ['checkIn', 'checkOut']
        && request.resource.data.requestedEventAt is timestamp
        && request.resource.data.requestedEventAt < request.time
        && request.resource.data.reason is string
        && request.resource.data.reason.size() >= 3
        && request.resource.data.status == 'pending'
        && request.resource.data.createdAt == request.time
        && request.resource.data.updatedAt == request.time;
      allow create: if activeEmployee()
        && request.resource.data.keys().hasAll([
          'requestType', 'userId', 'employeeName', 'workDate', 'eventType',
          'reason', 'status', 'createdAt', 'updatedAt'
        ])
        && request.resource.data.keys().hasOnly([
          'requestType', 'userId', 'employeeName', 'workDate', 'eventType',
          'reason', 'status', 'createdAt', 'updatedAt'
        ])
        && request.resource.data.requestType == 'clear'
        && request.resource.data.userId == request.auth.uid
        && request.resource.data.employeeName is string
        && request.resource.data.workDate is string
        && request.resource.data.eventType in ['checkIn', 'checkOut']
        && request.resource.data.reason is string
        && request.resource.data.reason.size() >= 3
        && request.resource.data.status == 'pending'
        && request.resource.data.createdAt == request.time
        && request.resource.data.updatedAt == request.time;
      allow update: if admin()
        && resource.data.status == 'pending'
        && request.resource.data.userId == resource.data.userId
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
          'status', 'reviewedByUid', 'reviewedAt', 'updatedAt'
        ])
        && request.resource.data.status in ['approved', 'rejected']
        && request.resource.data.reviewedByUid == request.auth.uid
        && request.resource.data.reviewedAt == request.time
        && request.resource.data.updatedAt == request.time;
      allow delete: if false;
    }

    match /passwordResetRequests/{requestId} {
      allow get, list: if admin();
      allow create: if request.auth == null
        && request.resource.data.keys().hasAll(['username', 'status', 'createdAt'])
        && request.resource.data.keys().hasOnly(['username', 'status', 'createdAt'])
        && request.resource.data.username is string
        && request.resource.data.username.matches('^[a-zA-Z0-9._-]{3,32}$')
        && request.resource.data.status == 'pending'
        && request.resource.data.createdAt == request.time;
      allow create: if activeEmployee()
        && request.resource.data.keys().hasAll([
          'userId', 'username', 'status', 'createdAt'
        ])
        && request.resource.data.keys().hasOnly([
          'userId', 'username', 'status', 'createdAt'
        ])
        && request.resource.data.userId == request.auth.uid
        && request.resource.data.username == get(userDoc(request.auth.uid)).data.username
        && request.resource.data.status == 'pending'
        && request.resource.data.createdAt == request.time;
      allow update: if admin()
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
          'status', 'updatedByUid', 'updatedAt'
        ])
        && request.resource.data.status in ['contacted', 'resolved']
        && request.resource.data.updatedByUid == request.auth.uid
        && request.resource.data.updatedAt == request.time;
      allow delete: if false;
    }

    match /serviceCalls/{callId} {
      allow list: if admin()
        || (activeEmployee() && resource.data.isDeleted == false
          && request.auth.uid in resource.data.assignedEngineerUids);
      allow get: if admin()
        || (activeEmployee()
          && resource.data.get('isDeleted', false) == false
          && (resource.data.get('assignedToUid', '') == request.auth.uid
            || request.auth.uid in resource.data.get('assignedEngineerUids', [])));
      allow create: if admin();
      allow update: if admin()
        || (activeEmployee()
          && resource.data.get('isDeleted', false) != true
          && resource.data.status in ['assigned', 'in_progress', 'on_hold']
          && (resource.data.get('assignedToUid', '') == request.auth.uid
            || request.auth.uid in resource.data.get('assignedEngineerUids', []))
          && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
            'status', 'statusUpdatedByUid', 'statusUpdatedAt', 'startedAt',
            'holdReason', 'engineerNotes', 'reportData', 'reportPdfBase64',
            'reportSubmittedByUid', 'reportSubmittedAt', 'updatedAt',
            'machineHistoryIndexed'
          ])
          && request.resource.data.status in ['in_progress', 'on_hold', 'completed']
          && (request.resource.data.status == 'completed'
            || !request.resource.data.diff(resource.data).affectedKeys().hasAny([
              'reportData', 'reportPdfBase64', 'reportSubmittedByUid', 'reportSubmittedAt',
              'machineHistoryIndexed'
            ]))
          && (!request.resource.data.diff(resource.data).affectedKeys().hasAny(['machineHistoryIndexed'])
            || (request.resource.data.machineHistoryIndexed == true
              && resource.data.get('machineRegistrySynced', false) == true
              && existsAfter(/databases/$(database)/documents/machines/$(resource.data.machineId)/serviceHistory/$(callId))))
          && request.resource.data.statusUpdatedByUid == request.auth.uid
          && request.resource.data.statusUpdatedAt == request.time
          && request.resource.data.updatedAt == request.time
          && (request.resource.data.status != 'on_hold'
            || (request.resource.data.holdReason is string
              && request.resource.data.holdReason.size() >= 3))
          && (request.resource.data.status != 'completed'
            || (request.resource.data.reportData is map
              && request.resource.data.reportPdfBase64 is string
              && request.resource.data.reportPdfBase64.size() <= 900000
              && request.resource.data.reportSubmittedByUid == request.auth.uid
              && request.resource.data.reportSubmittedAt == request.time)));
      allow delete: if admin()
        && resource.data.get('isDeleted', false) == true
        && resource.data.purgeAt is timestamp
        && resource.data.purgeAt <= request.time;
    }

    match /customers/{customerId} {
      allow get, list: if admin();
      allow create, update: if admin();
      allow delete: if admin()
        && resource.data.get('isDeleted', false) == true
        && resource.data.purgeAt is timestamp
        && resource.data.purgeAt <= request.time;
    }

    // Phase 3 prospect and tender records are Admin-only. Activity entries
    // are append-only so the commercial history cannot be silently rewritten.
    match /salesLeads/{leadId} {
      allow get, list, create, update: if admin();
      allow delete: if admin()
        && resource.data.get('isDeleted', false) == true
        && resource.data.purgeAt is timestamp
        && resource.data.purgeAt <= request.time;
    }

    match /salesLeadEvents/{eventId} {
      allow get, list: if admin();
      allow create: if admin()
        && request.resource.data.keys().hasAll([
          'leadId', 'eventType', 'fromStage', 'toStage', 'actorUid',
          'details', 'createdAt'
        ])
        && request.resource.data.keys().hasOnly([
          'leadId', 'eventType', 'fromStage', 'toStage', 'actorUid',
          'details', 'createdAt'
        ])
        && request.resource.data.leadId is string
        && request.resource.data.fromStage is string
        && request.resource.data.toStage is string
        && request.resource.data.eventType in [
          'created', 'updated', 'imported', 'converted_to_customer'
        ]
        && request.resource.data.actorUid == request.auth.uid
        && request.resource.data.details is string
        && request.resource.data.createdAt == request.time;
      allow update: if admin()
        && resource.data.recordClass == 'analyzed'
        && request.resource.data.recordClass == 'other'
        && request.resource.data.category == 'other'
        && request.resource.data.summary == ''
        && request.resource.data.analysisStatus == 'excluded'
        && request.resource.data.updatedByUid == request.auth.uid
        && request.resource.data.updatedAt == request.time
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
          'recordClass', 'category', 'summary', 'analysisStatus',
          'updatedByUid', 'updatedAt'
        ])
        && excludedCommunicationValue(
          'email', resource.data.counterpartAddress
        );
      allow delete: if false;
    }

    // Admin-configured public sources and append-only discovery run history.
    // Crawling is restricted to sources explicitly reviewed and enabled by an Admin.
    match /leadSources/{sourceId} {
      allow get, list, create, update: if admin();
      allow delete: if false;
    }

    match /crawlRuns/{runId} {
      allow get, list, create, update: if admin();
      allow delete: if false;
    }

    match /salesTenders/{tenderId} {
      allow get, list, create, update: if admin();
      allow delete: if admin()
        && resource.data.get('isDeleted', false) == true
        && resource.data.purgeAt is timestamp
        && resource.data.purgeAt <= request.time;
    }

    match /salesTenderEvents/{eventId} {
      allow get, list: if admin();
      allow create: if admin()
        && request.resource.data.keys().hasAll([
          'tenderId', 'eventType', 'fromStatus', 'toStatus', 'actorUid',
          'details', 'createdAt'
        ])
        && request.resource.data.keys().hasOnly([
          'tenderId', 'eventType', 'fromStatus', 'toStatus', 'actorUid',
          'details', 'createdAt'
        ])
        && request.resource.data.tenderId is string
        && request.resource.data.fromStatus is string
        && request.resource.data.toStatus is string
        && request.resource.data.eventType in ['created', 'updated']
        && request.resource.data.actorUid == request.auth.uid
        && request.resource.data.details is string
        && request.resource.data.createdAt == request.time;
      allow update: if admin()
        && resource.data.recordClass == 'analyzed'
        && request.resource.data.recordClass == 'other'
        && request.resource.data.category == 'other'
        && request.resource.data.summary == ''
        && request.resource.data.analysisStatus == 'excluded'
        && request.resource.data.updatedByUid == request.auth.uid
        && request.resource.data.updatedAt == request.time
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
          'recordClass', 'category', 'summary', 'analysisStatus',
          'updatedByUid', 'updatedAt'
        ])
        && excludedCommunicationValue(
          'calls', resource.data.phoneNumber
        );
      allow delete: if false;
    }

    // Phase 3 catalog prices are Admin-entered. Every edit is accompanied by
    // an append-only event so historical price changes remain attributable.
    match /salesProducts/{productId} {
      allow get, list: if admin();
      allow create: if admin()
        && request.resource.data.keys().hasAll([
          'name', 'division', 'unit', 'currency', 'unitPrice', 'isActive',
          'isDeleted', 'lastEventId', 'createdByUid', 'createdAt',
          'updatedByUid', 'updatedAt'
        ])
        && request.resource.data.name is string
        && request.resource.data.division in ['MFD', 'IT']
        && request.resource.data.unit is string
        && request.resource.data.currency == 'INR'
        && request.resource.data.unitPrice is number
        && request.resource.data.unitPrice >= 0
        && (!('taxRatePercent' in request.resource.data)
          || request.resource.data.taxRatePercent == null
          || (request.resource.data.taxRatePercent is number
            && request.resource.data.taxRatePercent >= 0
            && request.resource.data.taxRatePercent <= 100))
        && request.resource.data.isDeleted == false
        && request.resource.data.createdByUid == request.auth.uid
        && request.resource.data.updatedByUid == request.auth.uid
        && request.resource.data.createdAt == request.time
        && request.resource.data.updatedAt == request.time
        && request.resource.data.lastEventId is string
        && existsAfter(/databases/$(database)/documents/salesProductEvents/$(request.resource.data.lastEventId))
        && getAfter(/databases/$(database)/documents/salesProductEvents/$(request.resource.data.lastEventId)).data.productId == productId
        && getAfter(/databases/$(database)/documents/salesProductEvents/$(request.resource.data.lastEventId)).data.actorUid == request.auth.uid
        && getAfter(/databases/$(database)/documents/salesProductEvents/$(request.resource.data.lastEventId)).data.newUnitPrice == request.resource.data.unitPrice
        && getAfter(/databases/$(database)/documents/salesProductEvents/$(request.resource.data.lastEventId)).data.newTaxRatePercent == request.resource.data.get('taxRatePercent', null);
      allow update: if admin()
        && request.resource.data.lastEventId is string
        && existsAfter(/databases/$(database)/documents/salesProductEvents/$(request.resource.data.lastEventId))
        && getAfter(/databases/$(database)/documents/salesProductEvents/$(request.resource.data.lastEventId)).data.productId == productId
        && getAfter(/databases/$(database)/documents/salesProductEvents/$(request.resource.data.lastEventId)).data.actorUid == request.auth.uid
        && getAfter(/databases/$(database)/documents/salesProductEvents/$(request.resource.data.lastEventId)).data.oldUnitPrice == resource.data.unitPrice
        && getAfter(/databases/$(database)/documents/salesProductEvents/$(request.resource.data.lastEventId)).data.newUnitPrice == request.resource.data.unitPrice
        && getAfter(/databases/$(database)/documents/salesProductEvents/$(request.resource.data.lastEventId)).data.oldTaxRatePercent == resource.data.get('taxRatePercent', null)
        && getAfter(/databases/$(database)/documents/salesProductEvents/$(request.resource.data.lastEventId)).data.newTaxRatePercent == request.resource.data.get('taxRatePercent', null);
      allow delete: if admin()
        && resource.data.get('isDeleted', false) == true
        && resource.data.purgeAt is timestamp
        && resource.data.purgeAt <= request.time;
    }

    match /salesProductEvents/{eventId} {
      allow get, list: if admin();
      allow create: if admin()
        && request.resource.data.keys().hasAll([
          'productId', 'eventType', 'actorUid', 'details', 'createdAt'
        ])
        && request.resource.data.keys().hasOnly([
          'productId', 'eventType', 'actorUid', 'details', 'oldUnitPrice',
          'newUnitPrice', 'oldTaxRatePercent', 'newTaxRatePercent',
          'createdAt'
        ])
        && request.resource.data.productId is string
        && request.resource.data.eventType in [
          'created', 'updated', 'price_changed', 'tax_changed', 'retired', 'reactivated'
        ]
        && request.resource.data.actorUid == request.auth.uid
        && request.resource.data.details is string
        && request.resource.data.createdAt == request.time;
      allow update, delete: if false;
    }

    // Quotations remain Admin-only. This release stores drafts and immutable
    // revision snapshots; approval and issue states remain intentionally off.
    match /salesQuotations/{quoteId} {
      allow get, list: if admin();
      allow create: if admin()
        && request.resource.data.keys().hasAll([
          'quoteNumber', 'leadId', 'organizationName', 'division', 'status',
          'items', 'versionNumber', 'currency', 'subtotal', 'discountAmount',
          'taxAmount', 'taxPending', 'templateStatus', 'versionDocumentId',
          'lastEventId', 'isDeleted',
          'createdByUid', 'createdAt', 'updatedByUid', 'updatedAt'
        ])
        && request.resource.data.status == 'Draft'
        && request.resource.data.division in ['MFD', 'IT']
        && request.resource.data.items is list
        && request.resource.data.items.size() > 0
        && request.resource.data.items.size() <= 50
        && request.resource.data.versionNumber == 1
        && request.resource.data.currency == 'INR'
        && request.resource.data.subtotal is number
        && request.resource.data.discountAmount is number
        && request.resource.data.taxAmount is number
        && request.resource.data.taxPending is bool
        && request.resource.data.isDeleted == false
        && request.resource.data.createdByUid == request.auth.uid
        && request.resource.data.updatedByUid == request.auth.uid
        && request.resource.data.createdAt == request.time
        && request.resource.data.updatedAt == request.time
        && request.resource.data.versionDocumentId is string
        && request.resource.data.lastEventId is string
        && existsAfter(/databases/$(database)/documents/salesQuotationVersions/$(request.resource.data.versionDocumentId))
        && getAfter(/databases/$(database)/documents/salesQuotationVersions/$(request.resource.data.versionDocumentId)).data.quoteId == quoteId
        && getAfter(/databases/$(database)/documents/salesQuotationVersions/$(request.resource.data.versionDocumentId)).data.versionNumber == request.resource.data.versionNumber
        && existsAfter(/databases/$(database)/documents/salesQuotationEvents/$(request.resource.data.lastEventId))
        && getAfter(/databases/$(database)/documents/salesQuotationEvents/$(request.resource.data.lastEventId)).data.quoteId == quoteId
        && getAfter(/databases/$(database)/documents/salesQuotationEvents/$(request.resource.data.lastEventId)).data.versionNumber == request.resource.data.versionNumber;
      allow update: if admin()
        && resource.data.status == 'Draft'
        && request.resource.data.status == 'Draft'
        && request.resource.data.quoteNumber == resource.data.quoteNumber
        && request.resource.data.createdByUid == resource.data.createdByUid
        && request.resource.data.createdAt == resource.data.createdAt
        && (
          (request.resource.data.get('isDeleted', false) == true
            && request.resource.data.trashId is string
            && request.resource.data.purgeAt is timestamp)
          || (resource.data.get('isDeleted', false) == true
            && request.resource.data.get('isDeleted', false) == false
            && !('trashId' in request.resource.data)
            && !('purgeAt' in request.resource.data))
          || (request.resource.data.get('isDeleted', false) == false
            && request.resource.data.versionNumber == resource.data.versionNumber + 1
            && request.resource.data.updatedByUid == request.auth.uid
            && request.resource.data.updatedAt == request.time
            && request.resource.data.versionDocumentId is string
            && request.resource.data.lastEventId is string
            && existsAfter(/databases/$(database)/documents/salesQuotationVersions/$(request.resource.data.versionDocumentId))
            && getAfter(/databases/$(database)/documents/salesQuotationVersions/$(request.resource.data.versionDocumentId)).data.quoteId == quoteId
            && getAfter(/databases/$(database)/documents/salesQuotationVersions/$(request.resource.data.versionDocumentId)).data.versionNumber == request.resource.data.versionNumber
            && existsAfter(/databases/$(database)/documents/salesQuotationEvents/$(request.resource.data.lastEventId))
            && getAfter(/databases/$(database)/documents/salesQuotationEvents/$(request.resource.data.lastEventId)).data.quoteId == quoteId
            && getAfter(/databases/$(database)/documents/salesQuotationEvents/$(request.resource.data.lastEventId)).data.versionNumber == request.resource.data.versionNumber)
        );
      allow delete: if admin()
        && resource.data.get('isDeleted', false) == true
        && resource.data.purgeAt is timestamp
        && resource.data.purgeAt <= request.time;
    }

    match /salesQuotationVersions/{versionId} {
      allow get, list: if admin();
      allow create: if admin()
        && request.resource.data.keys().hasAll([
          'quoteId', 'quoteNumber', 'versionNumber', 'snapshot',
          'createdByUid', 'createdAt'
        ])
        && request.resource.data.quoteId is string
        && request.resource.data.versionNumber is int
        && request.resource.data.snapshot is map
        && request.resource.data.createdByUid == request.auth.uid
        && request.resource.data.createdAt == request.time
        && existsAfter(/databases/$(database)/documents/salesQuotations/$(request.resource.data.quoteId))
        && getAfter(/databases/$(database)/documents/salesQuotations/$(request.resource.data.quoteId)).data.versionDocumentId == versionId
        && getAfter(/databases/$(database)/documents/salesQuotations/$(request.resource.data.quoteId)).data.versionNumber == request.resource.data.versionNumber;
      allow update: if false;
      allow delete: if admin()
        && exists(/databases/$(database)/documents/salesQuotations/$(resource.data.quoteId))
        && get(/databases/$(database)/documents/salesQuotations/$(resource.data.quoteId)).data.get('isDeleted', false) == true
        && get(/databases/$(database)/documents/salesQuotations/$(resource.data.quoteId)).data.purgeAt is timestamp
        && get(/databases/$(database)/documents/salesQuotations/$(resource.data.quoteId)).data.purgeAt <= request.time;
    }

    match /salesQuotationEvents/{eventId} {
      allow get, list: if admin();
      allow create: if admin()
        && request.resource.data.keys().hasAll([
          'quoteId', 'eventType', 'fromStatus', 'toStatus', 'actorUid',
          'versionNumber', 'details', 'createdAt'
        ])
        && request.resource.data.keys().hasOnly([
          'quoteId', 'eventType', 'versionNumber', 'fromStatus', 'toStatus',
          'actorUid', 'details', 'createdAt'
        ])
        && request.resource.data.quoteId is string
        && request.resource.data.eventType in ['draft_created', 'draft_updated']
        && request.resource.data.versionNumber is int
        && request.resource.data.actorUid == request.auth.uid
        && request.resource.data.details is string
        && request.resource.data.createdAt == request.time
        && existsAfter(/databases/$(database)/documents/salesQuotations/$(request.resource.data.quoteId))
        && getAfter(/databases/$(database)/documents/salesQuotations/$(request.resource.data.quoteId)).data.lastEventId == eventId
        && getAfter(/databases/$(database)/documents/salesQuotations/$(request.resource.data.quoteId)).data.versionNumber == request.resource.data.versionNumber;
      allow update: if false;
      allow delete: if admin()
        && exists(/databases/$(database)/documents/salesQuotations/$(resource.data.quoteId))
        && get(/databases/$(database)/documents/salesQuotations/$(resource.data.quoteId)).data.get('isDeleted', false) == true
        && get(/databases/$(database)/documents/salesQuotations/$(resource.data.quoteId)).data.purgeAt is timestamp
        && get(/databases/$(database)/documents/salesQuotations/$(resource.data.quoteId)).data.purgeAt <= request.time;
    }

    match /machines/{machineId} {
      allow get, list: if admin();
      allow create, update: if admin();
      allow delete: if admin()
        && resource.data.get('isDeleted', false) == true
        && resource.data.purgeAt is timestamp
        && resource.data.purgeAt <= request.time;
      match /serviceHistory/{callId} {
        function canReadHistory() {
          let machine = get(/databases/$(database)/documents/machines/$(machineId)).data;
          return activeEmployee() && machine.get('isDeleted', false) == false
            && request.auth.uid in machine.get('historyReaderUids', []);
        }
        function isCompletingAssignedReport() {
          let before = get(/databases/$(database)/documents/serviceCalls/$(callId)).data;
          let after = getAfter(/databases/$(database)/documents/serviceCalls/$(callId)).data;
          let history = request.resource.data;
          return canReadHistory()
            && before.get('machineId', '') == machineId
            && before.get('machineRegistrySynced', false) == true
            && before.get('isDeleted', false) == false
            && before.status in ['assigned', 'in_progress', 'on_hold']
            && (request.auth.uid == before.get('assignedToUid', '')
              || request.auth.uid in before.get('assignedEngineerUids', []))
            && after.status == 'completed'
            && after.machineHistoryIndexed == true
            && after.reportSubmittedByUid == request.auth.uid
            && after.reportSubmittedAt == request.time
            && history.keys().hasOnly([
              'workType', 'completedAt', 'reportedServiceTime', 'engineerUid',
              'engineerName', 'action', 'meterReadings', 'replacementParts', 'partsForReview'
            ])
            && history.workType == before.get('workType', '')
            && history.completedAt == request.time
            && history.engineerUid == request.auth.uid
            && history.meterReadings is map
            && history.replacementParts is list
            && history.replacementParts.size() <= 30
            && history.partsForReview is list
            && history.partsForReview.size() <= 11;
        }
        allow get, list: if admin() || canReadHistory();
        allow create: if admin() || isCompletingAssignedReport();
        allow update: if admin();
      }

    }

    match /salaryRecords/{recordId} {
      allow get, list: if admin()
        || (activeEmployee() && resource.data.userId == request.auth.uid);
      allow create, update: if admin();
      allow delete: if false;
    }

    match /appReleases/android {
      function validAndroidRelease() {
        let data = request.resource.data;
        return data.keys().hasOnly([
            'versionCode', 'versionName', 'sizeBytes', 'sha256', 'releaseNotes',
            'enabled', 'publishedByUid', 'publishedAt'
          ])
          && data.versionCode is int && data.versionCode > 0 && data.versionCode <= 2100000000
          && data.versionName is string && data.versionName.matches('^[0-9][A-Za-z0-9.+-]{0,39}$')
          && data.sizeBytes is int && data.sizeBytes > 0 && data.sizeBytes <= 157286400
          && data.sha256 is string && data.sha256.matches('^[a-f0-9]{64}$')
          && data.releaseNotes is string && data.releaseNotes.size() <= 1000
          && data.enabled is bool
          && data.publishedByUid == request.auth.uid
          && data.publishedAt == request.time;
      }
      allow get: if admin() || activeEmployee() || exitGraceEmployee();
      allow create: if admin() && validAndroidRelease() && request.resource.data.enabled;
      allow update: if admin() && validAndroidRelease() &&
        ((request.resource.data.enabled && request.resource.data.versionCode > resource.data.versionCode)
          || (resource.data.keys().hasAny(['previous'])
            && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
              'previous', 'publishedAt', 'publishedByUid'
            ]))
          || (resource.data.enabled && !request.resource.data.enabled &&
            request.resource.data.diff(resource.data).affectedKeys().hasOnly([
              'enabled', 'publishedAt', 'publishedByUid'
            ])));
    }

    match /appSettings/{settingId} {
      allow get: if admin() || activeEmployee();
      allow list: if admin();
      allow create, update: if admin();
      allow delete: if false;
    }

    match /payslipTemplates/{templateId} {
      allow get, list, create, update: if admin();
      allow delete: if false;
    }

    match /employeeCodes/{code} {
      allow read: if admin();
      allow create: if admin()
        && code.matches('^[A-Z0-9._-]{1,40}$')
        && request.resource.data.uid is string;
      allow update: if admin()
        && request.resource.data.uid == resource.data.uid;
      allow delete: if false;
    }

    match /payrollPreparation/{period} {
      allow read, write: if admin();
    }

    match /payrollAdjustments/{entryId} {
      allow read, create, update: if admin();
      allow delete: if false;
    }

    function validPayrollPeriod() {
      let period = request.resource.data.period;
      let parts = period.split('-');
      let now = request.time + duration.value(330, 'm');
      let monthNumber = int(parts[0]) * 12 + int(parts[1]);
      let currentMonth = now.year() * 12 + now.month();
      return period.matches('^[0-9]{4}-(0[1-9]|1[0-2])$')
        && (monthNumber < currentMonth
          || (monthNumber == currentMonth
            && get(userDoc(request.resource.data.userId)).data.exitDateAt <= request.time
            && (get(userDoc(request.resource.data.userId)).data.exitDateAt + duration.value(330, 'm')).month() == now.month()
            && (get(userDoc(request.resource.data.userId)).data.exitDateAt + duration.value(330, 'm')).year() == now.year()));
    }

    match /payrollEntries/{entryId} {
      allow get, list: if admin()
        || (activeEmployee() && resource.data.userId == request.auth.uid)
        || (exitGraceEmployee() && resource.data.userId == request.auth.uid);
      allow create, update: if admin() && validPayrollPeriod();
      allow delete: if false;
    }

    match /supportAlerts/{alertId} {
      allow get: if admin()
        || (activeEmployee() && resource.data.userId == request.auth.uid);
      allow list: if admin();
      allow create: if ((activeEmployee()
          && request.resource.data.userId == request.auth.uid)
        || (admin()
          && get(userDoc(request.resource.data.userId)).data.role == 'employee'))
        && request.resource.data.keys().hasAll([
          'userId', 'employeeName', 'alertType', 'message', 'status', 'createdAt'
        ])
        && request.resource.data.keys().hasOnly([
          'userId', 'employeeName', 'alertType', 'message', 'denialCount',
          'status', 'createdAt', 'employeeId', 'designation', 'deviceModel',
          'attendanceStatus', 'failureReason', 'firstFailureAt', 'lastFailureAt',
          'failureTimestamps', 'lastLocation', 'reminderCount', 'escalatedAt',
          'emailStatus', 'emailSentAt', 'resolvedAt', 'recoveredAt',
          'acknowledgedAt', 'adminRemark'
        ])
        && request.resource.data.userId is string
        && request.resource.data.employeeName is string
        && request.resource.data.alertType in [
          'location_permission_denied', 'calls_permission_denied',
          'location_services_off', 'location_not_updated', 'mobile_data_off'
        ]
        && (!(request.resource.data.alertType in [
              'location_permission_denied', 'calls_permission_denied',
              'location_services_off', 'location_not_updated', 'mobile_data_off'
            ])
          || (request.resource.data.denialCount is number
            && request.resource.data.denialCount >= 3))
        && request.resource.data.message is string
        && request.resource.data.status == 'open'
        && request.resource.data.createdAt == request.time
        && (!('employeeId' in request.resource.data)
          || request.resource.data.employeeId is string)
        && (!('designation' in request.resource.data)
          || request.resource.data.designation is string)
        && (!('deviceModel' in request.resource.data)
          || request.resource.data.deviceModel is string)
        && (!('attendanceStatus' in request.resource.data)
          || request.resource.data.attendanceStatus is string)
        && (!('failureReason' in request.resource.data)
          || request.resource.data.failureReason is string)
        && (!('firstFailureAt' in request.resource.data)
          || request.resource.data.firstFailureAt is string)
        && (!('lastFailureAt' in request.resource.data)
          || request.resource.data.lastFailureAt is string)
        && (!('failureTimestamps' in request.resource.data)
          || (request.resource.data.failureTimestamps is list
            && request.resource.data.failureTimestamps.size() <= 100))
        && (!('lastLocation' in request.resource.data)
          || request.resource.data.lastLocation == null
          || request.resource.data.lastLocation is map)
        && (!('reminderCount' in request.resource.data)
          || request.resource.data.reminderCount is number)
        && (!('escalatedAt' in request.resource.data)
          || request.resource.data.escalatedAt == request.time)
        && (!('emailStatus' in request.resource.data)
          || request.resource.data.emailStatus in ['pending', 'sent', 'failed'])
        && (!('emailSentAt' in request.resource.data)
          || request.resource.data.emailSentAt == request.time);
      allow update: if admin()
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
          'status', 'resolvedAt', 'recoveredAt', 'acknowledgedAt',
          'adminRemark', 'emailStatus', 'emailSentAt'
        ])
        && (
          (request.resource.data.status == 'resolved'
            && request.resource.data.resolvedAt == request.time
            && (!('recoveredAt' in request.resource.data)
              || request.resource.data.recoveredAt == request.time))
          || (request.resource.data.status == resource.data.status
            && (!request.resource.data.diff(resource.data).affectedKeys().hasAny(['adminRemark'])
              || request.resource.data.adminRemark is string)
            && (!request.resource.data.diff(resource.data).affectedKeys().hasAny(['acknowledgedAt'])
              || request.resource.data.acknowledgedAt == request.time)
            && (!request.resource.data.diff(resource.data).affectedKeys().hasAny(['emailStatus'])
              || request.resource.data.emailStatus in ['pending', 'sent', 'failed'])
            && (!request.resource.data.diff(resource.data).affectedKeys().hasAny(['emailSentAt'])
              || request.resource.data.emailSentAt == request.time))
        );
      allow update: if activeEmployee()
        && resource.data.userId == request.auth.uid
        && resource.data.status == 'open'
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
          'status', 'resolvedAt', 'recoveredAt'
        ])
        && request.resource.data.status == 'resolved'
        && request.resource.data.resolvedAt == request.time
        && request.resource.data.recoveredAt == request.time;
      allow update: if activeEmployee()
        && resource.data.userId == request.auth.uid
        && resource.data.status == 'open'
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
          'emailStatus', 'emailSentAt'
        ])
        && request.resource.data.emailStatus in ['pending', 'sent', 'failed']
        && (!request.resource.data.diff(resource.data).affectedKeys().hasAny(['emailSentAt'])
          || request.resource.data.emailSentAt == request.time);
      allow delete: if false;
    }

    match /activeEmployeeSessions/{uid} {
      allow get: if admin() || (activeEmployee() && self(uid));
      allow list: if admin();
      function validSessionRecord() {
        return request.resource.data.keys().hasAll([
          'uid', 'deviceId', 'sessionId', 'platform', 'status', 'updatedAt'
        ])
        && request.resource.data.keys().hasOnly([
          'uid', 'deviceId', 'sessionId', 'platform', 'status', 'updatedAt'
        ])
        && request.resource.data.uid == request.auth.uid
        && request.resource.data.deviceId is string
        && request.resource.data.deviceId.size() >= 32
        && request.resource.data.sessionId is string
        && request.resource.data.sessionId.size() >= 32
        && request.resource.data.platform in ['android', 'iOS', 'linux', 'macOS', 'windows', 'fuchsia']
        && request.resource.data.status == 'active'
        && request.resource.data.updatedAt == request.time;
      }
      allow create: if activeEmployee()
        && self(uid)
        && validSessionRecord();
      allow update: if activeEmployee()
        && self(uid)
        && validSessionRecord()
        && (!resource.data.keys().hasAny(['deviceId'])
          || resource.data.deviceId == request.resource.data.deviceId
          || (resource.data.updatedAt is timestamp
            && request.time >= resource.data.updatedAt + duration.value(24, 'h')));
      allow delete: if admin() || (activeEmployee() && self(uid));
    }

    match /holidays/{holidayId} {
      allow read: if admin()
        || (activeEmployee() && resource.data.get('isDeleted', false) != true);
      allow create, update: if admin();
      allow delete: if admin()
        && resource.data.get('isDeleted', false) == true
        && resource.data.purgeAt is timestamp
        && resource.data.purgeAt <= request.time;
    }

    match /holidayChanges/{changeId} {
      allow get, list: if admin();
      allow create: if admin();
      allow update, delete: if false;
    }

    match /notifications/{notificationId} {
      allow get, list: if admin()
        || (activeEmployee() && resource.data.userId == request.auth.uid);
      allow create: if admin();
      allow delete: if false;
      allow update: if admin()
        || (activeEmployee()
          && resource.data.userId == request.auth.uid
          && request.resource.data.diff(resource.data).affectedKeys().hasOnly(['read', 'readAt'])
          && request.resource.data.read == true);
    }

    match /attendanceDays/{dayId} {
      // Server-calculated attendance classifications are Admin-only.
      allow read, write: if admin();
    }

    match /locations/{locationId} {
      function validAttendanceSession() {
        let workDate = request.resource.data.workDate;
        let source = request.resource.data.source;
        let checkInPath = /databases/$(database)/documents/attendance/$(request.auth.uid + '_' + workDate + '_in');
        let checkOutPath = /databases/$(database)/documents/attendance/$(request.auth.uid + '_' + workDate + '_out');
        return exists(checkInPath)
          && get(checkInPath).data.userId == request.auth.uid
          && get(checkInPath).data.eventType == 'checkIn'
          && get(checkInPath).data.get('voided', false) != true
          && ((source == 'attendance_check_out'
              && exists(checkOutPath)
              && get(checkOutPath).data.eventType == 'checkOut'
              && get(checkOutPath).data.get('voided', false) != true)
            || (source != 'attendance_check_out' && !exists(checkOutPath)));
      }
      function validCurrentLocationSchema() {
        return request.resource.data.keys().hasAll([
          'userId', 'employeeName', 'employeeId', 'workDate',
          'attendanceSessionId', 'source', 'latitude', 'longitude',
          'accuracyMeters', 'capturedAt', 'serverSyncedAt', 'devicePlatform',
          'networkStatus', 'locationServicesEnabled', 'trackingStatus', 'syncStatus'
        ])
        && request.resource.data.keys().hasOnly([
          'userId', 'employeeName', 'employeeId', 'workDate',
          'attendanceSessionId', 'source', 'requestId', 'latitude',
          'longitude', 'accuracyMeters', 'capturedAt', 'serverSyncedAt',
          'devicePlatform', 'deviceModel', 'networkStatus',
          'locationServicesEnabled', 'trackingStatus', 'syncStatus', 'updatedAt'
        ])
        && request.resource.data.attendanceSessionId == request.auth.uid + '_' + request.resource.data.workDate
        && request.resource.data.source in [
          'automatic', 'admin_fetch', 'attendance_check_in', 'attendance_check_out'
        ]
        && request.resource.data.latitude is number
        && request.resource.data.latitude >= -90
        && request.resource.data.latitude <= 90
        && request.resource.data.longitude is number
        && request.resource.data.longitude >= -180
        && request.resource.data.longitude <= 180
        && request.resource.data.accuracyMeters is number
        && request.resource.data.capturedAt is timestamp
        && request.resource.data.capturedAt <= request.time
        && request.resource.data.serverSyncedAt == request.time
        && request.resource.data.devicePlatform in ['android', 'iOS', 'linux', 'macOS', 'windows', 'fuchsia']
        && request.resource.data.networkStatus in ['online', 'offline', 'unknown']
        && request.resource.data.locationServicesEnabled is bool
        && request.resource.data.trackingStatus in ['active', 'stopped']
        && request.resource.data.syncStatus in ['pending', 'synced']
        && request.resource.data.updatedAt == request.time;
      }
      function validLegacyLocationSchema() {
        return request.resource.data.keys().hasAll([
          'userId', 'workDate', 'latitude', 'longitude', 'accuracyMeters',
          'capturedAt', 'updatedAt'
        ])
        && request.resource.data.keys().hasOnly([
          'userId', 'employeeName', 'employeeId', 'workDate', 'source',
          'requestId', 'latitude', 'longitude', 'accuracyMeters',
          'capturedAt', 'updatedAt'
        ])
        && request.resource.data.workDate.matches('^[0-9]{4}-[0-9]{2}-[0-9]{2}$')
        && request.resource.data.latitude is number
        && request.resource.data.latitude >= -90
        && request.resource.data.latitude <= 90
        && request.resource.data.longitude is number
        && request.resource.data.longitude >= -180
        && request.resource.data.longitude <= 180
        && request.resource.data.accuracyMeters is number
        && request.resource.data.capturedAt == request.time
        && request.resource.data.updatedAt == request.time
        && (!('source' in request.resource.data)
          || request.resource.data.source in ['automatic', 'admin_fetch']);
      }
      allow read: if admin()
        || (activeEmployee() && resource.data.userId == request.auth.uid);
      allow create: if activeEmployee()
        && request.resource.data.userId == request.auth.uid
        && validAttendanceSession()
        && (validCurrentLocationSchema() || validLegacyLocationSchema());
      allow update: if activeEmployee()
        && resource.data.userId == request.auth.uid
        && resource.data.syncStatus == 'pending'
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly(['syncStatus'])
        && request.resource.data.syncStatus == 'synced';
      allow delete: if false;
    }

    match /currentLocations/{uid} {
      function validNewCurrentLocation() {
        let workDate = request.resource.data.workDate;
        let source = request.resource.data.source;
        let checkInPath = /databases/$(database)/documents/attendance/$(uid + '_' + workDate + '_in');
        let checkOutPath = /databases/$(database)/documents/attendance/$(uid + '_' + workDate + '_out');
        return request.resource.data.keys().hasAll([
            'userId', 'employeeName', 'employeeId', 'workDate',
            'attendanceSessionId', 'source', 'latitude', 'longitude',
            'accuracyMeters', 'capturedAt', 'serverSyncedAt', 'devicePlatform',
            'networkStatus', 'locationServicesEnabled', 'trackingStatus', 'syncStatus'
          ])
          && request.resource.data.keys().hasOnly([
            'userId', 'employeeName', 'employeeId', 'workDate',
            'attendanceSessionId', 'source', 'requestId', 'latitude',
            'longitude', 'accuracyMeters', 'capturedAt', 'serverSyncedAt',
            'devicePlatform', 'deviceModel', 'networkStatus',
            'locationServicesEnabled', 'trackingStatus', 'syncStatus', 'updatedAt'
          ])
          && request.resource.data.userId == uid
          && request.resource.data.attendanceSessionId == uid + '_' + workDate
          && source in ['automatic', 'admin_fetch', 'attendance_check_in', 'attendance_check_out']
          && exists(checkInPath)
          && get(checkInPath).data.eventType == 'checkIn'
          && get(checkInPath).data.get('voided', false) != true
          && ((source == 'attendance_check_out'
              && exists(checkOutPath)
              && get(checkOutPath).data.eventType == 'checkOut'
              && get(checkOutPath).data.get('voided', false) != true)
            || (source != 'attendance_check_out' && !exists(checkOutPath)))
          && request.resource.data.latitude is number
          && request.resource.data.latitude >= -90
          && request.resource.data.latitude <= 90
          && request.resource.data.longitude is number
          && request.resource.data.longitude >= -180
          && request.resource.data.longitude <= 180
          && request.resource.data.accuracyMeters is number
          && request.resource.data.capturedAt is timestamp
          && request.resource.data.capturedAt <= request.time
          && request.resource.data.serverSyncedAt == request.time
          && request.resource.data.devicePlatform in ['android', 'iOS', 'linux', 'macOS', 'windows', 'fuchsia']
          && request.resource.data.networkStatus in ['online', 'offline', 'unknown']
          && request.resource.data.locationServicesEnabled is bool
          && request.resource.data.trackingStatus in ['active', 'stopped', 'inactive']
          && request.resource.data.syncStatus in ['pending', 'synced']
          && request.resource.data.updatedAt == request.time;
      }
      function validLegacyCurrentLocation() {
        let workDate = request.resource.data.workDate;
        let source = request.resource.data.get('source', 'automatic');
        let checkInPath = /databases/$(database)/documents/attendance/$(uid + '_' + workDate + '_in');
        let checkOutPath = /databases/$(database)/documents/attendance/$(uid + '_' + workDate + '_out');
        return request.resource.data.keys().hasAll([
            'userId', 'workDate', 'latitude', 'longitude', 'accuracyMeters', 'updatedAt'
          ])
          && request.resource.data.keys().hasOnly([
            'userId', 'employeeName', 'employeeId', 'workDate', 'source',
            'requestId', 'latitude', 'longitude', 'accuracyMeters',
            'capturedAt', 'updatedAt'
          ])
          && request.resource.data.userId == uid
          && workDate is string
          && workDate.matches('^[0-9]{4}-[0-9]{2}-[0-9]{2}$')
          && source in ['automatic', 'admin_fetch', 'attendance_check_in', 'attendance_check_out']
          && exists(checkInPath)
          && get(checkInPath).data.eventType == 'checkIn'
          && get(checkInPath).data.get('voided', false) != true
          && ((source == 'attendance_check_out'
              && exists(checkOutPath)
              && get(checkOutPath).data.eventType == 'checkOut'
              && get(checkOutPath).data.get('voided', false) != true)
            || (source != 'attendance_check_out' && !exists(checkOutPath)))
          && request.resource.data.latitude is number
          && request.resource.data.latitude >= -90
          && request.resource.data.latitude <= 90
          && request.resource.data.longitude is number
          && request.resource.data.longitude >= -180
          && request.resource.data.longitude <= 180
          && request.resource.data.accuracyMeters is number
          && request.resource.data.updatedAt == request.time
          && (!('capturedAt' in request.resource.data)
            || request.resource.data.capturedAt == request.time)
          && (!('source' in request.resource.data)
            || request.resource.data.source in [
              'automatic', 'admin_fetch', 'attendance_check_in', 'attendance_check_out'
            ]);
      }
      allow get, list: if admin()
        || (activeEmployee() && request.auth.uid == uid);
      allow create, update: if activeEmployee()
        && request.auth.uid == uid
        && (validNewCurrentLocation() || validLegacyCurrentLocation());
      allow delete: if false;
    }

    match /locationRequests/{uid} {
      function activeLocationShift(workDate) {
        let checkInPath = /databases/$(database)/documents/attendance/$(uid + '_' + workDate + '_in');
        let checkOutPath = /databases/$(database)/documents/attendance/$(uid + '_' + workDate + '_out');
        return workDate is string
          && workDate.matches('^[0-9]{4}-[0-9]{2}-[0-9]{2}$')
          && exists(checkInPath)
          && get(checkInPath).data.userId == uid
          && get(checkInPath).data.eventType == 'checkIn'
          && get(checkInPath).data.get('voided', false) != true
          && !exists(checkOutPath);
      }
      function validNewAdminRequest() {
        return request.resource.data.keys().hasAll([
          'userId', 'requestId', 'status', 'requestedByUid', 'requestedAt',
          'attemptCount', 'attemptDate', 'consecutiveFailureCount'
        ])
        && request.resource.data.keys().hasOnly([
          'userId', 'requestId', 'status', 'requestedByUid', 'requestedAt',
          'attemptCount', 'attemptDate', 'consecutiveFailureCount'
        ])
        && request.resource.data.userId == uid
        && request.resource.data.requestId is string
        && request.resource.data.status == 'pending'
        && request.resource.data.requestedByUid == request.auth.uid
        && request.resource.data.requestedAt == request.time
        && request.resource.data.attemptCount is int
        && request.resource.data.attemptCount >= 1
        && request.resource.data.consecutiveFailureCount is int
        && request.resource.data.consecutiveFailureCount >= 0
        && request.resource.data.consecutiveFailureCount <= 3
        && request.resource.data.attemptDate is string
        && request.resource.data.attemptDate.matches('^[0-9]{4}-[0-9]{2}-[0-9]{2}$');
      }
      allow get: if admin() || (activeEmployee() && request.auth.uid == uid);
      allow list: if admin();
      allow create: if admin()
        && validNewAdminRequest()
        && activeLocationShift(request.resource.data.attemptDate);
      allow update: if admin()
        && resource.data.userId == uid
        && resource.data.status != 'pending'
        && validNewAdminRequest()
        && activeLocationShift(request.resource.data.attemptDate)
        && request.resource.data.consecutiveFailureCount
          == resource.data.get('consecutiveFailureCount', 0)
        && request.resource.data.attemptCount
          == (resource.data.get('attemptDate', '') == request.resource.data.attemptDate
            ? resource.data.get('attemptCount', 0) + 1
            : 1);
      allow update: if admin()
        && resource.data.userId == uid
        && resource.data.status == 'pending'
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
          'status', 'responseRequestId', 'respondedAt', 'failureReason',
          'consecutiveFailureCount'
        ])
        && request.resource.data.status == 'unavailable'
        && request.resource.data.responseRequestId == resource.data.requestId
        && request.resource.data.respondedAt == request.time
        && request.time >= resource.data.requestedAt + duration.value(45, 's')
        && (
          (request.resource.data.failureReason == 'no_response_timeout'
            && activeLocationShift(resource.data.attemptDate)
            && ((resource.data.get('consecutiveFailureCount', 0) >= 3
                && request.resource.data.consecutiveFailureCount == 3)
              || (resource.data.get('consecutiveFailureCount', 0) < 3
                && request.resource.data.consecutiveFailureCount
                  == resource.data.get('consecutiveFailureCount', 0) + 1)))
          || (request.resource.data.failureReason == 'outside_monitoring_window'
            && !activeLocationShift(resource.data.attemptDate)
            && request.resource.data.consecutiveFailureCount
              == resource.data.get('consecutiveFailureCount', 0))
        );
      allow update: if activeEmployee()
        && request.auth.uid == uid
        && resource.data.userId == uid
        && resource.data.status == 'pending'
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
          'status', 'responseRequestId', 'respondedAt', 'latitude',
          'longitude', 'accuracyMeters', 'failureReason',
          'consecutiveFailureCount'
        ])
        && request.resource.data.status in ['fulfilled', 'unavailable']
        && request.resource.data.respondedAt == request.time
        && request.resource.data.responseRequestId == resource.data.requestId
        && request.resource.data.consecutiveFailureCount is int
        && (
          (request.resource.data.status == 'fulfilled'
            && request.resource.data.latitude is number
            && request.resource.data.longitude is number
            && request.resource.data.accuracyMeters is number
            && request.resource.data.consecutiveFailureCount == 0
            && !request.resource.data.keys().hasAny(['failureReason']))
          || (request.resource.data.status == 'unavailable'
            && request.resource.data.failureReason in [
              'device_location_off', 'location_permission_missing',
              'no_location_fix', 'outside_monitoring_window'
            ]
            && (
              (request.resource.data.failureReason == 'outside_monitoring_window'
                && request.resource.data.consecutiveFailureCount
                  == resource.data.get('consecutiveFailureCount', 0))
              || (request.resource.data.failureReason != 'outside_monitoring_window'
                && request.resource.data.consecutiveFailureCount
                  == (resource.data.get('consecutiveFailureCount', 0) < 3
                    ? resource.data.get('consecutiveFailureCount', 0) + 1
                    : 3))
            )
          )
        );
      allow delete: if false;
    }

    match /monitoringPreferences/{uid} {
      allow get: if admin() || (activeEmployee() && request.auth.uid == uid);
      allow list: if admin();
      allow create, update: if activeEmployee()
        && request.auth.uid == uid
        && request.resource.data.keys().hasOnly([
          'userId', 'locationEnabled', 'callsEnabled', 'updatedAt'
        ])
        && request.resource.data.userId == uid
        && request.resource.data.locationEnabled is bool
        && request.resource.data.callsEnabled is bool
        && request.resource.data.updatedAt == request.time;
      allow delete: if false;
    }

    match /adminCommunicationSettings/{settingId} {
      allow get, list: if admin() && settingId in ['email', 'calls'];
      allow create, update: if admin()
        && settingId in ['email', 'calls']
        && request.resource.data.keys().hasAll([
          'excludedValues', 'updatedByUid', 'updatedAt'
        ])
        && request.resource.data.keys().hasOnly([
          'excludedValues', 'updatedByUid', 'updatedAt'
        ])
        && request.resource.data.excludedValues is list
        && request.resource.data.excludedValues.size() <= 250
        && request.resource.data.updatedByUid == request.auth.uid
        && request.resource.data.updatedAt == request.time;
      allow delete: if false;
    }

    match /adminEmailRecords/{emailId} {
      allow get, list: if admin();
      allow create: if admin()
        && request.resource.data.keys().hasAll([
          'mailboxAddress', 'counterpartAddress', 'direction', 'subject',
          'bodyPreview', 'recordClass', 'category', 'summary', 'analysisStatus',
          'receivedAt', 'recordedByUid', 'createdAt'
        ])
        && request.resource.data.keys().hasOnly([
          'mailboxAddress', 'counterpartAddress', 'direction', 'subject',
          'bodyPreview', 'recordClass', 'category', 'summary', 'analysisStatus',
          'receivedAt', 'recordedByUid', 'createdAt'
        ])
        && request.resource.data.mailboxAddress in [
          'pramod@echelbee.com', 'support@echelbee.com',
          'admin@echelbee.in', 'support@echelbee.in'
        ]
        && request.resource.data.counterpartAddress is string
        && request.resource.data.direction in ['incoming', 'outgoing']
        && request.resource.data.subject is string
        && request.resource.data.bodyPreview is string
        && request.resource.data.recordClass in ['analyzed', 'other']
        && request.resource.data.category in [
          'service', 'installation', 'sales', 'requirement', 'accounts', 'other'
        ]
        && request.resource.data.summary is string
        && request.resource.data.analysisStatus in ['manual', 'excluded']
        && request.resource.data.receivedAt is timestamp
        && request.resource.data.recordedByUid == request.auth.uid
        && request.resource.data.createdAt == request.time
        && (!excludedCommunicationValue(
          'email', request.resource.data.counterpartAddress
        ) || (request.resource.data.recordClass == 'other'
          && request.resource.data.analysisStatus == 'excluded'
          && request.resource.data.summary == ''));
      allow update, delete: if false;
    }

    match /adminPhoneCalls/{callId} {
      allow get, list: if admin();
      allow create: if admin()
        && request.resource.data.keys().hasAll([
          'phoneNumber', 'contactName', 'direction', 'durationSeconds',
          'callAt', 'recordClass', 'category', 'summary', 'analysisStatus',
          'recordedByUid', 'createdAt'
        ])
        && request.resource.data.keys().hasOnly([
          'phoneNumber', 'contactName', 'direction', 'durationSeconds',
          'callAt', 'recordClass', 'category', 'summary', 'analysisStatus',
          'recordedByUid', 'createdAt', 'transcript', 'transcriptLanguage',
          'transcriptionModel', 'recordingName', 'recordingSizeBytes',
          'autoCaptured', 'transcribedAt'
        ])
        && request.resource.data.phoneNumber is string
        && request.resource.data.contactName is string
        && request.resource.data.direction in ['incoming', 'outgoing']
        && request.resource.data.durationSeconds is number
        && request.resource.data.durationSeconds >= 0
        && request.resource.data.callAt is timestamp
        && request.resource.data.recordClass in ['analyzed', 'other']
        && request.resource.data.category in [
          'service', 'installation', 'sales', 'requirement', 'accounts', 'other'
        ]
        && request.resource.data.summary is string
        && request.resource.data.analysisStatus in [
          'manual', 'excluded', 'transcribed', 'recording_missing'
        ]
        && request.resource.data.recordedByUid == request.auth.uid
        && request.resource.data.createdAt == request.time
        && (!('transcript' in request.resource.data)
          || (request.resource.data.transcript is string
            && request.resource.data.transcript.size() <= 90000))
        && (!('transcriptLanguage' in request.resource.data)
          || request.resource.data.transcriptLanguage is string)
        && (!('transcriptionModel' in request.resource.data)
          || request.resource.data.transcriptionModel is string)
        && (!('recordingName' in request.resource.data)
          || (request.resource.data.recordingName is string
            && request.resource.data.recordingName.size() <= 180))
        && (!('recordingSizeBytes' in request.resource.data)
          || (request.resource.data.recordingSizeBytes is number
            && request.resource.data.recordingSizeBytes >= 0))
        && (!('autoCaptured' in request.resource.data)
          || request.resource.data.autoCaptured is bool)
        && (!('transcribedAt' in request.resource.data)
          || request.resource.data.transcribedAt == request.time)
        && (!excludedCommunicationValue(
          'calls', request.resource.data.phoneNumber
        ) || (request.resource.data.recordClass == 'other'
          && request.resource.data.analysisStatus == 'excluded'
          && request.resource.data.summary == ''
          && (!('transcript' in request.resource.data)
            || request.resource.data.transcript == '')));
      allow update, delete: if false;
    }

    match /callEvents/{eventId} {
      allow get, list: if admin()
        || (activeEmployee() && resource.data.userId == request.auth.uid);
      allow create: if activeEmployee()
        && (request.resource.data.keys().hasOnly([
          'userId', 'employeeName', 'state', 'eventAt'
        ])
        && request.resource.data.userId == request.auth.uid
        && request.resource.data.state in ['ringing', 'in_progress', 'ended_or_idle']
        && request.resource.data.eventAt == request.time
        || request.resource.data.keys().hasAll([
          'userId', 'employeeName', 'phoneNumber', 'state', 'startedAt',
          'endedAt', 'durationSeconds', 'eventAt'
        ])
        && request.resource.data.keys().hasOnly([
          'userId', 'employeeName', 'phoneNumber', 'state', 'startedAt',
          'endedAt', 'durationSeconds', 'eventAt'
        ])
        && request.resource.data.userId == request.auth.uid
        && request.resource.data.employeeName is string
        && request.resource.data.phoneNumber is string
        && request.resource.data.state == 'in_progress'
        && request.resource.data.startedAt == request.time
        && request.resource.data.endedAt == null
        && request.resource.data.durationSeconds == 0
        && request.resource.data.eventAt == request.time);
      allow update: if activeEmployee()
        && resource.data.userId == request.auth.uid
        && resource.data.state == 'in_progress'
        && request.resource.data.diff(resource.data).affectedKeys().hasOnly([
          'state', 'endedAt', 'durationSeconds'
        ])
        && request.resource.data.state == 'ended'
        && request.resource.data.endedAt == request.time
        && request.resource.data.durationSeconds is number
        && request.resource.data.durationSeconds >= 0;
      allow delete: if false;
    }

    match /loginLookupAttempts/{attemptId} {
      allow read, write: if false;
    }

    match /auditLogs/{logId} {
      allow get, list: if admin();
      allow create: if admin();
      allow update, delete: if false;
    }

    match /trash/{trashId} {
      allow get, list: if admin();
      allow create: if admin()
        && request.resource.data.keys().hasAll([
          'sourceCollection', 'sourceId', 'itemType', 'displayName',
          'displayDetails', 'state', 'deletedByUid', 'deletedAt', 'purgeAt'
        ])
        && request.resource.data.sourceCollection in [
          'serviceCalls', 'users', 'holidays', 'machines', 'customers',
          'salesLeads', 'salesTenders', 'salesQuotations'
        ]
        && request.resource.data.sourceId is string
        && request.resource.data.state == 'trashed'
        && request.resource.data.deletedByUid == request.auth.uid
        && request.resource.data.deletedAt is timestamp
        && request.resource.data.purgeAt is timestamp
        && request.resource.data.purgeAt > request.resource.data.deletedAt
        && (!('archivedData' in request.resource.data)
          || request.resource.data.archivedData is map);
      allow update: if admin()
        && resource.data.state == 'trashed'
        && (
          (request.resource.data.diff(resource.data).affectedKeys().hasOnly([
            'state', 'restoredByUid', 'restoredAt'
          ])
          && request.resource.data.state == 'restored'
          && request.resource.data.restoredByUid == request.auth.uid
          && request.resource.data.restoredAt == request.time)
          || (resource.data.sourceCollection == 'users'
            && request.resource.data.diff(resource.data).affectedKeys()
              .hasOnly(['archivedData'])
            && request.resource.data.archivedData is map)
        );
      allow delete: if admin()
        && resource.data.purgeAt is timestamp
        && resource.data.purgeAt <= request.time;
    }
  }
}

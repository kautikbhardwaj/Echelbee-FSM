# Build 54 database and API changes

Build 54 uses additive Firestore fields and collections. It does not rename or delete employee, attendance, leave, payroll, session, machine, service-call, or location records.

## Organization settings

Document: `appSettings/organization`.

Build 54 reads these values and falls back to the listed defaults if they are absent:

| Field | Default | Purpose |
| --- | ---: | --- |
| `locationFetchIntervalMinutes` | 7 | Target interval for scheduled location updates |
| `locationFailureThreshold` | 3 | Consecutive failed attempts before escalation; configurable from 1 to 10 |
| `locationRequestTimeoutSeconds` | 45 | Maximum wait for a manual location response; configurable from 5 to 300 |
| `minimumLocationAccuracyMeters` | 300 | Reject fixes outside the configured accuracy limit; 0 disables this check |
| `locationMovementThresholdMeters` | 25 | Minimum movement threshold before a location is marked changed |
| `locationHistoryAutoDelete` | false | Historical location cleanup remains disabled |
| `locationHistoryRetentionMode` | `manual_review_only` | No automatic location history deletion |
| `lateArrivalGraceMinutes` | 0 | Organization attendance grace period |
| `latePenaltyEvery` | 3 | Eligible late arrivals per proposed leave deduction |
| `latePenaltyLeaveType` | `Casual Leave` | Leave category for the proposed deduction |
| `latePenaltyApprovalRequired` | true | A penalty changes leave only after admin approval |
| `latePenaltyExcessPayrollPolicy` | `automatic_lop` | Process excess penalty days as Loss of Pay, or set `manual_review` to flag them and exclude them from automatic payroll |

The supplied migration script only adds settings that are missing. It does not overwrite current admin values and runs in dry-run mode unless `--apply` is supplied.

## Location records

### `locations/{captureId}`

Each successful capture remains an independent history record. Automatic captures use a deterministic employee-and-capture ID; a manual fetch uses its request ID. Captures at identical coordinates remain separate records.

Fields written by the Android service include `userId`, employee display metadata, `workDate`, `attendanceSessionId`, `source`, `latitude`, `longitude`, `accuracyMeters`, `capturedAt`, `serverSyncedAt`, `createdAt`, `fetchStatus`, device metadata, `networkStatus`, `locationServicesEnabled`, `trackingStatus`, `syncStatus`, `requestId`, `eventId`, and movement comparison fields. Capture time is the device fix time stored as a Firestore timestamp; server sync time is stored separately.

Offline location payloads are encrypted with an Android Keystore AES-GCM key and retained in the app's private files until acknowledged by Firestore. Replayed entries are ordered by capture time. A replay with an older capture time cannot replace the latest-location document.

### `currentLocations/{userId}`

This is the fast latest-location reference. Historical records are never replaced by updates to this document. Rules permit a new current reference only when its capture time is not older than the existing capture time.

### `locationAttemptEvents/{attemptId}`

Failed automatic and manual fetch attempts are immutable events, separate from successful fixes. They include `userId`, `attemptId`, `requestId` when applicable, `attemptNumber`, `source`, `status`, `failureType`, `failureReason`, device-reported GPS/mobile-data state when available, requester, session, `eventAt`, and `createdAt`.

### `locationRequests/{userId}`

The per-employee request coordinator holds one pending admin request, request ID, status, attempt date/count, and consecutive failure count. A success resets the consecutive failure count. A timeout closes only the request ID that was waiting and increments the failure count once.

## Alerts and notification mail

`supportAlerts/{alertId}` continues to drive admin-visible incidents. Build 54 adds optional `failureThreshold`, `requestId`, `lastSuccessfulLocation`, and `failedAttempts` fields for a manual-fetch escalation. Firestore rules validate their types and ensure the count reaches the configured threshold. Automatic Android alerts now store that threshold too.

`api/support-alert.php` accepts employee ID and monitoring diagnostics and sends the escalation to `support@echelbee.in`. It verifies Firebase ID tokens; a web admin reporting on behalf of an employee must have an active admin profile. Email delivery status is written to the associated alert. This PHP endpoint still requires a live WordPress/MilesWeb runtime for server-side verification and mail delivery.

## Employee sessions

`activeEmployeeSessions/{uid}` is the single active session record. Build 54 records the hashed stable Android device identifier, device label/platform, app version, session ID, status, and server timestamps for login and activity. Session revocations remain auditable and do not delete employee business records.

`employeeSessionEvents` is append-only for login/device registration/revocation auditing. Android ID identity is scoped by employee UID and application package. A device reset or unrecoverable device identity still requires an administrator session reset.

## Late-arrival approvals and leave ledger

`lateArrivalPenaltyRequests/{uid}_{period}_late_{group}` is idempotent by employee, month, and completed group. It records the linked attendance IDs/dates, grace period, leave type, proposed days, and pending/approved/rejected state. It does not deduct leave when created.

`lateArrivalPenaltyLedger/{transactionId}` records an approved deduction with the request reference, employee, period, amount, approving administrator, and timestamps. Rules prevent client deletion and require the linked request to be approved. The approval transaction can produce a negative balance; the employee balance is calculated from opening balance, accrual, approved leave, carry-forward, and approved penalty ledger entries. `latePenaltyExcessPayrollPolicy` chooses whether penalty days beyond paid leave are applied as Loss of Pay or flagged for manual review and withheld from automatic payroll.

## Indexes

`firestore.indexes.json` includes indexes for employee location history by `userId + capturedAt`, date-specific location history by `userId + workDate + capturedAt`, and location attempts by `userId + eventAt` and `userId + failureType + eventAt`. The employee history screen pages successful fixes and failed attempts from the server and exports all pages in the selected date range.

Indexes in this workspace are not active in Firebase until deployed. Wait for every index to finish building before relying on the corresponding history query in production.

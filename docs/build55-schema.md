# Build 55 Firestore schema delta

Build 55 is additive to the Build 54 schema described in `build54-schema.md`. No employee, attendance, leave, payroll, service-call, location, or session document is renamed or deleted.

## `locationRequests/{employeeUid}`

- New requests use a 128-bit secure random hexadecimal `requestId` in place of a clock-derived ID.
- New requests include `timeoutSeconds` (integer, 5–300), copied from the organization setting when the request is created. The rules use 45 seconds when this field is absent on a request created by an older portal.
- The per-employee coordinator still contains only the latest request. It is not a complete request history or push-delivery log.
- The Android client now updates a pending request only after a location history write succeeds and only when the request ID matches exactly. Automatic captures cannot fulfill it.
- Allowed Android failure reasons now include `request_timeout`, `stale_location_fix`, and `inaccurate_location_fix` in addition to the previous reasons. Failure counters may reach 10 to match the configurable organization threshold; existing records with lower values remain valid.

## `locations/{captureId}`

New automatic records use an employee ID, capture timestamp, and random UUID in the document ID. This prevents two independent captures made in the same millisecond from replacing one another. The encrypted offline queue retains that original ID so retries of the same event remain idempotent.

## `supportAlerts/{incidentId}`

No field migration is needed. The Android client now waits for this document to exist on the server before requesting email delivery. It sends the same `incidentId` to the email endpoint and updates this document's `emailStatus` after delivery. The portal continues to query this collection for open and resolved incidents.

## Deployment compatibility

The Firestore rule for `timeoutSeconds` accepts old request documents without this field. Deploy the rules before installing an APK that can report the newly allowed failure reasons. The existing Build 54 organization-settings migration remains dry-run by default and only adds missing settings; Build 55 introduces no new required organization setting.

Production validation must include a real manual request response, a timed-out request, an Android-reported stale or inaccurate fix, an incident shown in the portal, and an email referencing that same incident. Local compilation alone does not prove these paths.

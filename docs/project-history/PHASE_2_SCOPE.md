# Phase 2 — Scope and implementation status

**Status as of 20 November 2026:** The updated Phase 2 code and packages are being prepared in the shared workspace. The web site, Firebase rules, and Android runtime have not yet been switched to this build.

## Purpose

Digitize Ech El Bee's offline machine sales and service operations: customer service requests, machine/QR records, Admin scheduling and engineer assignment, field service and installation reports, signatures, PDFs, and work statistics.

## Implemented locally

- Admin service and installation work orders, turnaround time, distance from Jaipur, multi-engineer assignment, close/reopen, and open/overdue/on-hold statistics.
- Auto-assignment for calls up to and including 80 km, using lowest open workload and excluding employees on approved leave. Calls above 80 km remain for Admin assignment. Admin-entered distance remains the source of the 80 km decision.
- Engineer progress updates and on-hold remarks; completion captures customer and technician signatures and supports a physical-signature-pending print path.
- The work report form now contains all fields from the supplied blank installation PDF (58 fields) or service PDF (128 fields), organized into sections. It pre-fills information already on the work order.
- Generated completion PDFs use the supplied clean form layout, with entered values and signatures placed over the original form. The generated copy is flattened for printing and is not an interactive fillable PDF.
- Admin customer/machine register and printable QR labels. QR URLs use an opaque machine document ID; the prepared website script transfers that ID from the URL into the existing service form.
- A MilesWeb PHP intake bridge is prepared to create an unassigned `serviceCalls` document and send the support email without Cloud Functions or unrestricted public Firestore writes. Its setup guide uses a dedicated service account with a create-only custom IAM role and a key kept outside `public_html`.
- Phase 2 Firestore rules are prepared locally. They permit assigned engineers to read and update only their assigned work orders, including multi-engineer assignments; Admin retains work-order and customer/machine control.

## Not yet live or verified end to end

- The MilesWeb PHP handler and QR helper script still need installation and a Firebase service-account credential configured outside the public web folder. No credential is stored in this workspace.
- The Phase 2 web bundle and Firestore rules have not been published. The Android build has not been run on a physical device for Phase 2 acceptance.
- No live synthetic service ticket was created, assigned, completed, or scanned through a QR label in this implementation pass. Local PDF generation was checked with synthetic data.
- The service PDF output is visually based on the supplied form, but a print test on the target office printer remains outstanding.
- Customer-facing status notifications, automatic distance calculation, business-hours TAT, pausing the TAT during holds, and offline draft/sync remain open.

## Pending user files

- Customer/machine Excel workbook: import is deferred until the file and its column meanings are supplied.
- Sales quotation format: no quotation workflow has been invented; it remains deferred until the exact template is supplied.

## Decisions to settle before production acceptance

- Distance is entered by Admin. Confirm the Jaipur reference point and whether distance means road distance or straight-line distance before automating it.
- TAT currently uses calendar hours. Confirm whether it should use office hours and whether an on-hold status pauses the clock.
- Generated reports are stored with the work order in Firestore, with the report size capped so the document remains below Firestore's document limit. Confirm whether long-term report files should later move to a file-storage service.
- A physical signed paper copy can be printed and submitted in the office; the current app does not upload a scan of that paper copy.

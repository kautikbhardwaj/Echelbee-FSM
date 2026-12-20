# Communications mailbox setup

The communications dashboard can sync the four approved Inbox folders through the authenticated MilesWeb backend. It syncs when the Email dashboard opens and when an administrator taps **Sync inboxes**. Each run checks up to 50 recent Inbox messages per mailbox and stores new items once in the existing `adminEmailRecords` dashboard collection.

## Required connection details

| Mailbox | IMAP host | Port | Security | Login |
| --- | --- | ---: | --- | --- |
| `pramod@echelbee.com` | `imap.gmail.com` | 993 | TLS | Full mailbox address and Google app password |
| `support@echelbee.com` | `imap.gmail.com` | 993 | TLS | Full mailbox address and Google app password |
| `admin@echelbee.in` | `mail.echelbee.in` | 993 | TLS | Full mailbox address and its mailbox password |
| `support@echelbee.in` | `mail.echelbee.in` | 993 | TLS | Full mailbox address and its mailbox password |

For Gmail, IMAP must be enabled and each account needs an app password (Google requires 2-Step Verification for app passwords). For MilesWeb, use the mailbox's IMAP password. The account passwords must not be pasted into chat, committed to Git, or placed in Firestore or the public website.

## Private backend configuration

Add a `mailboxes` array to the existing private `runtime.json`, matching the structure in `milesweb-backend/runtime.example.json`. Keep that file in the backend's private directory, outside `public_html`, with access restricted to the backend service. The password value in each entry is a secret. Restart the backend after changing it.

The dashboard stores sender, subject, a short message excerpt, timestamps, a category, and a short text preview. It does not send mail or download attachments. Excluded sender addresses are kept in **Other** without a category or analyzed summary.

Categories are assigned on the backend using local keyword rules, so this feature adds no AI API usage or recurring service cost. A successful connection can be checked with the dashboard's sync result message.

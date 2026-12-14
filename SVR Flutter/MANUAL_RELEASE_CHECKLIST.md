# Production sign-off

- [ ] Record deployed mobile, backend and schema revisions. Restore a backup into isolated staging, verify counts, file availability, cron health and monitoring alerts. Record restore time and responsible owner. Pause rollout on duplicate fees, unavailable parent records or failed deletion.
- [ ] Supply disposable role fixtures and expected records for students, linked parents, assigned tutors and scoped admins. Obtain independent authorization and storage sign-off. Verify calendars, attendance, homework, marks, results, chat and attachments.
- [ ] Stage database/fee_replay.sql only after the comparison in the remediation report. Exercise synchronized devices, timeout, offline retry, installments, rejected evidence, multi-month UPI, manual verification, CSV reconciliation and receipts. Require finance sign-off on pending replacement rules.
- [ ] Verify login, recovery links, OAuth, notifications after boot and denial, account switches, expired sessions, kill/relaunch, low storage, interrupted uploads, AI downtime and TalkBack on low-end and current Android hardware. Check Sentry and System Health using synthetic errors.
- [ ] With disposable accounts verify in-app and public deletion, provider records, tokens, relationships, exported copies, retained receipts and support escalation. Document each retention period and guardian consent.
- [ ] Run flutter pub get --enforce-lockfile and tool/release_check.ps1 with mobile-only definitions and Play upload fingerprint. Review dependency advisories and licenses, Firebase project, asset links, merged permissions, version code and SDK. Verify [API target](https://support.google.com/googleplay/android-developer/answer/11926878) and [16 KB native support](https://developer.android.com/guide/practices/page-sizes) on generated APK splits.
- [ ] In Play Console confirm signing, testing eligibility, reviewer credentials for each role, accurate listing, audience, Families eligibility, content rating, ad declaration, permission disclosures, [Data Safety](https://support.google.com/googleplay/android-developer/answer/10144311) and [external deletion URL](https://support.google.com/googleplay/android-developer/answer/13327111).
- [ ] Review AI content reporting, classroom UGC moderation, reporting and blocking under [Play policies](https://support.google.com/googleplay/android-developer/answer/18977446). Document whether UPI buys in-person tuition or digital access before deciding [billing applicability](https://support.google.com/googleplay/android-developer/answer/9858738).
- [ ] Check pre-launch report, Android Vitals, crash alerts, scheduled jobs, quota and spending alerts. Approve staged rollout separately.

## Data inventory for owner review

| Data and purpose | Storage or recipient requiring confirmation | Retention and deletion evidence needed |
|---|---|---|
| Identity, contact, child details, roles and family links for enrollment | Supabase Auth, profiles, Google OAuth, device preferences | Guardian consent, cascade and token revocation |
| Attendance, assessments, messages, files and images for teaching | Supabase, device cache, Drive, tutor and family views | Enrollment and transcript schedule, attachments, backups |
| Fees, UTRs, screenshots, receipts, bank imports and payroll for reconciliation | Payment tables, UPI apps, exports, potential Drive and Sheets copies | Statutory exceptions, proof expiry, journal retention |
| Notifications, reminders and device tokens | Firebase, Expo, server subscriptions, WhatsApp handoff | Denial, unsubscribe and account removal |
| AI prompts, answer images, scores and comments | Next.js, configured model provider, feedback records | Provider terms, minors, consent and deletion |
| Errors, device context, account identifiers, activity analytics | Health reports, optional Sentry, Vercel logs, analytics tables | Redaction, retention periods and processor deletion |
| Session, drafts, queued writes, widget and temporary downloads | Device preferences, app files and user exports | Expiry, switching, logout and upgrade recovery |

This is a source-based inventory. Actual processor settings, legal basis, retention schedules and downstream deletion remain unverified.

# OpenPi task operations on SQL2022

The Viewer password is not required by the scheduled task. Windows manages the password of the scheduled task identity. The Viewer JWT is a separate secret.

## Token rotation

1. Sign in through the tenant web page and select Create access token in the profile.
2. On the trusted administration workstation run `.\Set-OpenPiViewer.ps1`. Enter the token at the masked prompt. Never use a literal token in the command line.
3. The script validates access with one bounded read, verifies the pinned public certificate, encrypts locally with CMS and sends the encrypted envelope and expiry to SQL2022 via PowerShell remoting. It replaces the single row in vault.OpenPiViewer. It does not revoke earlier tokens.
4. Start the daily pilot task once. Confirm a zero result and updated expiry and success metrics. If validation fails after saving, issue a replacement token. Check with the vendor before revoking prior tokens if overlap behavior is uncertain.

## Access and recovery

The non-exportable RSA private key was created under the gMSA in Cert:\CurrentUser\My. Only the public certificate is exported to the output directory. Database backups contain the encrypted envelope. A restore on a different host alone does not provide the key. Protect the gMSA profile and the server. An administrator controlling SQL2022 can modify task code or run a process as the gMSA. Reported JWT expiry is metadata, not proof of validity.

If the key is lost or approaching expiry, run the following under the gMSA on SQL2022 via a temporary scheduled task, verify the resulting thumbprint independently, update the pinned thumbprint in Set-OpenPiViewer.ps1 and provision a fresh token. Verify the new task before retiring the old key.

```powershell
$cert = New-SelfSignedCertificate -Subject 'CN=ShockPulseOpenPI Viewer Token' -Type DocumentEncryptionCert -CertStoreLocation Cert:\CurrentUser\My -KeyExportPolicy NonExportable -KeyLength 3072 -NotAfter (Get-Date).AddYears(2)
Export-Certificate -Cert $cert -FilePath 'C:\ProgramData\ShockPulseOpenPI\output\recipient.cer'
```

## Tasks and checks

SQL2022 runs the scripts in C:\ProgramData\ShockPulseOpenPI. Administrators and SYSTEM control the code. The gMSA has read and execute access and can modify only the output subdirectory within this tree. Keep this directory separate from the shared project source.

- Run.ps1 reads all 20 pilot channels in annual UTC windows starting in 2016. Use -L1P2 for the first pair only. A replay verifies duplicate handling. Capped responses fail closed.
- Run.ps1 -FutureAudit requests points from the audit time onward, ignores preceding points, and records future rows separately. The audit log uses an open-ended upper bound represented by 9999-12-31. Those runs are excluded from daily watermarks.
- Daily.ps1 refreshes all pilot channels from the earliest last verified window end minus seven days. It writes numeric health metrics, a run summary and local diagnostic events. A failed daily run leaves previous verified data intact. Inspect output\state.txt, fix the cause and restart the task. Recheck older history separately for late manual entries.
- Verify-OpenPiPilot.sql compares annual batch counts against stored rows through the historical cutoff. Investigate differences after late corrections. Matching uses the hash of each original JSON object plus its occurrence number. Corrections can coexist and need review before publishing.
- Standalone Run.ps1 only stages data. Daily.ps1 also calls openpi.PublishVerified (installed by 006-publish.sql in ShockPulseOpenPI). The publisher checks all staged history, including manual imports. Incomplete replay pairs block publication. Production runs record changed rows and leave SyncState untouched. Never fill gaps with zero.

## Seeq publication

Run 006-publish.sql in ShockPulseOpenPI with a client that supports GO after installing the schema and audit migration. The existing task identity needs EXECUTE on the procedure. The separately provisioned Seeq database user needs only CONNECT and SELECT on openpi.vSeeqSample. Deploy Daily.ps1 after the procedure. Keep the existing task name and schedule.

On 21 December 2026, 1,026,995 staged rows yielded 1,026,280 published points after excluding 701 redundant copies and quarantining 14 rows. The Seeq login read all 20 channels. A retry as the task database user and a scheduled task run each produced zero changes. The January 2024 UTC interval contained 8,366 points across all 20 channels. These are historical checks, not fixed thresholds for future runs.

The publisher retains the first original when separate runs differ only in created_at and the value, unit and quality match. Same-run duplicates and conflicting points go to production Quarantine as AmbiguousTimestamp. Existing approvals at those channel times are withdrawn. On 21 December 2026 the initial publication excluded 14 rows across six channels at 2023-03-26 01:00 UTC. Keep those originals for vendor review.

Check openpi.Quarantine with IsPilot=0 and ResolvedUtc IS NULL for publication exceptions. The existing quarantine metric covers pilot validation only. The daily JSON publicationChanges counts new approved and quarantined rows together. Publication rolls back on view mismatch. A later log delivery failure can leave a committed publication in place. Retry the task after fixing delivery, or run EXEC openpi.PublishVerified in ShockPulseOpenPI to retry publication alone.

## 17 December 2026 verification

The annual backfill on SQL2022 covered 220 channel windows up to 14:37:09 UTC. The pilot holds 989,872 raw samples and 35,378 daily values. All 20 annual totals matched the corresponding stored counts and all stored timestamps, values and source hashes passed read-back. Six channel/timestamp combinations have eight extra rows. L2 P4 left (28000) has values 89906 and 89907 at 2023-03-26 01:00 UTC. Six daily series still end in July 2025. Four end on 30 November 2026. A separate open-ended future check returned three rows at 2038-01-19 03:14:07 UTC. The previously observed 2050 rows were not returned in this check. Do not infer a vendor fix.

ShockPulseOpenPI-DailyPilot runs daily at 05:15 SQL2022 local time with two retries 20 minutes apart. Its manual verification reached 2026-12-17 14:41:08 UTC for 20 channels. ShockPulseOpenPI-Pilot is now an on-demand future audit only. Both run as the gMSA. The first automatic run is pending.

Zabbix host SQL2022 has items 137067–137070 and triggers 36174–36177. Alert conditions are token expiry within 14 days, no verified daily sync in 30 hours, task failure and quarantine growth. The metrics contain no token material. All four items and triggers returned without errors after the first checks. Token renewal remains manual. The current expiry is 2027-03-17 14:34:05 UTC.

## Daily pilot logs and recovery

Open `\\twence.local\LOG\ShockPulseOpenPI` for one JSON file per daily task invocation. File names include the UTC start and a unique ID. Each record includes the server, Windows identity, start and finish, import phase, import success and verified channel windows. Use firstRun and replay to locate the matching openpi.ImportLog rows. Accepted counts include previously stored points in the overlap. They do not measure newly inserted rows. No credentials, response bodies or sample values are logged. Existing central log readers and writers inherit access. Central retention is unchanged. The task has no central purge job.

The LOG namespace points to FS01 and FS02. Both grant TWENCE_BV\svc-OpenPi$ SMB Change on LOG. The explicit NTFS grant applies to the project folder only (create files, traverse, read attributes and write child files). The account was not added to the central writer group. Root NTFS permissions were unchanged. Effective access elsewhere depends on existing NTFS permissions.

The task first saves the run record under C:\ProgramData\ShockPulseOpenPI\output. A failed transfer leaves it queued for the next invocation and sets result.txt to 1. The log success flag describes the import, not the transfer. Check logError.txt for the transfer HRESULT and state.txt for the import stage. After restoring share access, start ShockPulseOpenPI-DailyPilot and confirm result.txt and logError.txt are zero and the queue is empty. Uploads use CreateNew. If an interrupted upload left an existing destination file, compare it with the queued file and preserve any partial copy under another name before retrying.

On 17 December 2026 two manual starts verified all 20 channels with 666 overlapping records per run, no inserts, no new quarantines and no replay differences. SQL run IDs were 648–687 and 688–727. The first import succeeded but log delivery failed with access denied. After granting SMB Change on both targets the second task exited with code 0 and delivered both files. SHA-256 hashes matched across FS01 and FS02. These were manual starts, not consecutive scheduled days.

## Daylight saving time validation

All six repeated channel/timestamp combinations in the historical pilot occur at 2023-03-26 01:00 UTC, the Dutch spring transition. Five groups repeat a value. L2 P4 left (28000) contains two values with the same original valid_at and created_at. The timing suggests a possible conversion issue but does not establish its cause. Keep all original samples and exclude ambiguous times from publication. Ask Explosion Power to confirm UTC semantics, source time zones, both DST transitions, duplicate handling and the day boundary for SP/d. Independently compare portal or export records around those transitions before release.

## Structured diagnostics and empty intervals

Source revision 2026-12-18. Deploy Daily.ps1, Run.ps1, Invoke-OpenPiPilot.ps1, OpenPiLog.ps1 and pilot.sql together to the existing SQL2022 code directory between runs. Preserve output, ACLs, the vault and task settings. Keep the previous five-file set (or previous four files before introduction of the helper) for rollback. No schema migration is required. Run Test-OpenPiLogging.ps1 from a source copy for isolated checks. It mocks SQL and HTTP. After deployment verify the next scheduled summary against the local events and numeric metrics.

Read C:\ProgramData\ShockPulseOpenPI\output\logs\pilot.jsonl as UTF-8 JSON Lines. OpenPiLog.ps1 rotates before the next write at 5 MiB and retains five older files (.1 newest to .5 oldest). These limits apply only to local diagnostics. Preserve queued files until confirmed delivered. Monitor queue size and central capacity separately. A local logging failure emits a PowerShell warning and allows the import to continue.

Filter by execution (also in daily JSON), component, UTC and event. elapsedMs measures time since component start. Channel details include requestMs, HTTP status (null without a response), UTC bounds, audit mode and SQL run IDs. Future audits use an open upper bound despite the nominal to field. A standalone OfflineTest rolls inserts back.

- INFO started, completed, samples_inserted, empty_response and no_new_samples describe normal progress. received counts source rows, accepted counts verified in-window samples including overlap, inserted counts new Sample rows in the first pass, and quarantined counts classified rows including repeats. A preceding point can be filtered out. Manual SP/d can be absent. Unknown days stay unknown. Never alarm on zero counts. Daily success requires matching verified pairs for all 20 channels per window, even if every count is zero.
- DEBUG collected adds request timing before SQL validation. Set OPENPI_DEBUG=1 in the process for troubleshooting and unset afterwards.
- WARNING transient_candidate flags possible transport or service issues. Check DNS, TLS, timeout, 408, 429 or 5xx. ERROR communication_failure means this request failed. The script makes one attempt with a 60-second timeout. Task Scheduler handles daily retries. SQL replay checks idempotency independently.
- ERROR authentication_failed means check 401/403 Viewer access or SQL login 18456. For viewer_unavailable check expiry. For CMS failures verify the task profile and private key before following Token rotation.
- ERROR unexpected_http_status or invalid_response requires checking the tenant contract. Expect HTTP 200 and data as an array or numeric-key object. For split_interval use shorter bounded windows. For processing_failed, replay_failed or replay_check_failed inspect SQL number, line and channel. Check inventory (51003), sample and quarantine read-back (51004/51005), permissions and duplicate inserts. Inspect quarantine reasons separately. Preserve originals.
- CRITICAL run_failed or failed marks a stopped runner or failed daily task. Check the preceding ERROR and stage. Missing import records means verification evidence is absent. For delivery_failed follow daily recovery above.

## Monitoring RAG

The ShockPulseOpenPI operations entry in \\twence.local\log\Monitoring\RAG\scripts is maintained through logfileparser Scripts\Core\RAG.ps1. Use Search-KnowledgeBase -Query 'ShockPulseOpenPI empty_response' and open FilePath for the full guidance. Update the same entry in place when changing event names or recovery procedures. Search scans Markdown and JSON by keyword. No separate embedding step is invoked by these functions. Keep credentials, payloads and private keys out of the store.

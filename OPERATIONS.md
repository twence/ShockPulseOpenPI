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
- Daily.ps1 refreshes all pilot channels from the earliest last verified window end minus seven days. It writes only numeric health metrics plus the run summary. A failed daily run leaves previous verified data intact. Inspect output\state.txt, fix the cause and restart the task. Recheck older history separately for late manual entries.
- Verify-OpenPiPilot.sql compares annual batch counts against stored rows through the historical cutoff. Investigate differences after late corrections. Matching uses the hash of each original JSON object plus its occurrence number. Corrections can coexist and need review before publishing.
- Pilot runs leave production checkpoints and Seeq untouched. Do not approve duplicate times or fill missing daily values with zero.

## 17 December 2026 verification

The annual backfill on SQL2022 covered 220 channel windows up to 14:37:09 UTC. The pilot holds 989,872 raw samples and 35,378 daily values. All 20 annual totals matched the corresponding stored counts and all stored timestamps, values and source hashes passed read-back. Six channel/timestamp combinations have eight extra rows. L2 P4 left (28000) has values 89906 and 89907 at 2023-03-26 01:00 UTC. Six daily series still end in July 2025. Four end on 30 November 2026. A separate open-ended future check returned three rows at 2038-01-19 03:14:07 UTC. The previously observed 2050 rows were not returned in this check. Do not infer a vendor fix.

ShockPulseOpenPI-DailyPilot runs daily at 05:15 SQL2022 local time with two retries 20 minutes apart. Its manual verification reached 2026-12-17 14:41:08 UTC for 20 channels. ShockPulseOpenPI-Pilot is now an on-demand future audit only. Both run as the gMSA. The first automatic run is pending.

Zabbix host SQL2022 has items 137067–137070 and triggers 36174–36177. Alert conditions are token expiry within 14 days, no verified daily sync in 30 hours, task failure and quarantine growth. The metrics contain no token material. All four items and triggers returned without errors after the first checks. Token renewal remains manual. The current expiry is 2027-03-17 14:34:05 UTC.

## Daily pilot logs and recovery

Open `\\twence.local\LOG\ShockPulseOpenPI` for one JSON file per daily task invocation. File names include the UTC start and a unique ID. Each record includes the server, Windows identity, start and finish, import phase, import success and verified channel windows. Use firstRun and replay to locate the matching openpi.ImportLog rows. Accepted counts include previously stored points in the overlap. They do not measure newly inserted rows. No credentials, response bodies or sample values are logged. Existing central log readers and writers inherit access. No automatic deletion was configured.

The LOG namespace points to FS01 and FS02. Both grant TWENCE_BV\svc-OpenPi$ SMB Change on LOG. The explicit NTFS grant applies to the project folder only (create files, traverse, read attributes and write child files). The account was not added to the central writer group. Root NTFS permissions were unchanged. Effective access elsewhere depends on existing NTFS permissions.

The task first saves the run record under C:\ProgramData\ShockPulseOpenPI\output. A failed transfer leaves it queued for the next invocation and sets result.txt to 1. The log success flag describes the import, not the transfer. Check logError.txt for the transfer HRESULT and state.txt for the import stage. After restoring share access, start ShockPulseOpenPI-DailyPilot and confirm result.txt and logError.txt are zero and the queue is empty. Uploads use CreateNew. If an interrupted upload left an existing destination file, compare it with the queued file and preserve any partial copy under another name before retrying.

On 17 December 2026 two manual starts verified all 20 channels with 666 overlapping records per run, no inserts, no new quarantines and no replay differences. SQL run IDs were 648–687 and 688–727. The first import succeeded but log delivery failed with access denied. After granting SMB Change on both targets the second task exited with code 0 and delivered both files. SHA-256 hashes matched across FS01 and FS02. These were manual starts, not consecutive scheduled days.

## Daylight saving time validation

All six repeated channel/timestamp combinations in the historical pilot occur at 2023-03-26 01:00 UTC, the Dutch spring transition. Five groups repeat a value. L2 P4 left (28000) contains two values with the same original valid_at and created_at. The timing suggests a possible conversion issue but does not establish its cause. Keep all original samples and exclude ambiguous times from publication. Ask Explosion Power to confirm UTC semantics, source time zones, both DST transitions, duplicate handling and the day boundary for SP/d. Independently compare portal or export records around those transitions before release.

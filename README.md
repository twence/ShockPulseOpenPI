# OpenPi history for Seeq and GE Historian

The goal is to retrieve up to ten years of Shock Pulse Generator and boiler process data from OpenPi, then keep the selected destination current. Explosion Power confirms that OpenPi hosts plant-specific boiler evaluations behind dedicated logins. [OpenPi](https://openpi.com/) · [Explosion Power](https://www.explosionpower.ch/en/boiler-process-improvement/)

## Seeq publication and daily monitoring

The [Seeq Workbench analysis](https://twence.seeq.site/workbook/0F1FD286-C32E-7530-9528-721B0DEC0E39/worksheet/0F1FD286-C495-7360-ACA0-CCF462128F5A) opens on January 2024. All 20 inventory signals were present after reload on 21 December 2026. Process validation is pending. See the [Dutch validation email](SEEQ-validation-nl.md).

SQL2022 runs ShockPulseOpenPI-DailyPilot at 05:15 local time. After staging and replay verification, Daily.ps1 calls [openpi.PublishVerified](006-publish.sql) to publish approved copies to Seeq. Each run queues a JSON summary and delivers it to `\\twence.local\LOG\ShockPulseOpenPI`. See [task operations](OPERATIONS.md) for recovery and outstanding checks.

## Verified tenant access

- Sign in at `https://explosionpower.openpi.com/login` with email and password, open the user profile, and select **Create access token**. On 17 December the webpage offered 7, 30, 90 and 365 days. A 7-day JWT was issued successfully on 1 December 2026.
- Send `Authorization: Bearer <token>` with `GET https://explosionpower.openpi.com/api/v1/channels/{channel_uuid}/values`. Find channel UUIDs in the channel page URLs. The supplied channel returned HTTP 200 and 3,825 rows without query parameters. The JSON envelope has `meta`, `data`, and `status`. Rows contain `valid_at`, `value`, `created_at`, and `origin`. The unauthenticated request returned HTTP 401.
- Each EG has individual Shock Pulse records and a separate daily average (SP/d), according to the project information. Confirm the channel mapping and earliest timestamp for each series.

## Explosion Power guidance

Simon Knellwolf clarified the following in reply to the 1 December 2026 pilot report.

- **Future timestamps** are unexpected. Explosion Power is investigating the cause. Keep affected rows separate with their original timestamps and values. Exclude them from operational history and sync checkpoints pending clarification.
- **Daily SP/d** values are calculated manually. Explosion Power is evaluating daily automation. Treat missing days as unknown and track coverage separately from raw Successful Cycles.
- **Successful Cycles** uses the Raw Value type. After a vendor change, an exact start match excludes the previous sample. Otherwise the response includes the last sample before the start when available. Retest both cases and the end boundary before loading. Apply `start <= valid_at < end` locally.
- **Access** is read-only through the current Viewer account. Simon described manual renewal with three-month validity. Track each issued token’s actual expiry because shorter lifetimes are available. An automated renewal endpoint is planned.

## OpenPi API details to confirm

Simon Knellwolf (simon.knellwolf@explosionpower.ch) is the Explosion Power contact for API documentation. Raymond Coenders is the application owner. Request the tenant's OpenAPI/Swagger file or endpoint list, including any read-only access requirements. The pilot identified 20 channels.

| Area | What to confirm |
| --- | --- |
| Authentication | Confirm whether a dedicated service account is available, how to revoke tokens, and whether old and new tokens can overlap. |
| Inventory | Plant and series discovery, stable identifiers, tag names, units, value types, quality codes, and access to archived or renamed tags. Identify raw measurements, calculated series, and discrete Shock Pulse events. |
| History | Raw sample endpoint, date parameter format and timezone, timestamp precision, range boundaries, ordering, pagination, maximum points and time range, and rate limits. Confirm earliest retrievable timestamps per series and any retention or downsampling. |
| Bulk delivery | Ask whether a bulk historical export can preserve source IDs, timestamps, values, units, quality, and event IDs. Confirm how to identify corrections older than the overlap period. |

Store tokens in the runtime secret store. Track expiry, rotate before expiry, and confirm whether token rotation permits overlap. Keep credentials and tokens out of diagnostics and sanitized examples.

## Destination paths

| Need | Integration path |
| --- | --- |
| GE Historian or both products | Load OpenPi data into dedicated Proficy tags using the write interface supported by the installed version. Proficy documents a Write Tag Data REST API. Seeq can then query those tags via its GE Vernova Proficy connector using the Historian User API. See the HISTORIAN02 inventory below for the installed builds and the checks still needed. [Proficy REST API reference](https://www.ge.com/digital/documentation/historian/version2023/pdfs/rest_apis_ref_manual.pdf#page=192) · [Seeq Proficy connector](https://support.seeq.com/latest/on-premise/ge-proficy) |
| Seeq only | Stage the history in a supported SQL database and expose it through Seeq's SQL Connector. Map time series to signals and evaluate conditions for events with durations. A custom Connector SDK implementation is also available if direct OpenPi access is required and the API supports interactive historical reads. [Seeq SQL Connector](https://support.seeq.com/latest/cloud/sql) · [Seeq Connector SDK](https://support.seeq.com/latest/cloud/seeq-apis-and-sdks) |

### HISTORIAN02 inventory

Read-only inspection on 4 December 2026 confirmed that `HISTORIAN02.twence.local` runs Windows Server 2022 Datacenter (build 20348) and GE Proficy Historian 2023 with SIM6. Version evidence came from Windows installed-product entries and the binaries configured for the Historian services.

| Component | Observed version or state |
| --- | --- |
| Proficy Historian 2023 base and Collectors 2023 packages | `11.0.6093.0` |
| Historian 2023 SIM6 and running x64 Data Archiver | `11.0.6170.0`. The archiver listens on TCP 13000 and 14000. |
| Historian Enterprise, REST API, and Web-based Clients 2023.1 packages | `11.0.6163.0` |
| Web and authentication services | Historian Tomcat and Proficy Authentication Tomcat were running and listening on TCP 8070 and 9480, respectively. Their PostgreSQL services were running. |
| Collectors | Calculation, File, CCU OPC UA, Simulation, and Windows Performance Counters were running. The Biogas OPC UA collector was stopped and disabled. |
| Other services | The remote collector management agent, Indexing Service, and Model Service were running. Archive Ingestion and Diagnostics Manager were stopped. |

From the inspection workstation, HTTPS on port 443 presented an untrusted certificate chain, and the connection to port 8443 timed out. An unauthenticated HEAD request to the REST tags route on Tomcat's HTTP port 8070 returned HTTP 403. The HTTPS proxy routes are documented below. TLS trust and authenticated access from the integration host still need confirmation.

Before backfilling, verify authenticated historical reads and use a dedicated test tag to verify backdated writes, raw read-back, compression, retention, and retry behavior. The version-matched manual describes the Write Tag Data and raw sample APIs. [Proficy Historian 2023 REST API reference](https://www.ge.com/digital/documentation/historian/version2023/pdfs/rest_apis_ref_manual.pdf#page=192)

### Zabbix monitoring

On 4 December 2026, the enabled `Historian02` host in Zabbix (host ID `10736`) had service-state and TCP listener checks, including Tomcat on 8070 and authentication on 9480. The host is monitored directly by the Zabbix server. The host now has the enabled **Historian REST API availability** web scenario (ID `15`). It runs every minute and expects HTTP 401 from an unauthenticated GET to the REST tags endpoint on HTTPS 443. Certificate chain verification is disabled for this scenario and hostname verification is enabled.

The OPC architecture notes identify ports 443 and 5000 as HTTP server listeners. A read-only check on HISTORIAN02 confirmed that the running GE Operations Hub reverse proxy listens on HTTPS 443 and forwards `/historian-rest-api/` to `http://localhost:8070/historian-rest-api/` and `/uaa/` to `http://localhost:9480/uaa/`. Use the HTTPS front end for remote monitoring. DNS currently resolves `historian.twence.local` as a CNAME for `historian02.twence.local`. Validate certificate hostname coverage before switching the check to the alias. [OPC Historian monitoring notes](../OPC-Historian-2026-06-15/zabbix_monitoring_prompt.md)

From `zabbix.twence.local`, a GET to `https://HISTORIAN02.twence.local/historian-rest-api/v1/tags` failed TLS verification because of a self-signed certificate in the chain. A direct HTTP request to port 8070 timed out from the same server.

The uptime scenario checks that the HTTPS route responds and requires authentication. For an end-to-end check, establish trust in the issuing CA on the Zabbix server, then use a read-only Historian identity to read a dedicated test tag and validate the response.

## SQL2022 implementation status (17 December 2026)

SQL2022 hosts ShockPulseOpenPI in FULL recovery. Only SQL2022 can retrieve the managed password for TWENCE_BV\svc-OpenPi$. A temporary scheduled task verified SELECT, INSERT and UPDATE in the openpi schema over local shared memory. The test table and task were removed. The daily pilot is separate from production publication. Remote SQL certificate trust failed from the inspection workstation. Validate trust from the Seeq agent before connecting.

The weekly full and daily transaction log SQL Agent jobs include ShockPulseOpenPI. E:\backup holds one weekly full file and 14 rotating daily log files. Same-day retries append based on msdb backup history. Initial backups passed VERIFYONLY. Check scheduled execution and perform a separate restore test.

On zabbix.twence.nl, SQL2022 discovery created seven database triggers (36167–36173). Database state and full/log backup ages returned data without errors. Review the inherited differential backup trigger and thresholds against the actual weekly full and daily log schedule. The pilot reports task status, time since last verified sync, quarantine count and token expiry through numeric files. Track SP/d coverage separately.

### SQL pilot

See [task operations](OPERATIONS.md) for credential rotation, recovery and verification. The one-time migrations [001-schema.sql](001-schema.sql) and [002-channels.sql](002-channels.sql) have already run on SQL2022. They create five tables, the Seeq view and 20 inventory records. The view omits pilot rows, unapproved points, ambiguous timestamps and future dates.

Additional SQL migrations [003](003-vault.sql), [004](004-run-indexes.sql) and [005](005-audit.sql) add the CMS vault, run indexes and future-audit discriminator. The gMSA has SELECT on the encrypted token row and uses a private key in its Windows user certificate store. Replacing the token requires a separate administrator. See [rotation instructions](OPERATIONS.md).

Run `./Invoke-OpenPiPilot.ps1 -OfflineTest` locally on SQL2022 with [pilot.sql](pilot.sql) alongside it. The offline fixture exercises both L1 P4 left channels, interval boundaries, duplicate events, quarantine and replay inside a rolled-back transaction. SQL identity counters can advance.

For live reads, the script uses a SecureString ViewerToken or accepts pre-fetched API envelopes keyed by channel UUID via -Responses and stores pilot rows only. Default window is 1–8 January 2025 UTC, end exclusive. Use explicit UTC offsets for From and To. The pilot accepts Unix seconds and ISO timestamps with offsets, preserves each JSON object and uses exact JSON text plus occurrence number for replay. Confirm timestamp format, units, quality, API status and correction semantics with real responses before expanding. Reordered JSON properties can produce new hashes. Split capped windows manually. Failed transactions roll back their log entry. No production checkpoint is advanced.

On 17 December 2026 the read-only L1 P2 pilot (-L1P2) used 1 June to 8 June 2024 UTC, end exclusive. SQL2022 received only the response bodies over PowerShell remoting. After filtering one preceding raw point, SQL read-back matched 148 raw points and four daily values. No quality field was populated. Replay added zero rows. The 152 pilot rows remain isolated from Seeq and SyncState. An exact raw start returned a numerically keyed data object, while an in-between start returned a preceding point. Support both arrays and numeric objects. Confirm end handling across more channels before backfill.

## Ten-year backfill

### Twence Hengelo inventory and sizing

On 1 December 2026, the NL-000075 Twence Hengelo channel page listed 20 channels across ten generator positions. The [channel inventory](channel-inventory.csv) contains all names, UUIDs, counts, UTC ranges, API response sizes, and timings. Each channel was read once without query parameters. All 20 returned HTTP 200. Only inventory and measurement metadata were saved.

| Series | Channels | Portal rows | Rows returned |
| --- | ---: | ---: | ---: |
| Raw successful-cycle counters | 10 | 986,131 | 863,412 |
| Daily SP/d | 10 | 33,878 | 33,878 |
| Total | 20 | 1,020,009 | 897,290 |

Four raw channels returned exactly 100,000 rows each on the first read. Follow-up date-filtered requests recovered all 122,719 additional rows, bringing the combined count to 1,020,009. Raw history starts in March to June 2016. Nine daily series end in July 2025 and one in November 2026. Some raw values have future timestamps, including API timestamps in 2050 that exceed the portal maxima for those channels. Retain the source timestamps and clarify their meaning before importing them as operational history. The portal counts include all displayed history and are not restricted to an exact ten-year window.

### Verified historical query parameters

`GET /api/v1/channels/{channel_uuid}/values?from_valid_at=1735689600&to_valid_at=1738368000&limit=100000`

- `from_valid_at` and `to_valid_at` accept Unix timestamps in seconds. Before the reported change to start handling, a test with identical start and end bounds included the sample at that timestamp. The API also returned a preceding sample, including for a window without any samples inside it. Filter returned values to the intended window before counting or loading them.
- `limit=100001` returned HTTP 422 with `max limit = 100000`. A bounded request with `limit=2` returned three rows including the preceding point. The tested `offset`, `page`, and `skip` forms returned the same first two samples as the control.
- For the four capped channels, requests with `from_valid_at` set to the last timestamp from the first read plus one second, and no upper bound, yielded 36,726, 35,827, 24,241, and 25,925 new rows after dropping one repeated boundary point per response. Each combined count matched the portal.
- For repeatable backfills, use bounded windows, apply a client-side half-open filter, and split any window that reaches the request limit. This avoids advancing past any equal-timestamp rows at a capped boundary. Reconcile results against the expected coverage and counts.

The 20 sequential reads took 35 seconds including JSON parsing and timestamp profiling and produced 81.2 MB of response bodies. At the observed density, full history is approximately 92 MB of JSON. Budget roughly one to two minutes for extraction and parsing if larger reads or paging perform similarly. This excludes upload, database validation, rate-limit delays, and retries.

SQL Server 2022 Standard is suitable at this scale. Allow roughly 65–165 MB for a compact typed sample table and indexes using a planning range of 64–160 bytes per sample. This excludes raw JSON, transaction logs, and backups. Use stable channel IDs and index by channel and UTC sample time. Verify duplicate-timestamp behavior before enforcing uniqueness. Express has a 10 GB per-database limit and sufficient space for this inventory. PostgreSQL is another supported Seeq SQL source if it is already operated locally. If GE Proficy is the designated historian, it can hold the data directly and serve Seeq through its native connector. [SQL Server 2022 edition limits](https://learn.microsoft.com/en-us/sql/sql-server/editions-and-components-of-sql-server-2022/?view=sql-server-ver16) · [Seeq SQL Connector](https://support.seeq.com/latest/cloud/sql) · [Seeq Proficy connector](https://support.seeq.com/latest/on-premise/ge-proficy)

### Backfill procedure

1. Pick representative analog tags and Shock Pulse events. Read one recent interval and one near the oldest expected date. Compare API coverage with the OpenPi UI or a vendor export. Check original timestamps, precision, units, quality, and window boundaries.
2. Measure sample volume and export throughput before choosing batch sizes. At one sample per minute, a continuously sampled tag has roughly 5.26 million rows over ten years. At one sample per second it has roughly 316 million. Use actual counts by tag and time period for sizing.
3. Use a vendor bulk export if it meets the fidelity requirements. For API reads, use bounded UTC windows and split windows that reach the request limit. Verify boundary inclusion and take care with source-local timestamps around daylight-saving transitions. Preserve distinct events that share a timestamp.
4. Persist completed ranges per series after confirmed destination writes. Make retries safe by using stable source IDs and verifying the destination's duplicate and correction behavior. Reconcile sample counts, oldest and newest timestamps, and representative values against destination read-back. Record gaps and their cause where known.
5. Capture a cutover time for the historical run. For daily sync, start seven days before the last verified range end and read through a fixed UTC cutoff. Simon suggested a week of overlap for late arrivals and corrections. Reconcile changed and repeated rows before advancing the checkpoint. Test a retry and a correction on a dedicated test tag or dataset before scaling. Check older ranges periodically for manual SP/d updates and corrections outside the overlap.

Seeq publication is active. Future-dated samples remain quarantined. Review stale daily series separately. The GE Historian load remains pending.

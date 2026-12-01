# OpenPi history for Seeq and GE Historian

The goal is to retrieve up to ten years of Shock Pulse Generator and boiler process data from OpenPi, then keep the selected destination current. Explosion Power confirms that OpenPi hosts plant-specific boiler evaluations behind dedicated logins. [OpenPi](https://openpi.com/) · [Explosion Power](https://www.explosionpower.ch/en/boiler-process-improvement/)

## Verified tenant access

- Sign in at `https://explosionpower.openpi.com/login` with email and password, open the user profile, and select **Create access token**. The webpage offers 7, 30, and 90 days. A 7-day JWT was issued successfully on 1 December 2026.
- Send `Authorization: Bearer <token>` with `GET https://explosionpower.openpi.com/api/v1/channels/{channel_uuid}/values`. Find channel UUIDs in the channel page URLs. The supplied channel returned HTTP 200 and 3,825 rows without query parameters. The JSON envelope has `meta`, `data`, and `status`. Rows contain `valid_at`, `value`, `created_at`, and `origin`. The unauthenticated request returned HTTP 401.
- Each EG has individual Shock Pulse records and a separate daily average (SP/d), according to the project information. Confirm the channel mapping and earliest timestamp for each series.

## OpenPi API details to confirm

Simon Knellwolf (simon.knellwolf@explosionpower.ch) is the Explosion Power contact for API documentation. Raymond Coenders is the application owner. Request the tenant's OpenAPI/Swagger file or endpoint list, including any read-only access requirements. The reported figure of around 20 may refer to OpenPi channels. Confirm the channel inventory and the API endpoint count with Simon.

| Area | What to confirm |
| --- | --- |
| Authentication | Confirm whether OpenPi supports automated token renewal, revocation, overlapping rotation, and a read-only service account. |
| Inventory | Plant and series discovery, stable identifiers, tag names, units, value types, quality codes, and access to archived or renamed tags. Identify raw measurements, calculated series, and discrete Shock Pulse events. |
| History | Raw sample endpoint, date parameter format and timezone, timestamp precision, range boundaries, ordering, pagination, maximum points and time range, and rate limits. Confirm earliest retrievable timestamps per series and any retention or downsampling. |
| Bulk delivery | Ask whether a bulk historical export can preserve source IDs, timestamps, values, units, quality, and event IDs. Confirm how late arrivals or corrections are exposed. |

Store tokens in the runtime secret store. Track expiry, rotate before expiry, and confirm whether token rotation permits overlap. Keep credentials and tokens out of diagnostics and sanitized examples.

## Destination paths

| Need | Integration path |
| --- | --- |
| GE Historian or both products | Load OpenPi data into dedicated Proficy tags using the write interface supported by the installed version. Proficy documents a Write Tag Data REST API. Seeq can then query those tags via its GE Vernova Proficy connector using the Historian User API. Confirm the installed version, write permissions, backdated write behavior, compression, and retention. [Proficy REST API reference](https://www.ge.com/digital/documentation/historian/version2022/pdfs/rest_apis_ref_manual.pdf#page=142) · [Seeq Proficy connector](https://support.seeq.com/latest/on-premise/ge-proficy) |
| Seeq only | Stage the history in a supported SQL database and expose it through Seeq's SQL Connector. Map time series to signals and evaluate conditions for events with durations. A custom Connector SDK implementation is also available if direct OpenPi access is required and the API supports interactive historical reads. [Seeq SQL Connector](https://support.seeq.com/latest/cloud/sql) · [Seeq Connector SDK](https://support.seeq.com/latest/cloud/seeq-apis-and-sdks) |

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

- `from_valid_at` and `to_valid_at` accept Unix timestamps in seconds. A test with identical start and end bounds included the sample at that timestamp. The API also returned a preceding sample, including for a window without any samples inside it. Filter returned values to the intended window before counting or loading them.
- `limit=100001` returned HTTP 422 with `max limit = 100000`. A bounded request with `limit=2` returned three rows including the preceding point. The tested `offset`, `page`, and `skip` forms returned the same first two samples as the control.
- For the four capped channels, requests with `from_valid_at` set to the last timestamp from the first read plus one second, and no upper bound, yielded 36,726, 35,827, 24,241, and 25,925 new rows after dropping one repeated boundary point per response. Each combined count matched the portal.
- For repeatable backfills, use bounded windows, apply a client-side half-open filter, and split any window that reaches the request limit. This avoids advancing past any equal-timestamp rows at a capped boundary. Reconcile results against the expected coverage and counts.

The 20 sequential reads took 35 seconds including JSON parsing and timestamp profiling and produced 81.2 MB of response bodies. At the observed density, full history is approximately 92 MB of JSON. Budget roughly one to two minutes for extraction and parsing if larger reads or paging perform similarly. This excludes upload, database validation, rate-limit delays, and retries.

SQL Server 2022 Standard is suitable at this scale. Allow roughly 65–165 MB for a compact typed sample table and indexes using a planning range of 64–160 bytes per sample. This excludes raw JSON, transaction logs, and backups. Use stable channel IDs and index by channel and UTC sample time. Verify duplicate-timestamp behavior before enforcing uniqueness. Express has a 10 GB per-database limit and sufficient space for this inventory. PostgreSQL is another supported Seeq SQL source if it is already operated locally. If GE Proficy is the designated historian, it can hold the data directly and serve Seeq through its native connector. [SQL Server 2022 edition limits](https://learn.microsoft.com/en-us/sql/sql-server/editions-and-components-of-sql-server-2022/?view=sql-server-ver16) · [Seeq SQL Connector](https://support.seeq.com/latest/cloud/sql) · [Seeq Proficy connector](https://support.seeq.com/latest/on-premise/ge-proficy)

### Backfill procedure

1. Pick representative analog tags and Shock Pulse events. Read one recent interval and one near the oldest expected date. Compare API coverage with the OpenPi UI or a vendor export. Check original timestamps, precision, units, quality, and window boundaries.
2. Measure sample volume and export throughput before choosing batch sizes. At one sample per minute, a continuously sampled tag has roughly 5.26 million rows over ten years. At one sample per second it has roughly 316 million. Use actual counts by tag and time period for sizing.
3. Use a vendor bulk export if it meets the fidelity requirements. For API reads, use bounded UTC windows and page within each window. Verify boundary inclusion and take care with source-local timestamps around daylight-saving transitions. Preserve distinct events that share a timestamp.
4. Persist completed ranges per series after confirmed destination writes. Make retries safe by using stable source IDs and verifying the destination's duplicate and correction behavior. Reconcile sample counts, oldest and newest timestamps, and representative values against destination read-back. Record gaps and their cause where known.
5. Capture a cutover time for the historical run. Start incremental sync from that boundary with a measured overlap for late data, and verify that the two runs leave no gap.

The read pilot reconciled counts across all 20 channels. Validate future-dated samples and stale daily series before the destination load.

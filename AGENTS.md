# ShockPulseOpenPI

This project investigates an OpenPi data integration for Shock Pulse Generator and boiler process history. Start with [README.md](README.md) for verified sources, open API questions, and the backfill plan.

Use the tenant's documented API contract for authentication, series discovery, and historical reads. Keep account credentials and tokens out of tracked files, logs, and examples. Use read-only OpenPi access and a dedicated test tag or dataset for initial destination writes.

Preserve original sample times, values, units, and available quality. Verify read-back and retry behavior before scaling a backfill.

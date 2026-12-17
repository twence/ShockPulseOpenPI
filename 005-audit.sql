USE ShockPulseOpenPI;
ALTER TABLE openpi.ImportLog ADD IsFutureAudit bit NOT NULL CONSTRAINT DF_ImportLog_IsFutureAudit DEFAULT 0;

USE ShockPulseOpenPI;
CREATE INDEX IX_Sample_Run ON openpi.Sample(RunId);
CREATE INDEX IX_Quarantine_Run ON openpi.Quarantine(RunId);

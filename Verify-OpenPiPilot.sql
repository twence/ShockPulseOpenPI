USE ShockPulseOpenPI;
SET NOCOUNT ON;
WITH coverage AS (
 SELECT OpenPiChannelUuid,WindowStartUtc,WindowEndUtc,AcceptedCount,
 ROW_NUMBER() OVER(PARTITION BY OpenPiChannelUuid,WindowStartUtc ORDER BY RunId DESC) AS rn
 FROM openpi.ImportLog
 WHERE IsPilot=1 AND IsFutureAudit=0 AND RunStatus='Verified'
 AND MONTH(WindowStartUtc)=1 AND DAY(WindowStartUtc)=1 AND CONVERT(time,WindowStartUtc)='00:00'
), totals AS (
 SELECT OpenPiChannelUuid,COUNT(*) AS intervals,SUM(AcceptedCount) AS expected,MAX(WindowEndUtc) AS cutoff
 FROM coverage WHERE rn=1 GROUP BY OpenPiChannelUuid
), observed AS (
 SELECT s.OpenPiChannelUuid,COUNT_BIG(*) AS stored,COUNT_BIG(DISTINCT SampleTimeUtc) AS distinct_times,
 MIN(SampleTimeUtc) AS oldest,MAX(SampleTimeUtc) AS newest,
 SUM(CASE WHEN DATEDIFF_BIG(second,'19700101',SampleTimeUtc)=TRY_CONVERT(bigint,JSON_VALUE(SourceJson,'$.valid_at'))
 AND SampleValue=TRY_CONVERT(decimal(38,15),JSON_VALUE(SourceJson,'$.value'))
 AND SourceHash=HASHBYTES('SHA2_256',SourceJson) THEN 0 ELSE 1 END) AS mismatches
 FROM openpi.Sample s JOIN totals t ON t.OpenPiChannelUuid=s.OpenPiChannelUuid
 WHERE s.IsPilot=1 AND s.SampleTimeUtc<t.cutoff GROUP BY s.OpenPiChannelUuid
)
SELECT c.ChannelName,t.intervals,t.expected,o.stored,o.stored-o.distinct_times AS extra_same_time,
 o.mismatches,o.oldest,o.newest
FROM openpi.Channel c LEFT JOIN totals t ON t.OpenPiChannelUuid=c.OpenPiChannelUuid
LEFT JOIN observed o ON o.OpenPiChannelUuid=c.OpenPiChannelUuid
ORDER BY c.ChannelName OPTION(MAXDOP 2);
SELECT Reason,COUNT(*) AS rows_in_quarantine,MIN(SampleTimeUtc) AS earliest,MAX(SampleTimeUtc) AS latest
FROM openpi.Quarantine WHERE IsPilot=1 GROUP BY Reason;
SELECT (SELECT COUNT(*) FROM openpi.vSeeqSample) AS visible,
 (SELECT COUNT(*) FROM openpi.SyncState) AS production_checkpoints;

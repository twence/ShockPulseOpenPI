CREATE OR ALTER PROCEDURE openpi.PublishVerified
AS
BEGIN
 SET NOCOUNT ON;
 SET XACT_ABORT ON;
 SET TRANSACTION ISOLATION LEVEL SERIALIZABLE;
 BEGIN TRAN;
 DECLARE @lock int, @now datetime2=SYSUTCDATETIME();
 EXEC @lock=sys.sp_getapplock @Resource='openpi.PublishVerified',@LockMode='Exclusive',@LockTimeout=5000;
 IF @lock<0 THROW 51100,'Publisher busy',1;

 -- Only publish after matching verified replays of each source window.
 IF EXISTS (SELECT 1 FROM openpi.ImportLog WHERE IsPilot=1 AND IsFutureAudit=0
   GROUP BY OpenPiChannelUuid,WindowStartUtc,WindowEndUtc
   HAVING COUNT(*)<2 OR COUNT(AcceptedCount)<>COUNT(*) OR COUNT(QuarantineCount)<>COUNT(*)
     OR MIN(AcceptedCount)<>MAX(AcceptedCount) OR MIN(QuarantineCount)<>MAX(QuarantineCount)
     OR SUM(IIF(RunStatus='Verified',1,0))<>COUNT(*))
   THROW 51101,'Unverified pilot windows',1;

 SELECT OpenPiChannelUuid,SampleTimeUtc,MIN(SampleId) firstId,COUNT(*) copies,
   CONVERT(bit,0) blocked
 INTO #g FROM openpi.Sample WHERE IsPilot=1 AND SampleTimeUtc<=@now
 GROUP BY OpenPiChannelUuid,SampleTimeUtc;
 CREATE UNIQUE CLUSTERED INDEX ix ON #g(OpenPiChannelUuid,SampleTimeUtc);

 -- Accept only cross-run repeats identical except for vendor creation time.
 UPDATE g SET blocked=1 FROM #g g
 JOIN openpi.Sample a ON a.SampleId=g.firstId
 JOIN openpi.Sample b ON b.OpenPiChannelUuid=g.OpenPiChannelUuid AND b.SampleTimeUtc=g.SampleTimeUtc
 WHERE g.copies>1 AND b.IsPilot=1 AND b.SampleId<>a.SampleId AND
 (a.RunId=b.RunId OR b.Occurrence<>1 OR a.Occurrence<>1
  OR a.SampleValue<>b.SampleValue OR a.SourceUnit<>b.SourceUnit OR a.Quality IS DISTINCT FROM b.Quality
  OR JSON_MODIFY(a.SourceJson,'$.created_at',NULL) COLLATE Latin1_General_100_BIN2
     <>JSON_MODIFY(b.SourceJson,'$.created_at',NULL)
  OR EXISTS (SELECT 1 FROM openpi.Sample x WHERE x.RunId=b.RunId AND x.OpenPiChannelUuid=b.OpenPiChannelUuid
     AND x.IsPilot=1 AND x.SampleTimeUtc=b.SampleTimeUtc AND x.SampleId<>b.SampleId));

 UPDATE p SET Approved=0 FROM openpi.Sample p JOIN #g g
 ON g.OpenPiChannelUuid=p.OpenPiChannelUuid AND g.SampleTimeUtc=p.SampleTimeUtc
 WHERE p.IsPilot=0 AND p.Approved=1 AND g.blocked=1;

 SELECT s.SampleId,s.OpenPiChannelUuid,s.SampleTimeUtc,g.blocked INTO #delta
 FROM #g g JOIN openpi.Sample s ON s.OpenPiChannelUuid=g.OpenPiChannelUuid AND s.SampleTimeUtc=g.SampleTimeUtc
 WHERE s.IsPilot=1 AND (
 (g.blocked=0 AND s.SampleId=g.firstId AND NOT EXISTS
  (SELECT 1 FROM openpi.Sample p WHERE p.IsPilot=0 AND p.OpenPiChannelUuid=g.OpenPiChannelUuid AND p.SampleTimeUtc=g.SampleTimeUtc))
 OR (g.blocked=1 AND NOT EXISTS (SELECT 1 FROM openpi.Quarantine q WHERE q.IsPilot=0
  AND q.OpenPiChannelUuid=s.OpenPiChannelUuid AND q.SourceHash=s.SourceHash AND q.Occurrence=s.Occurrence)));

 DECLARE @runs TABLE(id bigint,channel uniqueidentifier PRIMARY KEY);
 INSERT openpi.ImportLog(OpenPiChannelUuid,IsPilot,WindowStartUtc,WindowEndUtc,AcceptedCount,QuarantineCount)
 OUTPUT inserted.RunId,inserted.OpenPiChannelUuid INTO @runs
 SELECT OpenPiChannelUuid,0,MIN(SampleTimeUtc),DATEADD(nanosecond,100,MAX(SampleTimeUtc)),
 SUM(IIF(blocked=0,1,0)),SUM(IIF(blocked=1,1,0)) FROM #delta GROUP BY OpenPiChannelUuid;

 INSERT openpi.Sample(OpenPiChannelUuid,SampleTimeUtc,SampleValue,SourceUnit,Quality,SourceJson,SourceHash,Occurrence,RunId,IsPilot,Approved)
 SELECT s.OpenPiChannelUuid,s.SampleTimeUtc,s.SampleValue,s.SourceUnit,s.Quality,s.SourceJson,s.SourceHash,s.Occurrence,r.id,0,1
 FROM #delta d JOIN openpi.Sample s ON d.SampleId=s.SampleId JOIN @runs r ON r.channel=d.OpenPiChannelUuid WHERE d.blocked=0;
 INSERT openpi.Quarantine(OpenPiChannelUuid,IsPilot,RunId,SampleTimeUtc,Reason,SourceJson,SourceHash,Occurrence)
 SELECT s.OpenPiChannelUuid,0,r.id,s.SampleTimeUtc,'AmbiguousTimestamp',s.SourceJson,s.SourceHash,s.Occurrence
 FROM #delta d JOIN openpi.Sample s ON d.SampleId=s.SampleId JOIN @runs r ON r.channel=d.OpenPiChannelUuid WHERE d.blocked=1;

 IF EXISTS (SELECT 1 FROM #g g JOIN openpi.Sample a ON a.SampleId=g.firstId
   FULL JOIN openpi.vSeeqSample v ON v.OpenPiChannelUuid=g.OpenPiChannelUuid AND v.SampleTimeUtc=g.SampleTimeUtc
   WHERE g.firstId IS NULL OR (g.blocked=1 AND v.SampleValue IS NOT NULL)
     OR (g.blocked=0 AND v.SampleValue IS DISTINCT FROM a.SampleValue))
   THROW 51102,'Seeq read-back mismatch',1;
 UPDATE l SET FinishedUtc=SYSUTCDATETIME(),RunStatus='Verified'
 FROM openpi.ImportLog l JOIN @runs r ON l.RunId=r.id;
 COMMIT;
 SELECT COUNT(*) AS ChangedRows FROM #delta;
END
GO
GRANT EXECUTE ON openpi.PublishVerified TO [TWENCE_BV\svc-OpenPi$];

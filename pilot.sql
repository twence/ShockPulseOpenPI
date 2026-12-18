-- Parameters: @body nvarchar(max), @channel uniqueidentifier, @start and @stop datetime2.
SET NOCOUNT ON;
SET XACT_ABORT ON;
IF ISJSON(@body)<>1 OR COALESCE(ISJSON(JSON_QUERY(@body,'$.data')),0)<>1
 THROW 51000,'Invalid data envelope',1;
IF EXISTS(SELECT 1 FROM OPENJSON(@body,'$.data') WHERE TRY_CONVERT(int,[key]) IS NULL)
 THROW 51006,'Unexpected row key',1;
DECLARE @received int=(SELECT COUNT(*) FROM OPENJSON(@body,'$.data'));
IF @received>=100000 THROW 51001,'Split pilot interval',1;
IF EXISTS(SELECT 1 FROM OPENJSON(@body,'$.data') WHERE type<>5) THROW 51002,'Invalid row',1;
DECLARE @now datetime2=SYSUTCDATETIME(), @unit nvarchar(64), @run bigint;
SELECT @unit=SourceUnit FROM openpi.Channel WHERE OpenPiChannelUuid=@channel;
IF @unit IS NULL THROW 51003,'Unknown channel',1;
WITH src AS (
 SELECT j.value AS rawrow,JSON_VALUE(j.value,'$.valid_at') AS stamp,
 JSON_VALUE(j.value,'$.value') AS val, JSON_VALUE(j.value,'$.quality') AS quality,
 HASHBYTES('SHA2_256',j.value) AS digest
 FROM OPENJSON(@body,'$.data') j
), parsed AS (
 SELECT *, CASE WHEN TRY_CONVERT(bigint,stamp) BETWEEN 0 AND 253402300799
 THEN DATEADD(second,TRY_CONVERT(bigint,stamp)%86400,
      DATEADD(day,TRY_CONVERT(bigint,stamp)/86400,CONVERT(datetime2(7),'19700101')))
 WHEN stamp LIKE '%Z' OR stamp LIKE '%[+-][0-9][0-9]:[0-9][0-9]'
 THEN CONVERT(datetime2(7),SWITCHOFFSET(TRY_CONVERT(datetimeoffset(7),stamp,127),'+00:00')) END AS ts,
 TRY_CONVERT(decimal(38,15),val) AS num,
 ROW_NUMBER() OVER(PARTITION BY digest ORDER BY (SELECT NULL)) AS seq
 FROM src
)
SELECT *, CASE WHEN ts IS NULL OR stamp LIKE '%.[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]%' THEN 'InvalidTime'
 WHEN ts>@now THEN 'Future'
 WHEN num IS NULL OR LEN(TRIM(val))=0 OR (CHARINDEX('.',val)>0 AND LEN(val)-CHARINDEX('.',val)>15) THEN 'InvalidValue'
 WHEN LEN(quality)>512 THEN 'InvalidQuality' END AS reason
INTO #batch FROM parsed WHERE ts IS NULL OR ts>@now OR (@audit=0 AND ts>=@start AND ts<@stop);
BEGIN TRAN;
INSERT openpi.ImportLog(OpenPiChannelUuid,WindowStartUtc,WindowEndUtc,IsFutureAudit) VALUES(@channel,@start,CASE WHEN @audit=1 THEN CONVERT(datetime2,'99991231') ELSE @stop END,@audit);
SET @run=SCOPE_IDENTITY();
INSERT openpi.Sample(OpenPiChannelUuid,SampleTimeUtc,SampleValue,SourceUnit,Quality,SourceJson,SourceHash,Occurrence,RunId)
SELECT @channel,ts,num,@unit,quality,rawrow,digest,seq,@run FROM #batch b WHERE reason IS NULL
AND NOT EXISTS(SELECT 1 FROM openpi.Sample WITH(UPDLOCK,HOLDLOCK) WHERE OpenPiChannelUuid=@channel AND IsPilot=1 AND SampleTimeUtc=b.ts AND SourceHash=b.digest AND Occurrence=b.seq);
DECLARE @inserted int=@@ROWCOUNT;
INSERT openpi.Quarantine(OpenPiChannelUuid,RunId,SampleTimeUtc,Reason,SourceJson,SourceHash,Occurrence)
SELECT @channel,@run,ts,reason,rawrow,digest,seq FROM #batch b WHERE reason IS NOT NULL
AND NOT EXISTS(SELECT 1 FROM openpi.Quarantine WITH(UPDLOCK,HOLDLOCK) WHERE OpenPiChannelUuid=@channel AND IsPilot=1 AND SourceHash=b.digest AND Occurrence=b.seq);
DECLARE @verified int;
SELECT @verified=COUNT(*) FROM #batch b INNER HASH JOIN openpi.Sample s WITH (FORCESEEK(UX_Sample_Source(OpenPiChannelUuid,IsPilot,SampleTimeUtc)))
 ON s.SampleTimeUtc=b.ts AND s.SourceHash=b.digest AND s.Occurrence=b.seq
 WHERE s.OpenPiChannelUuid=@channel AND s.IsPilot=1 AND s.SampleTimeUtc>=@start AND s.SampleTimeUtc<@stop
 AND b.reason IS NULL AND s.SampleValue=b.num AND s.SourceUnit=@unit
 AND s.Quality IS NOT DISTINCT FROM b.quality AND HASHBYTES('SHA2_256',s.SourceJson)=b.digest
 OPTION(RECOMPILE,MAXDOP 2);
IF @verified<>(SELECT COUNT(*) FROM #batch WHERE reason IS NULL)
 THROW 51004,'Sample read-back failed',1;
IF EXISTS(SELECT digest,seq FROM #batch WHERE reason IS NOT NULL EXCEPT
 SELECT SourceHash,Occurrence FROM openpi.Quarantine WHERE OpenPiChannelUuid=@channel AND IsPilot=1)
 THROW 51005,'Quarantine read-back failed',1;
UPDATE openpi.ImportLog SET FinishedUtc=SYSUTCDATETIME(),RunStatus='Verified',
 AcceptedCount=(SELECT COUNT(*) FROM #batch WHERE reason IS NULL),
 QuarantineCount=(SELECT COUNT(*) FROM #batch WHERE reason IS NOT NULL) WHERE RunId=@run;
COMMIT;
DROP TABLE #batch;
SELECT @received AS ReceivedCount,@inserted AS InsertedCount,RunId,AcceptedCount,QuarantineCount FROM openpi.ImportLog WHERE RunId=@run;

USE ShockPulseOpenPI;
SET XACT_ABORT ON;
BEGIN TRANSACTION;
CREATE TABLE openpi.Channel (
 OpenPiChannelUuid uniqueidentifier PRIMARY KEY,
 ChannelName nvarchar(255) NOT NULL UNIQUE,
 SeriesType varchar(10) NOT NULL CHECK(SeriesType IN ('raw','regular')),
 SourceUnit nvarchar(64) NOT NULL
);
CREATE TABLE openpi.ImportLog (
 RunId bigint IDENTITY PRIMARY KEY,
 OpenPiChannelUuid uniqueidentifier NOT NULL REFERENCES openpi.Channel,
 IsPilot bit NOT NULL DEFAULT 1,
 WindowStartUtc datetime2(7) NOT NULL,
 WindowEndUtc datetime2(7) NOT NULL,
 StartedUtc datetime2(7) NOT NULL DEFAULT SYSUTCDATETIME(),
 FinishedUtc datetime2(7),
 RunStatus varchar(12) NOT NULL DEFAULT 'Running' CHECK(RunStatus IN ('Running','Verified','Failed')),
 AcceptedCount int, QuarantineCount int,
 CHECK(WindowEndUtc>WindowStartUtc),
 UNIQUE(RunId,OpenPiChannelUuid,IsPilot)
);
CREATE INDEX IX_ImportLog_Channel ON openpi.ImportLog(OpenPiChannelUuid,IsPilot,StartedUtc DESC) INCLUDE(RunStatus,FinishedUtc);
CREATE TABLE openpi.Sample (
 SampleId bigint IDENTITY PRIMARY KEY,
 OpenPiChannelUuid uniqueidentifier NOT NULL,
 SampleTimeUtc datetime2(7) NOT NULL,
 SampleValue decimal(38,15) NOT NULL,
 SourceUnit nvarchar(64) NOT NULL,
 Quality nvarchar(512),
 SourceJson nvarchar(max) NOT NULL CHECK(ISJSON(SourceJson)=1),
 SourceHash binary(32) NOT NULL,
 Occurrence int NOT NULL CHECK(Occurrence>0),
 RunId bigint NOT NULL,
 IsPilot bit NOT NULL DEFAULT 1,
 Approved bit NOT NULL DEFAULT 0,
 FOREIGN KEY(RunId,OpenPiChannelUuid,IsPilot) REFERENCES openpi.ImportLog(RunId,OpenPiChannelUuid,IsPilot)
);
CREATE UNIQUE INDEX UX_Sample_Source ON openpi.Sample(OpenPiChannelUuid,IsPilot,SampleTimeUtc,SourceHash,Occurrence);
CREATE INDEX IX_Sample_Seeq ON openpi.Sample(OpenPiChannelUuid,SampleTimeUtc) INCLUDE(SampleValue,Approved) WHERE IsPilot=0;
CREATE TABLE openpi.Quarantine (
 QuarantineId bigint IDENTITY PRIMARY KEY,
 OpenPiChannelUuid uniqueidentifier NOT NULL,
 IsPilot bit NOT NULL DEFAULT 1,
 RunId bigint NOT NULL,
 SampleTimeUtc datetime2(7),
 Reason varchar(50) NOT NULL,
 SourceJson nvarchar(max) NOT NULL CHECK(ISJSON(SourceJson)=1),
 SourceHash binary(32) NOT NULL,
 Occurrence int NOT NULL CHECK(Occurrence>0),
 ResolvedUtc datetime2(7),
 FOREIGN KEY(RunId,OpenPiChannelUuid,IsPilot) REFERENCES openpi.ImportLog(RunId,OpenPiChannelUuid,IsPilot),
 UNIQUE(OpenPiChannelUuid,IsPilot,SourceHash,Occurrence)
);
CREATE INDEX IX_Quarantine_Open ON openpi.Quarantine(OpenPiChannelUuid,Reason,SampleTimeUtc) WHERE ResolvedUtc IS NULL;
CREATE TABLE openpi.SyncState (
 OpenPiChannelUuid uniqueidentifier PRIMARY KEY REFERENCES openpi.Channel,
 VerifiedThroughUtc datetime2(7) NOT NULL,
 RunId bigint NOT NULL,
 IsPilot bit NOT NULL DEFAULT 0 CHECK(IsPilot=0),
 FOREIGN KEY(RunId,OpenPiChannelUuid,IsPilot) REFERENCES openpi.ImportLog(RunId,OpenPiChannelUuid,IsPilot)
);
EXEC(N'CREATE VIEW openpi.vSeeqSample AS
 SELECT OpenPiChannelUuid,SampleTimeUtc,MAX(SampleValue) AS SampleValue
 FROM openpi.Sample
 WHERE IsPilot=0 AND SampleTimeUtc<=SYSUTCDATETIME()
 GROUP BY OpenPiChannelUuid,SampleTimeUtc
 HAVING COUNT_BIG(*)=1 AND MAX(CONVERT(int,Approved))=1');
COMMIT;

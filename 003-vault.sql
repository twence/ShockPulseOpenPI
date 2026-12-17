USE ShockPulseOpenPI;
SET XACT_ABORT ON;
BEGIN TRAN;
EXEC('CREATE SCHEMA vault AUTHORIZATION dbo');
CREATE TABLE vault.OpenPiViewer(
 Id tinyint PRIMARY KEY CHECK(Id=1),
 Ciphertext varchar(max) NOT NULL,
 Recipient char(40) NOT NULL,
 ExpiresUtc datetime2(0) NOT NULL,
 UpdatedUtc datetime2(0) NOT NULL DEFAULT SYSUTCDATETIME(),
 CHECK(Ciphertext LIKE '-----BEGIN CMS-----%')
);
GRANT SELECT ON OBJECT::vault.OpenPiViewer TO [TWENCE_BV\svc-OpenPi$];
COMMIT;

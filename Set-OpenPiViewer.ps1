# Refresh the Viewer token from a trusted administration workstation.
[CmdletBinding()]
param([Security.SecureString]$Token=(Read-Host 'OpenPi Viewer JWT' -AsSecureString))
$ErrorActionPreference='Stop'
$thumb='6B67C7BE743DB7114541084552829209927422B5'
$pub=Invoke-Command SQL2022 {
 [Convert]::ToBase64String([IO.File]::ReadAllBytes('C:\ProgramData\ShockPulseOpenPI\output\recipient.cer'))
}
$cert=[Security.Cryptography.X509Certificates.X509Certificate2]::new([Convert]::FromBase64String($pub))
if ($cert.Thumbprint -ne $thumb -or $cert.NotAfter -le (Get-Date)) {throw 'Unexpected or expired recipient'}
try {
 $plain=[Net.NetworkCredential]::new('',$Token).Password
 if ($plain -notmatch '^[\w-]+\.[\w-]+\.[\w-]+$') {throw 'Invalid token format'}
 $p=$plain.Split('.')[1].Replace('-','+').Replace('_','/')
 $claims=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($p.PadRight([int]([math]::Ceiling($p.Length/4)*4),'=')))|ConvertFrom-Json
 $expiry=[DateTimeOffset]::FromUnixTimeSeconds($claims.exp).UtcDateTime
 if ($expiry -le [datetime]::UtcNow) {throw 'Expired'}
 try {
  $null=Invoke-WebRequest -UseBasicParsing -Uri 'https://explosionpower.openpi.com/api/v1/channels/cf007d5aa64018e7e406b363e8d7a50f/values?limit=1' -Headers @{Authorization="Bearer $plain"} -MaximumRedirection 0 -TimeoutSec 30 -Verbose:$false
 } catch {throw 'Viewer validation failed'}
 $cms=Protect-CmsMessage -To $cert -Content $plain
} finally {$plain=$null;$p=$null;$claims=$null}
Invoke-Command SQL2022 -ArgumentList $cms,$expiry,$thumb {
 param($cipher,$expires,$recipient)
 $ErrorActionPreference='Stop'
 $c=New-Object System.Data.SqlClient.SqlConnection 'Server=lpc:localhost;Database=ShockPulseOpenPI;Integrated Security=true'
 try {
  $c.Open()
  $q=$c.CreateCommand()
  $q.CommandText=@"
SET XACT_ABORT ON;
BEGIN TRAN;
UPDATE vault.OpenPiViewer WITH(UPDLOCK,HOLDLOCK)
SET Ciphertext=@c,ExpiresUtc=@e,Recipient=@r,UpdatedUtc=SYSUTCDATETIME() WHERE Id=1;
IF @@ROWCOUNT=0 INSERT vault.OpenPiViewer(Id,Ciphertext,ExpiresUtc,Recipient) VALUES(1,@c,@e,@r);
COMMIT;
"@
  $q.Parameters.Add('@c','VarChar',-1).Value=$cipher
  $q.Parameters.Add('@e','DateTime2').Value=$expires
  $q.Parameters.Add('@r','Char',40).Value=$recipient
  $null=$q.ExecuteNonQuery()
 } finally {$c.Dispose()}
}
$expiry.ToString('o')

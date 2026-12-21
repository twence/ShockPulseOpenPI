# Stage and verify daily samples before publishing to Seeq.
$ErrorActionPreference='Stop'
$ExecutionId=[guid]::NewGuid()
$component='Daily'
. "$PSScriptRoot\OpenPiLog.ps1"
$started=[DateTime]::UtcNow
$phase='startup'
$failed=$false
$summary=@()
$folder='\\twence.local\LOG\ShockPulseOpenPI'
$queue=Join-Path $PSScriptRoot 'output'
function Write-Metric([string]$Name,[long]$Value) {
 $path=Join-Path $PSScriptRoot "output\$Name.txt"
 [IO.File]::WriteAllText($path,$Value.ToString())
}
try {
 Write-Metric result 2
 $c=New-Object System.Data.SqlClient.SqlConnection 'Server=lpc:localhost;Database=ShockPulseOpenPI;Integrated Security=true'
 $c.Open()
 $q=$c.CreateCommand()
 $phase='database'
 $q.CommandText='SELECT ISNULL(MAX(RunId),0) FROM openpi.ImportLog'
 $before=$q.ExecuteScalar()
 $q.CommandText="SELECT DATEDIFF_BIG(second,'19700101',ExpiresUtc) FROM vault.OpenPiViewer WHERE Id=1"
 Write-Metric expiry ($q.ExecuteScalar())
 $global:LASTEXITCODE=0
 $phase='import'
 & "$PSScriptRoot\Run.ps1" -ExecutionId $ExecutionId -Daily
 if ($LASTEXITCODE -ne 0) {throw 'Daily pilot failed'}
 $phase='verification'
 $q.CommandText='SELECT COUNT_BIG(*) FROM openpi.Quarantine WHERE IsPilot=1 AND ResolvedUtc IS NULL'
 Write-Metric quarantine ($q.ExecuteScalar())
 $q.CommandText=@"
SELECT OpenPiChannelUuid,WindowStartUtc,WindowEndUtc,MIN(AcceptedCount) accepted,
 MIN(QuarantineCount) quarantined,MIN(RunId) firstId,MAX(RunId) lastId
FROM openpi.ImportLog
WHERE RunId>@before AND IsPilot=1 AND IsFutureAudit=0 AND RunStatus='Verified'
GROUP BY OpenPiChannelUuid,WindowStartUtc,WindowEndUtc
HAVING COUNT(*)=2 AND MIN(AcceptedCount)=MAX(AcceptedCount)
 AND MIN(QuarantineCount)=MAX(QuarantineCount)
"@
 $null=$q.Parameters.Add('@before','BigInt')
 $q.Parameters['@before'].Value=$before
 $reader=$q.ExecuteReader()
 try {
  $summary=@(while ($reader.Read()) {
   [ordered]@{channel=$reader.GetGuid(0).ToString();fromUtc=$reader.GetDateTime(1).ToString('s')+'Z'
    toUtc=$reader.GetDateTime(2).ToString('s')+'Z';accepted=$reader.GetInt32(3)
    quarantined=$reader.GetInt32(4);firstRun=$reader.GetInt64(5);replay=$reader.GetInt64(6)}
  })
 } finally {$reader.Close()}
 if (!$summary.Count) {throw 'Missing import records'}
 foreach ($window in ($summary | Group-Object { $_.toUtc })) {
  if ($window.Count -ne 20) {throw 'Incomplete daily run'}
 }
 $phase='publication'
 $q.Parameters.Clear()
 $q.CommandTimeout=600
 $q.CommandText='EXEC openpi.PublishVerified'
 $publishedChanges=$q.ExecuteScalar()
 Write-Metric success ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
 $phase='verified'
} catch {
 $failed=$true
 Write-OpenPiEvent ERROR daily_failed @{phase=$phase} $_
} finally {if ($c) {$c.Dispose()}}
try {
 $file='daily-'+$started.ToString('yyyyMMddTHHmmssZ')+'-'+$ExecutionId.ToString('N')+'.json'
 $record=[ordered]@{execution=$ExecutionId;startedUtc=$started.ToString('o');endedUtc=[DateTime]::UtcNow.ToString('o')
  server=$env:COMPUTERNAME;identity=[Security.Principal.WindowsIdentity]::GetCurrent().Name
  phase=$phase;success=(!$failed);windows=$summary;publicationChanges=$publishedChanges}
 [IO.File]::WriteAllText((Join-Path $queue $file),($record|ConvertTo-Json -Depth 5))
 foreach ($pending in Get-ChildItem -LiteralPath $queue -File -Filter 'daily-*.json') {
  if ($pending.Attributes -band [IO.FileAttributes]::ReparsePoint) {throw 'Invalid queue entry'}
  $stream=[IO.File]::Open("$folder\$($pending.Name)",'CreateNew','Write','None')
  try {
   $bytes=[IO.File]::ReadAllBytes($pending.FullName)
   $stream.Write($bytes,0,$bytes.Length)
   $stream.Flush($true)
  } finally {$stream.Dispose()}
  Remove-Item -LiteralPath $pending.FullName
 }
} catch {
 $failed=$true
 Write-OpenPiEvent ERROR delivery_failed @{} $_
 Write-Metric logError $_.Exception.GetBaseException().HResult
}
if ($failed) {Write-Metric result 1;Write-OpenPiEvent CRITICAL failed;exit 1}
Write-Metric logError 0
Write-Metric result 0
Write-OpenPiEvent INFO completed @{verifiedWindows=$summary.Count}

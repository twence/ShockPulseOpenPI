[CmdletBinding()]
param([switch]$Daily,[switch]$L1P2,[switch]$FutureAudit,[guid]$ExecutionId=[guid]::NewGuid())
$ErrorActionPreference='Stop'
$component='Run'
. "$PSScriptRoot\OpenPiLog.ps1"
$ProgressPreference='SilentlyContinue'
$stage='SQL'
$report="$PSScriptRoot\output\state.txt"
try {
 $c=New-Object System.Data.SqlClient.SqlConnection 'Server=lpc:localhost;Database=ShockPulseOpenPI;Integrated Security=true'
 try {
  $c.Open()
  $q=$c.CreateCommand()
  $q.CommandText='SELECT Ciphertext FROM vault.OpenPiViewer WHERE Id=1 AND ExpiresUtc>SYSUTCDATETIME()'
  $cipher=$q.ExecuteScalar()
  if ($Daily) {
   $q.CommandText="SELECT MIN(last_ok) FROM (SELECT c.OpenPiChannelUuid,MAX(l.WindowEndUtc) last_ok FROM openpi.Channel c LEFT JOIN openpi.ImportLog l ON l.OpenPiChannelUuid=c.OpenPiChannelUuid AND l.IsPilot=1 AND l.IsFutureAudit=0 AND l.RunStatus='Verified' AND l.WindowEndUtc<=SYSUTCDATETIME() GROUP BY c.OpenPiChannelUuid) x HAVING COUNT(last_ok)=20"
   $last=$q.ExecuteScalar()
   if (!$last -or $last -is [DBNull]) {throw 'Missing verified intervals'}
  }
 } finally {$c.Dispose()}
 $stage='Viewer credential or CMS'
 if (!$cipher) {
  Write-OpenPiEvent ERROR viewer_unavailable
  throw 'No valid token'
 }
 $secret=ConvertTo-SecureString (Unprotect-CmsMessage -Content $cipher).Trim() -AsPlainText -Force
 $stage='window setup'
 $cutoff=[DateTimeOffset]::FromUnixTimeSeconds([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())
 $start=[DateTimeOffset]::Parse('2016-01-01T00:00:00Z')
 if ($Daily) {$start=[DateTimeOffset]::new($last,[TimeSpan]::Zero).AddDays(-7)}
 "Started $($cutoff.ToString('o'))" | Set-Content $report
 if ($FutureAudit) {
  $stage='Future audit'
  $rows=& "$PSScriptRoot\Invoke-OpenPiPilot.ps1" -ExecutionId $ExecutionId -ViewerToken $secret -AllChannels -FutureAudit -From $cutoff -To $cutoff.AddSeconds(1)
  $rows | Where-Object Attempt -eq 1 | ForEach-Object {"$stage $($_.Channel) $($_.Quarantined)"} | Add-Content $report
  'Complete'|Add-Content $report
 Write-OpenPiEvent INFO completed
  return
 }
 while ($start -lt $cutoff) {
  $stop=$start.AddYears(1)
  if ($stop -gt $cutoff) {$stop=$cutoff}
  $stage="Window $($start.ToString('o'))"
  $rows=& "$PSScriptRoot\Invoke-OpenPiPilot.ps1" -ExecutionId $ExecutionId -ViewerToken $secret -L1P2:$L1P2 -AllChannels:(!$L1P2) -From $start -To $stop
  $rows | Where-Object Attempt -eq 1 | ForEach-Object {"$stage $($_.Channel) $($_.Accepted) $($_.Quarantined)"} | Add-Content $report
  $start=$stop
 }
 'Complete'|Add-Content $report
 Write-OpenPiEvent INFO completed
} catch {
 Write-OpenPiEvent CRITICAL run_failed @{stage=$stage} $_
 "Failed $stage $($_.Exception.GetType().Name) $($_.ScriptStackTrace)"|Add-Content $report
 exit 1
} finally {if ($secret) {$secret.Dispose()}}

# Run locally on SQL2022. OfflineTest rolls back both runs.
[CmdletBinding()]
param(
 [switch]$OfflineTest,
 [switch]$L1P2,
 [switch]$AllChannels,
 [switch]$FutureAudit,
 [hashtable]$Responses,
 [Security.SecureString]$ViewerToken,
 [DateTimeOffset]$From = [DateTimeOffset]::Parse('2025-01-01T00:00:00Z'),
 [DateTimeOffset]$To = [DateTimeOffset]::Parse('2025-01-08T00:00:00Z'),
 [guid]$ExecutionId=[guid]::NewGuid()
)
$ErrorActionPreference='Stop'
$component='Invoke-OpenPiPilot'
. "$PSScriptRoot\OpenPiLog.ps1"
$phase='startup'
$id=$null
$tx=$null
try {
if ($env:COMPUTERNAME -ne 'SQL2022') {throw 'Run on SQL2022'}
if ($OfflineTest) {
 $From=[DateTimeOffset]::Parse('2025-01-01T00:00:00Z')
 $To=$From.AddDays(7)
} elseif (!$Responses -and !$ViewerToken) {throw 'Missing Viewer token'}
if ($From -ge $To -or ($To-$From).TotalDays -gt 366 -or $From.Ticks%10000000 -or $To.Ticks%10000000) {throw 'Use whole seconds and a positive interval up to 366 days'}
$sql=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'pilot.sql') -Raw
$db=New-Object System.Data.SqlClient.SqlConnection 'Server=lpc:localhost;Database=ShockPulseOpenPI;Integrated Security=true'
$phase='database'
try {
 $db.Open()
 if ($OfflineTest) {$tx=$db.BeginTransaction()}
 $channels='40abd271d2f66f76acc28280ccb5fafb','11699451819b606ca759f2263b80c03d'
 if ($L1P2) {$channels='74b54ae26523398ef1afc85fc1f2a65f','cf007d5aa64018e7e406b363e8d7a50f'}
 if ($AllChannels) {
  $list=$db.CreateCommand()
  if ($OfflineTest) {$list.Transaction=$tx}
  $list.CommandText='SELECT OpenPiChannelUuid FROM openpi.Channel ORDER BY ChannelName'
  $reader=$list.ExecuteReader()
  try {$channels=@(while ($reader.Read()) {$reader.GetGuid(0).ToString('N')})} finally {$reader.Close()}
  if ($channels.Count -ne 20) {throw 'Unexpected channel inventory'}
 }
 foreach ($id in $channels) {
  $phase='collection'
  $status=$null
  $request=[Diagnostics.Stopwatch]::StartNew()
  if ($OfflineTest) {
   $body='{"data":[{"valid_at":"2024-12-31T23:59:59Z","value":1},{"valid_at":"2025-01-01T01:00:00+01:00","value":2.5,"quality":"OK"},{"valid_at":"2025-01-01T01:00:00+01:00","value":2.5,"quality":"OK"},{"valid_at":"2025-01-08T00:00:00Z","value":3},{"valid_at":"2050-01-01T00:00:00Z","value":4}]}'
  } elseif ($Responses) {
   $body=$Responses[$id]
   if (!$body) {throw "Missing response for $id"}
  } else {
   $uri="https://explosionpower.openpi.com/api/v1/channels/$id/values?from_valid_at=$($From.ToUnixTimeSeconds())&to_valid_at=$($To.ToUnixTimeSeconds())&limit=100000"
   if ($FutureAudit) {
    $uri="https://explosionpower.openpi.com/api/v1/channels/$id/values?from_valid_at=$($From.ToUnixTimeSeconds())&limit=100000"
   }
   try {
    $reply=Invoke-WebRequest -UseBasicParsing -Uri $uri -Headers @{Authorization=("Bearer "+[Net.NetworkCredential]::new("",$ViewerToken).Password)} -TimeoutSec 60 -MaximumRedirection 0 -Verbose:$false
    $status=[int]$reply.StatusCode
    if ($reply.StatusCode -ne 200) {throw 'Unexpected HTTP status'}
    $body=[Text.Encoding]::UTF8.GetString($reply.RawContentStream.ToArray())
   } catch {
    if ($_.Exception.Response) {$status=[int]$_.Exception.Response.StatusCode}
    $event=Get-OpenPiHttpEvent $status
    $info=@{channel=$id;status=$status;requestMs=$request.ElapsedMilliseconds}
    if ($event -eq 'communication_failure') {
     Write-OpenPiEvent WARNING transient_candidate $info
    }
    Write-OpenPiEvent ERROR $event $info $_
    $phase='request_failed'
    throw "OpenPi read failed for $id"
   }
  }
  $info=@{channel=$id;status=$status;requestMs=$request.ElapsedMilliseconds
   from=$From.UtcDateTime.ToString('o');to=$To.UtcDateTime.ToString('o');audit=[bool]$FutureAudit}
  $phase='processing'
  Write-OpenPiEvent DEBUG collected $info
  $q=$db.CreateCommand()
  $q.CommandTimeout=150
  if ($OfflineTest) {$q.Transaction=$tx}
  $q.CommandText=$sql
  $q.Parameters.Add('@channel','UniqueIdentifier').Value=[guid]$id
  $q.Parameters.Add('@body','NVarChar',-1).Value=$body
  $q.Parameters.Add('@start','DateTime2').Value=$From.UtcDateTime
  $q.Parameters.Add('@stop','DateTime2').Value=$To.UtcDateTime
  $q.Parameters.Add('@audit','Bit').Value=[bool]$FutureAudit
  foreach ($attempt in 1,2) {
   if ($attempt -eq 2) {$phase='replay'}
   $table=New-Object System.Data.DataTable
   $reader=$q.ExecuteReader()
   try {$table.Load($reader)} finally {$reader.Close()}
   $row=$table.Rows[0]
   if ($OfflineTest -and ($row.AcceptedCount -ne 2 -or $row.QuarantineCount -ne 1)) {throw 'Unexpected fixture counts'}
   if ($attempt -eq 1) {
    $info.received=$row.ReceivedCount
    $info.inserted=$row.InsertedCount
    $info.accepted=$row.AcceptedCount
    $info.quarantined=$row.QuarantineCount
    $info.firstRun=$row.RunId
   }
   [pscustomobject]@{Channel=$id;Attempt=$attempt;Accepted=$row.AcceptedCount;Quarantined=$row.QuarantineCount}
  }
  $phase='replay_check'
  $q.CommandText='SELECT COUNT(*) FROM openpi.Sample WHERE RunId=@last UNION ALL SELECT COUNT(*) FROM openpi.Quarantine WHERE RunId=@last'
  $q.Parameters.Add('@last','BigInt').Value=$row.RunId
  $reader=$q.ExecuteReader()
  try {while ($reader.Read()) {if ($reader.GetInt32(0) -ne 0) {throw 'Retry added records'}}} finally {$reader.Close()}
  $info.replay=$row.RunId
  $event=if (!$info.received) {'empty_response'} elseif (!$info.inserted) {'no_new_samples'} else {'samples_inserted'}
  Write-OpenPiEvent INFO $event $info
 }
} finally {
 if ($OfflineTest -and $tx -and $tx.Connection) {$tx.Rollback()}
 $db.Dispose()
}
Write-OpenPiEvent INFO completed @{channels=$channels.Count;rolledBack=[bool]$OfflineTest}
} catch {
 $number=$_.Exception.GetBaseException().Number
 $event=if ($number -in 51000,51002,51006,13609,13607) {'invalid_response'}
 elseif ($number -eq 51001) {'split_interval'}
 elseif ($number -eq 18456) {'authentication_failed'}
 else {"${phase}_failed"}
 if ($phase -ne 'request_failed') {
  $context=@{channel=$id;phase=$phase}
  if ($phase -in 'processing','replay','replay_check') {$context.request=$info}
  Write-OpenPiEvent ERROR $event $context $_
 }
 throw
}

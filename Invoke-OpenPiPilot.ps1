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
 [DateTimeOffset]$To = [DateTimeOffset]::Parse('2025-01-08T00:00:00Z')
)
$ErrorActionPreference='Stop'
if ($env:COMPUTERNAME -ne 'SQL2022') {throw 'Run on SQL2022'}
if ($OfflineTest) {
 $From=[DateTimeOffset]::Parse('2025-01-01T00:00:00Z')
 $To=$From.AddDays(7)
} elseif (!$Responses -and !$ViewerToken) {throw 'Missing Viewer token'}
if ($From -ge $To -or ($To-$From).TotalDays -gt 366 -or $From.Ticks%10000000 -or $To.Ticks%10000000) {throw 'Use whole seconds and a positive interval up to 366 days'}
$sql=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'pilot.sql') -Raw
$db=New-Object System.Data.SqlClient.SqlConnection 'Server=lpc:localhost;Database=ShockPulseOpenPI;Integrated Security=true'
$db.Open()
try {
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
    if ($reply.StatusCode -ne 200) {throw 'Unexpected HTTP status'}
    $body=[Text.Encoding]::UTF8.GetString($reply.RawContentStream.ToArray())
   } catch {throw "OpenPi read failed for $id"}
  }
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
   $table=New-Object System.Data.DataTable
   $reader=$q.ExecuteReader()
   try {$table.Load($reader)} finally {$reader.Close()}
   $row=$table.Rows[0]
   if ($OfflineTest -and ($row.AcceptedCount -ne 2 -or $row.QuarantineCount -ne 1)) {throw 'Unexpected fixture counts'}
   [pscustomobject]@{Channel=$id;Attempt=$attempt;Accepted=$row.AcceptedCount;Quarantined=$row.QuarantineCount}
  }
  $q.CommandText='SELECT COUNT(*) FROM openpi.Sample WHERE RunId=@last UNION ALL SELECT COUNT(*) FROM openpi.Quarantine WHERE RunId=@last'
  $q.Parameters.Add('@last','BigInt').Value=$row.RunId
  $reader=$q.ExecuteReader()
  try {while ($reader.Read()) {if ($reader.GetInt32(0) -ne 0) {throw 'Retry added records'}}} finally {$reader.Close()}
 }
} finally {
 if ($OfflineTest -and $tx -and $tx.Connection) {$tx.Rollback()}
 $db.Dispose()
}

# Run locally without SQL, credentials, the central queue or network calls.
$ErrorActionPreference='Stop'
$root=Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
$null=New-Item $root -ItemType Directory
Copy-Item "$PSScriptRoot\OpenPiLog.ps1","$PSScriptRoot\pilot.sql" $root
$source=Get-Content "$PSScriptRoot\Invoke-OpenPiPilot.ps1" -Raw
$source=$source.Replace('if ($env:COMPUTERNAME -ne ''SQL2022'')','if ($false)')
$source=$source -replace '(?m)^\$db=New-Object .*','$db=$fake'
if ($source -match 'SqlConnection|COMPUTERNAME') {throw 'Fixture substitution failed'}
Set-Content "$root\Pilot.ps1" $source
class OpenPiFixtureException : System.Exception {
 [int]$Number=13609
}
$fake=[pscustomobject]@{}
$fake|Add-Member ScriptMethod Open {}
$fake|Add-Member ScriptMethod Dispose {}
$fake|Add-Member ScriptMethod CreateCommand {
 $cmd=[pscustomobject]@{Parameters=([Data.SqlClient.SqlCommand]::new()).Parameters;CommandText='';CommandTimeout=0}
 $cmd|Add-Member ScriptMethod ExecuteReader {
  $t=[Data.DataTable]::new()
  if ($this.CommandText.StartsWith('SELECT COUNT')) {
   $null=$t.Columns.Add('n',[int])
   $null=$t.Rows.Add([object[]]@(0))
  } else {
   if ($this.Parameters['@body'].Value -eq '{') {
    # Simulate SQL JSON validation without a database.
    throw [OpenPiFixtureException]::new()
   }
   $body=$this.Parameters['@body'].Value|ConvertFrom-Json
   if ($case -eq 'processing') {throw 'sensitive-fixture'}
   $n=$body.data.Count
   foreach ($key in 'ReceivedCount','InsertedCount','AcceptedCount','QuarantineCount','RunId') {$null=$t.Columns.Add($key,[int])}
   $null=$t.Rows.Add([object[]]@($n,$n,$n,0,1))
  }
  return ,$t.CreateDataReader()
 }
 return $cmd
}
function Invoke-WebRequest {
 param([switch]$UseBasicParsing,$Uri,$Headers,$TimeoutSec,$MaximumRedirection,$Verbose)
 if ($case -eq 'timeout') {throw [TimeoutException]::new('sensitive-fixture')}
 $json=if ($case -eq 'malformed') {'{'} elseif ($case -eq 'empty') {'{"data":[]}'} else {'{"data":[{"value":2,"valid_at":1735689600}]}'}
 $status=switch ($case) {'auth' {401} 'invalid' {302} default {200}}
 @{StatusCode=$status;RawContentStream=[IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes($json))}
}
$path="$root\output\logs\pilot.jsonl"
$expected=@{malformed='invalid_response';normal='samples_inserted';empty='empty_response';timeout='communication_failure'
 auth='authentication_failed';invalid='unexpected_http_status';processing='processing_failed'}
foreach ($case in $expected.Keys) {
 $execution=[guid]::NewGuid()
 $failed=$false
 try { $rows=& "$root\Pilot.ps1" -ExecutionId $execution -ViewerToken ([Security.SecureString]::new()) }
 catch {$failed=$true;$problem=$_}
 $events=Get-Content $path|ConvertFrom-Json|Where-Object execution -eq $execution
 if ($events.event -notcontains $expected[$case] -or $failed -ne ($case -notin 'normal','empty')) {
  throw "$case failed $problem $($events.event)"
 }
 if (!$failed -and ($rows.Count -ne 4 -or $events[-1].event -ne 'completed' -or
  ($events.level -match 'WARNING|ERROR|CRITICAL'))) {throw "Unexpected result for $case"}
 "PASS $case"
}
if (Select-String -Path $path -Pattern 'sensitive-fixture|Bearer|valid_at') {throw 'Sensitive output'}
$component='test'
$ExecutionId=[guid]::NewGuid()
. "$root\OpenPiLog.ps1"
foreach ($iteration in 1..7) {
 $file=[IO.File]::Create($path)
 try {$file.SetLength(5MB)} finally {$file.Dispose()}
 Write-OpenPiEvent INFO rotated
 # Release the test padding after each rotation.
 [IO.File]::WriteAllText("$path.1",[string]$iteration)
}
if ((Get-Content "$path.5") -ne 3 -or (Get-ChildItem "$path*").Count -ne 6 -or !(Test-Path "$path.5") -or
 (Get-Content $path|ConvertFrom-Json).event -ne 'rotated') {throw 'Rotation failed'}
'PASS retention and redaction'

# Exercise daily verification and queue delivery using only temporary files.
$daily=Get-Content "$PSScriptRoot\Daily.ps1" -Raw
$daily=$daily -replace '(?m)^\$folder=.*','$folder=$PSScriptRoot'
$daily=$daily -replace '(?m)^ \$c=New-Object .*',' $c=$fake'
if ($daily -match 'SqlConnection|twence.local') {throw 'Daily isolation failed'}
Set-Content "$root\Daily.ps1" $daily
Set-Content "$root\Run.ps1" 'param($ExecutionId,[switch]$Daily)'
$fake|Add-Member -Force ScriptMethod CreateCommand {
 $cmd=[pscustomobject]@{Parameters=([Data.SqlClient.SqlCommand]::new()).Parameters;CommandText=''}
 $cmd|Add-Member ScriptMethod ExecuteScalar {return 1}
 $cmd|Add-Member ScriptMethod ExecuteReader {
  $t=[Data.DataTable]::new()
  foreach ($type in [guid],[datetime],[datetime],[int],[int],[long],[long]) {
   $null=$t.Columns.Add("c$($t.Columns.Count)",$type)
  }
  $end=[datetime]::Today
  foreach ($n in 1..20) {
   $null=$t.Rows.Add([object[]]@([guid]::NewGuid(),$end.AddDays(-7),$end,0,0,1,2))
  }
  return ,$t.CreateDataReader()
 }
 return $cmd
}
& "$root\Daily.ps1"
$summary=Get-Content "$root\daily-*.json" -Raw|ConvertFrom-Json
if (!$summary.success -or $summary.windows.Count -ne 20 -or
 (Get-Content "$root\output\result.txt") -ne '0' -or
 !(Test-Path "$root\output\success.txt")) {throw 'Zero daily verification failed'}
'PASS daily zero metrics'

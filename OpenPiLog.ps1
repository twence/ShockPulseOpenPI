# Shared by the daily wrapper, window runner and standalone pilot.
function Write-OpenPiEvent {
 param($Level,$Event,[hashtable]$Fields=@{},$Failure)
 if ($Level -eq 'DEBUG' -and $env:OPENPI_DEBUG -ne '1') {return}
 try {
  $dir=Join-Path $PSScriptRoot 'output\logs'
  $null=[IO.Directory]::CreateDirectory($dir)
  $path=Join-Path $dir 'pilot.jsonl'
  $entry=[ordered]@{
   utc=[datetime]::UtcNow.ToString('o');level=$Level;component=$component
   execution=$ExecutionId;event=$Event;elapsedMs=$timer.ElapsedMilliseconds;details=$Fields
  }
  if ($Failure) {
   $cause=$Failure.Exception.GetBaseException()
   $entry.exception=$cause.GetType().Name
   $entry.hresult=$cause.HResult
   $entry.line=$Failure.InvocationInfo.ScriptLineNumber
   if ($cause -is [System.Data.SqlClient.SqlException]) {$entry.sql=$cause.Number}
  }
  $line=($entry|ConvertTo-Json -Compress -Depth 4)+[Environment]::NewLine
  # Serialize rotation and writes from concurrent scheduled tasks.
  $held=$false
  $lock=[Threading.Mutex]::new($false,'Local\ShockPulseOpenPiLog')
  try {
   try {$held=$lock.WaitOne(2000)} catch [Threading.AbandonedMutexException] {$held=$true}
   if (!$held) {throw 'Log busy'}
   if ([IO.File]::Exists($path) -and ([IO.FileInfo]$path).Length -ge 5MB) {
    for ($i=4;$i -ge 0;$i--) {
     $source=if ($i) {"$path.$i"} else {$path}
     if ([IO.File]::Exists($source)) {Move-Item -LiteralPath $source -Destination "$path.$($i+1)" -Force}
    }
   }
   [IO.File]::AppendAllText($path,$line)
  } finally {
   if ($held) {$lock.ReleaseMutex()}
   $lock.Dispose()
  }
 } catch {
  if (!$logHealth.warned) {
   $logHealth.warned=$true
   Write-Warning 'OpenPi diagnostic log unavailable. Check output permissions and disk space.' -WarningAction Continue
  }
 }
}
function Get-OpenPiHttpEvent($Status) {
 if ($Status -in 401,403) {return 'authentication_failed'}
 if (!$Status -or $Status -in 408,429 -or $Status -ge 500) {return 'communication_failure'}
 return 'unexpected_http_status'
}
$timer=[Diagnostics.Stopwatch]::StartNew()
$logHealth=@{warned=$false}
Write-OpenPiEvent INFO started

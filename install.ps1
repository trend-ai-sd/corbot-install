<#
CorBot installer 1.0.1 - TREND ai. Run in PowerShell as administrator:
  irm https://raw.githubusercontent.com/trend-ai-sd/corbot-install/v1.0.1/install.ps1 | iex
Built from deploy/windows/installer (T-P6-11). Do not edit; run build.ps1.
#>
[CmdletBinding(PositionalBinding = $false)]  # "corbot help" must not bind help to -DistroName
param([switch]$Resume, [string]$DistroName = 'CorBot', [string]$DataDir = '', [Parameter(ValueFromRemainingArguments = $true)][string[]]$Rest = @())

# ---- src/Config.ps1 ----
# T-P6-11 build-stamped settings. build.ps1 replaces the four values below in dist/install.ps1; from source they are
# empty and the environment overrides serve local test runs (CORBOT_SERVER_URL, CORBOT_ROOT_PEM_FILE,
# CORBOT_HELPER_FILE). The root public key is the only key here, and it stays empty until OQ-099 (no real key yet).
$script:CorbotVersion = '1.0.1'
$script:CorbotServerUrl = 'https://corbot-license.trend-ai.workers.dev'
$script:CorbotHelperSha256 = 'e65ddb880bca21938c1283e97637c878f077b1c9f5074c82733a285c69d65e2c'
$script:CorbotRootPem = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('LS0tLS1CRUdJTiBQVUJMSUMgS0VZLS0tLS0KTUNvd0JRWURLMlZ3QXlFQWtDZW9zRnoxanFXZC9rNWljZ1k5cUMvclRvREgwUnl5anRxcTZtY0xTcWc9Ci0tLS0tRU5EIFBVQkxJQyBLRVktLS0tLQo='))
$script:CorbotHelperBaseUrl = 'https://raw.githubusercontent.com/trend-ai-sd/corbot-install'

function Get-InstallConfig {
  $server = $script:CorbotServerUrl
  if ($env:CORBOT_SERVER_URL) { $server = $env:CORBOT_SERVER_URL }
  if (-not $server) { Stop-Install -Code 'E-CFG-01' -Message (Get-Str 'err.E-CFG-01') }
  $pem = $script:CorbotRootPem
  if ($env:CORBOT_ROOT_PEM_FILE) { $pem = Get-Content -Path $env:CORBOT_ROOT_PEM_FILE -Raw }
  if (-not $pem -or -not $pem.Trim()) { Stop-Install -Code 'E-CFG-02' -Message (Get-Str 'err.E-CFG-02') }
  $helperFile = ''
  if ($env:CORBOT_HELPER_FILE) { $helperFile = $env:CORBOT_HELPER_FILE }
  return [pscustomobject]@{
    version       = $script:CorbotVersion
    server_url    = $server.TrimEnd('/')
    helper_url    = ('{0}/v{1}/corbot-helper.mjs' -f $script:CorbotHelperBaseUrl, $script:CorbotVersion)
    helper_sha256 = $script:CorbotHelperSha256
    helper_file   = $helperFile
    root_pem      = $pem
  }
}

# ---- src/Strings.ps1 ----
# T-P6-11: all terminal text lives in Strings.en.psd1 (English only, D-343). From source, Initialize-StringTable reads the
# file; build.ps1 inlines the same hashtable into dist/install.ps1 as $script:CorbotStrings.
function Initialize-StringTable {
  param([Parameter(Mandatory = $true)][string]$Path)
  $script:CorbotStrings = Import-PowerShellDataFile -Path $Path
}

function Get-Str {
  param([Parameter(Mandatory = $true, Position = 0)][string]$Key, [Parameter(ValueFromRemainingArguments = $true)][object[]]$Arguments)
  if (-not $script:CorbotStrings) { throw 'strings not loaded' }
  if (-not $script:CorbotStrings.ContainsKey($Key)) { throw "unknown string key: $Key" }
  $text = [string]$script:CorbotStrings[$Key]
  if ($Arguments -and $Arguments.Count -gt 0) { return ($text -f $Arguments) }
  return $text
}

# ---- src/Errors.ps1 ----
# T-P6-11: an install failure carries a code E-<AREA>-<NN> (D-352) that the technician looks up in
# docs/guides/INSTALL-ERRORS.ar.md. Main.ps1's trap prints the message, the code, the log path and "corbot doctor".
function Stop-Install {
  param([Parameter(Mandatory = $true)][string]$Code, [Parameter(Mandatory = $true)][string]$Message)
  $ex = [System.Exception]::new($Message)
  $ex.Data['corbot_code'] = $Code
  throw $ex
}

function Get-InstallErrorCode {
  param($ErrorRecord)
  $ex = $ErrorRecord
  if ($ErrorRecord -is [System.Management.Automation.ErrorRecord]) { $ex = $ErrorRecord.Exception }
  while ($ex) {
    if ($ex.Data -and $ex.Data.Contains('corbot_code')) { return [string]$ex.Data['corbot_code'] }
    $ex = $ex.InnerException
  }
  return 'E-GEN-01'
}

# ---- src/Log.ps1 ----
# T-P6-11 install log (C:\ProgramData\CorBot\logs\install-<stamp>.log). Every line passes Protect-LogText first:
# Telegram bot tokens, sk- API keys and bearer tokens never reach the file; activation keys keep only their ends.
function Protect-LogText {
  param([AllowEmptyString()][string]$Text)
  if ($null -eq $Text) { return '' }
  $t = $Text -replace '\d{8,}:[A-Za-z0-9_-]{30,}', '***telegram-token***'
  $t = $t -replace 'sk-[A-Za-z0-9_-]{20,}', 'sk-***'
  $t = $t -replace '(?i)(bearer\s+)[A-Za-z0-9._~+/=-]{8,}', '$1***'
  $t = $t -replace '\b(CB-[0-9A-Z]{5})-[0-9A-Z]{5}-[0-9A-Z]{5}-([0-9A-Z]{5})\b', '$1-*****-*****-$2'
  return $t
}

function Write-InstallLog {
  param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Message, [ValidateSet('INFO', 'WARN', 'ERROR')][string]$Level = 'INFO', [string]$Path)
  if (-not $Path) { $Path = $script:CorbotLogPath }
  if (-not $Path) { return }
  $dir = Split-Path -Parent $Path
  if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  $line = '{0} {1} {2}' -f (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz'), $Level, (Protect-LogText $Message)
  Add-Content -Path $Path -Value $line -Encoding UTF8
}

# ---- src/Ui.ps1 ----
# T-P6-11 terminal UI (spec section 2): numbered steps, one result line per check, one question at a time with a default,
# progress for downloads, a spinner for waits. No logic here. Source stays ASCII; symbols are built at run time.

function Test-FancyConsole {
  try { return [bool]$Host.UI.SupportsVirtualTerminal } catch { return $false }
}

function Get-Mark {
  param([ValidateSet('ok', 'fail', 'warn', 'info')][string]$Kind)
  if (Test-FancyConsole) {
    switch ($Kind) { 'ok' { return [string][char]0x2713 } 'fail' { return [string][char]0x2717 } 'warn' { return '!' } default { return '-' } }
  }
  switch ($Kind) { 'ok' { return '[OK]' } 'fail' { return '[X]' } 'warn' { return '[!]' } default { return '[-]' } }
}

function Write-Banner {
  param([string]$Version, [string]$LogPath)
  try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { Write-Verbose 'console encoding unchanged' }
  $art = @(
    '   ____           ____        _',
    '  / ___|___  _ __| __ )  ___ | |_',
    ' | |   / _ \| ''__|  _ \ / _ \| __|',
    ' | |__| (_) | |  | |_) | (_) | |_',
    '  \____\___/|_|  |____/ \___/ \__|'
  )
  $side = @((Get-Str 'banner.title' $Version), (Get-Str 'banner.by'), '', (Get-Str 'banner.log' $LogPath), '')
  for ($i = 0; $i -lt $art.Count; $i++) {
    Write-Host ($art[$i].PadRight(38)) -ForegroundColor Cyan -NoNewline
    Write-Host $side[$i]
  }
  Write-Host ''
}

function Start-Step {
  param([Parameter(Mandatory = $true)][int]$N, [Parameter(Mandatory = $true)][int]$Total, [Parameter(Mandatory = $true)][string]$Title)
  Write-Host ''
  Write-Host (Get-Str 'step.title' $N $Total $Title) -ForegroundColor White
}

function Write-Ok { param([string]$Message) Write-Host ('      {0} {1}' -f (Get-Mark ok), $Message) -ForegroundColor Green }
function Write-Warn { param([string]$Message) Write-Host ('      {0} {1}' -f (Get-Mark warn), $Message) -ForegroundColor Yellow }
function Write-Info { param([string]$Message) Write-Host ('      {0}' -f $Message) }
function Write-Fail {
  param([string]$Message, [string]$Code)
  $suffix = ''
  if ($Code) { $suffix = "  ($Code)" }
  Write-Host ('      {0} {1}{2}' -f (Get-Mark fail), $Message, $suffix) -ForegroundColor Red
}

function Test-AssumeDefault { return ($env:CORBOT_ASSUME_DEFAULTS -eq '1') }

function Read-Choice {
  param([Parameter(Mandatory = $true)][string]$Prompt, [Parameter(Mandatory = $true)][string]$Default, [string[]]$Choices)
  if (Test-AssumeDefault) { return $Default }
  while ($true) {
    $a = Read-Host ('      {0} [{1}]' -f $Prompt, $Default)
    if ($null -eq $a) { $a = '' }
    $a = $a.Trim()
    if ($a -eq '') { return $Default }
    if (-not $Choices -or $Choices -contains $a) { return $a }
    Write-Warn (Get-Str 'ui.choose_one' ($Choices -join ', '))
  }
}

function Read-Text {
  # A free-text answer (a name, a URL). Empty input returns the default; -Required asks again while empty.
  param([Parameter(Mandatory = $true)][string]$Prompt, [string]$Default = '', [switch]$Required)
  if (Test-AssumeDefault -and $Default) { return $Default }
  while ($true) {
    $shown = '      {0}' -f $Prompt
    if ($Default) { $shown = '      {0} [{1}]' -f $Prompt, $Default }
    $a = Read-Host $shown
    if ($null -eq $a) { $a = '' }
    $a = $a.Trim()
    if ($a -eq '') { $a = $Default }
    if ($a -ne '' -or -not $Required) { return $a }
  }
}

function Read-YesNo {
  param([Parameter(Mandatory = $true)][string]$Prompt, [bool]$Default = $true)
  if (Test-AssumeDefault) { return $Default }
  $hint = 'y/N'
  if ($Default) { $hint = 'Y/n' }
  while ($true) {
    $a = Read-Host ('      {0} [{1}]' -f $Prompt, $hint)
    if ($null -eq $a) { $a = '' }
    switch -Regex ($a.Trim()) {
      '^$' { return $Default }
      '^(y|yes)$' { return $true }
      '^(n|no)$' { return $false }
      default { Write-Warn (Get-Str 'ui.yes_no') }
    }
  }
}

function Read-Secret {
  param([Parameter(Mandatory = $true)][string]$Prompt)
  return (Read-Host -AsSecureString ('      {0}' -f $Prompt))
}

function ConvertFrom-SecureToPlain {
  param([Parameter(Mandatory = $true)][Security.SecureString]$Secure)
  $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secure)
  try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
}

function Format-Progress {
  param([double]$Done, [double]$Total, [double]$Seconds)
  $mb = 1MB
  $speed = 0
  if ($Seconds -gt 0) { $speed = $Done / $Seconds }
  $left = ''
  if ($speed -gt 0 -and $Total -gt $Done) {
    $eta = [int][math]::Ceiling(($Total - $Done) / $speed)
    $left = (', {0}:{1:00} left' -f [int][math]::Floor($eta / 60), ($eta % 60))
  }
  $c = [Globalization.CultureInfo]::InvariantCulture
  return [string]::Format($c, '{0:F1} / {1:F1} MB, {2:F1} MB/s{3}', ($Done / $mb), ($Total / $mb), ($speed / $mb), $left)
}

function Show-Progress {
  param([Parameter(Mandatory = $true)][string]$Activity, [double]$Done, [double]$Total, [double]$Seconds, [switch]$Completed)
  if ($Completed) { Write-Progress -Activity $Activity -Completed; return }
  $pct = 0
  if ($Total -gt 0) { $pct = [int][math]::Min(100, [math]::Floor(100 * $Done / $Total)) }
  Write-Progress -Activity $Activity -Status (Format-Progress -Done $Done -Total $Total -Seconds $Seconds) -PercentComplete $pct
}

function Invoke-WithSpinner {
  # Runs the block in a background job (it sees only its arguments, not this script's functions) and animates |/-\.
  param([Parameter(Mandatory = $true)][string]$Message, [Parameter(Mandatory = $true)][scriptblock]$ScriptBlock,
    [object[]]$ArgumentList = @(), [int]$TimeoutSec = 600)
  $job = Start-Job -ScriptBlock $ScriptBlock -ArgumentList $ArgumentList
  $frames = '|', '/', '-', '\'
  $i = 0
  $deadline = (Get-Date).AddSeconds($TimeoutSec)
  try {
    while ($job.State -eq 'Running' -or $job.State -eq 'NotStarted') {
      if ((Get-Date) -gt $deadline) { throw (Get-Str 'ui.timed_out' $Message $TimeoutSec) }
      Write-Host ("`r      {0} {1}" -f $frames[$i % 4], $Message) -NoNewline
      $i++
      Start-Sleep -Milliseconds 200
    }
    Write-Host ("`r{0}`r" -f (' ' * ($Message.Length + 10))) -NoNewline
    if ($job.State -eq 'Failed') { throw $job.ChildJobs[0].JobStateInfo.Reason }
    return (Receive-Job -Job $job)
  } finally {
    Stop-Job -Job $job -ErrorAction SilentlyContinue
    Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
  }
}

function Wait-Until {
  # Polls a condition in this process (it may call this script's functions), with a spinner; $true when it held.
  param([Parameter(Mandatory = $true)][string]$Message, [Parameter(Mandatory = $true)][scriptblock]$Condition,
    [int]$TimeoutSec = 300, [int]$IntervalSec = 3)
  $frames = '|', '/', '-', '\'
  $i = 0
  $deadline = (Get-Date).AddSeconds($TimeoutSec)
  while ((Get-Date) -lt $deadline) {
    if (& $Condition) { Write-Host ("`r{0}`r" -f (' ' * ($Message.Length + 10))) -NoNewline; return $true }
    for ($k = 0; $k -lt ($IntervalSec * 5); $k++) {
      Write-Host ("`r      {0} {1}" -f $frames[$i % 4], $Message) -NoNewline
      $i++
      Start-Sleep -Milliseconds 200
    }
  }
  Write-Host ''
  return $false
}

# ---- src/State.ps1 ----
# T-P6-11 resumable install state (spec section 2.5): C:\ProgramData\CorBot\install-state.json records each finished step and
# the choices made (distro name, data folder...). A re-run skips finished steps. Written atomically (tmp + move).
function ConvertTo-HashtableDeep {
  param($InputObject)
  if ($null -eq $InputObject) { return $null }
  if ($InputObject -is [System.Collections.IDictionary]) {
    $h = @{}
    foreach ($k in $InputObject.Keys) { $h[$k] = ConvertTo-HashtableDeep $InputObject[$k] }
    return $h
  }
  if ($InputObject -is [pscustomobject]) {
    $h = @{}
    foreach ($p in $InputObject.PSObject.Properties) { $h[$p.Name] = ConvertTo-HashtableDeep $p.Value }
    return $h
  }
  if ($InputObject -is [array]) { return , @($InputObject | ForEach-Object { ConvertTo-HashtableDeep $_ }) }
  return $InputObject
}

function Get-StatePath {
  param([string]$Path)
  if ($Path) { return $Path }
  if ($script:CorbotStatePath) { return $script:CorbotStatePath }
  return (Join-Path $env:ProgramData 'CorBot\install-state.json')
}

function Get-InstallState {
  param([string]$Path)
  $p = Get-StatePath $Path
  if (-not (Test-Path $p)) { return @{ version = 1; steps = @{}; values = @{} } }
  $s = ConvertTo-HashtableDeep (Get-Content -Path $p -Raw | ConvertFrom-Json)
  if (-not $s.steps) { $s.steps = @{} }
  if (-not $s.values) { $s.values = @{} }
  return $s
}

function Save-InstallState {
  param([Parameter(Mandatory = $true)][hashtable]$State, [string]$Path)
  $p = Get-StatePath $Path
  $dir = Split-Path -Parent $p
  if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  $tmp = "$p.tmp"
  $json = $State | ConvertTo-Json -Depth 8
  # An antivirus scan can hold a just-written file for a moment: retry briefly instead of failing the install.
  for ($i = 1; $i -le 10; $i++) {
    try {
      Set-Content -Path $tmp -Value $json -Encoding UTF8 -ErrorAction Stop
      Move-Item -Path $tmp -Destination $p -Force -ErrorAction Stop
      return
    } catch {
      if ($i -eq 10) { throw }
      Start-Sleep -Milliseconds (100 * $i)
    }
  }
}

function Set-StepDone {
  param([Parameter(Mandatory = $true)][string]$Name, [hashtable]$Data = @{}, [string]$Path)
  $s = Get-InstallState -Path $Path
  $s.steps[$Name] = @{ done_at = (Get-Date).ToUniversalTime().ToString('o'); data = $Data }
  Save-InstallState -State $s -Path $Path
}

function Clear-StepDone {
  param([Parameter(Mandatory = $true)][string]$Name, [string]$Path)
  $s = Get-InstallState -Path $Path
  if ($s.steps.ContainsKey($Name)) { $s.steps.Remove($Name) }
  Save-InstallState -State $s -Path $Path
}

function Test-StepDone {
  param([Parameter(Mandatory = $true)][string]$Name, [string]$Path)
  return [bool]((Get-InstallState -Path $Path).steps.ContainsKey($Name))
}

function Set-StateValue {
  param([Parameter(Mandatory = $true)][string]$Name, $Value, [string]$Path)
  $s = Get-InstallState -Path $Path
  $s.values[$Name] = $Value
  Save-InstallState -State $s -Path $Path
}

function Get-StateValue {
  param([Parameter(Mandatory = $true)][string]$Name, $Default = $null, [string]$Path)
  $v = (Get-InstallState -Path $Path).values
  if ($v.ContainsKey($Name)) { return $v[$Name] }
  return $Default
}

# ---- src/Key.ps1 ----
# T-P6-11: the two @ours/license computations the installer needs before Node exists on the machine.
# Reference: parseActivationKey (packages/license/src/formats.ts) and fingerprintOf (license.ts, get-fingerprint.ps1).
# tests/vectors.json pins both sides (Key.Tests.ps1 here, tests/ci/installer-vectors.test.ts there).

$script:Crockford = '0123456789ABCDEFGHJKMNPQRSTVWXYZ'

function Get-KeyChecksumChar {
  param([Parameter(Mandatory = $true)][string]$Body19)
  $sum = 0
  for ($i = 0; $i -lt $Body19.Length; $i++) { $sum = ($sum + $script:Crockford.IndexOf($Body19[$i]) * ($i + 1)) % 32 }
  return $script:Crockford[$sum]
}

function Test-ActivationKeyShape {
  # Returns @{ ok = $true; key = 'CB-XXXXX-XXXXX-XXXXX-XXXXX' } or @{ ok = $false; reason = 'shape' | 'checksum' }.
  param([AllowEmptyString()][string]$Key)
  if ($null -eq $Key) { $Key = '' }
  $folded = $Key.Trim().ToUpperInvariant().Replace('O', '0').Replace('I', '1').Replace('L', '1')
  $m = [regex]::Match($folded, '^CB-?([0-9A-Z]{5})-?([0-9A-Z]{5})-?([0-9A-Z]{5})-?([0-9A-Z]{5})$')
  if (-not $m.Success) { return [pscustomobject]@{ ok = $false; reason = 'shape'; key = $null } }
  $s = $m.Groups[1].Value + $m.Groups[2].Value + $m.Groups[3].Value + $m.Groups[4].Value
  foreach ($c in $s.ToCharArray()) { if ($script:Crockford.IndexOf($c) -lt 0) { return [pscustomobject]@{ ok = $false; reason = 'shape'; key = $null } } }
  if ((Get-KeyChecksumChar $s.Substring(0, 19)) -ne $s[19]) { return [pscustomobject]@{ ok = $false; reason = 'checksum'; key = $null } }
  $canon = 'CB-{0}-{1}-{2}-{3}' -f $s.Substring(0, 5), $s.Substring(5, 5), $s.Substring(10, 5), $s.Substring(15, 5)
  return [pscustomobject]@{ ok = $true; reason = $null; key = $canon }
}

function Get-MachineFingerprint {
  # SHA-256 of "corbot-fp-v1`n<SMBIOS UUID>`n<MachineGuid>", both trimmed and lower-cased (D-335).
  param([string]$Uuid, [string]$Guid)
  if (-not $Uuid) { $Uuid = (Get-CimInstance Win32_ComputerSystemProduct).UUID }
  if (-not $Guid) { $Guid = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Cryptography' -Name MachineGuid).MachineGuid }
  $text = "corbot-fp-v1`n$($Uuid.Trim().ToLowerInvariant())`n$($Guid.Trim().ToLowerInvariant())"
  $sha = [System.Security.Cryptography.SHA256]::Create()
  try { $hash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($text)) } finally { $sha.Dispose() }
  return (-join ($hash | ForEach-Object { $_.ToString('x2') }))
}

function Format-MachineId {
  param([Parameter(Mandatory = $true)][string]$Fingerprint)
  return ('{0}...{1}' -f $Fingerprint.Substring(0, 4), $Fingerprint.Substring($Fingerprint.Length - 4))
}

# ---- src/Preflight.ps1 ----
# T-P6-11 step 1 (spec section 3): this computer and its network. Machine facts use the same field names as
# preflight.ps1 -FactsJson (T-P6-03), so recorded facts can be replayed in tests. Reads only; changes nothing.
# Tier figures are provisional until VER-040 calibrates XS (D-311, D-351).

function Get-MachineFact {
  $os = Get-CimInstance Win32_OperatingSystem
  $cs = Get-CimInstance Win32_ComputerSystem
  $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  $admin = ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  return [pscustomobject]@{
    caption = $os.Caption; build = [int]$os.BuildNumber; arch = $os.OSArchitecture
    cpu = $cpu.Name; cores = [int]$cpu.NumberOfCores; logical = [int]$cpu.NumberOfLogicalProcessors
    ram_gb = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
    virt_firmware = [bool]$cpu.VirtualizationFirmwareEnabled; hypervisor_present = [bool]$cs.HypervisorPresent
    is_admin = [bool]$admin
  }
}

function Get-TierForRam {
  param([Parameter(Mandatory = $true)][double]$RamGb)
  # The S and M figures of ch.17 section 17.2 are what WSL gets, so the machine needs that plus room for Windows.
  if ($RamGb -ge 80) { return 'M' }
  if ($RamGb -ge 40) { return 'S' }
  return 'XS'
}

function New-Check {
  param([string]$Id, [string]$Status, [string]$Detail, [string]$Code, [string]$Tier)
  return [pscustomobject]@{ id = $Id; status = $Status; detail = $Detail; code = $Code; tier = $Tier }
}

function Test-MachineFact {
  param([Parameter(Mandatory = $true)]$Facts)
  $r = New-Object System.Collections.ArrayList
  $isEdition = ("$($Facts.caption)" -match 'Windows 11 (Pro|Enterprise)\b') -and ("$($Facts.caption)" -notmatch 'Education')
  if ($isEdition -and [int]$Facts.build -ge 22000) { [void]$r.Add((New-Check 'os' 'pass' (Get-Str 'pre.os_ok' $Facts.caption $Facts.build))) }
  else { [void]$r.Add((New-Check 'os' 'fail' (Get-Str 'pre.os_bad' $Facts.caption) 'E-PRE-01')) }
  if ($Facts.is_admin) { [void]$r.Add((New-Check 'admin' 'pass' (Get-Str 'pre.admin_ok'))) }
  else { [void]$r.Add((New-Check 'admin' 'fail' (Get-Str 'pre.admin_bad') 'E-PRE-02')) }
  if ($Facts.virt_firmware -or $Facts.hypervisor_present) { [void]$r.Add((New-Check 'virtualization' 'pass' (Get-Str 'pre.virt_ok'))) }
  else { [void]$r.Add((New-Check 'virtualization' 'fail' (Get-Str 'pre.virt_bad') 'E-PRE-03')) }
  if ("$($Facts.arch)" -match '64' -and "$($Facts.arch)" -notmatch 'ARM') { [void]$r.Add((New-Check 'arch' 'pass' (Get-Str 'pre.arch_ok'))) }
  else { [void]$r.Add((New-Check 'arch' 'fail' (Get-Str 'pre.arch_bad' $Facts.arch) 'E-PRE-04')) }
  $tier = Get-TierForRam ([double]$Facts.ram_gb)
  if ([double]$Facts.ram_gb -lt 15) { [void]$r.Add((New-Check 'ram' 'warn' (Get-Str 'pre.ram_low' $Facts.ram_gb $tier) '' $tier)) }
  else { [void]$r.Add((New-Check 'ram' 'pass' (Get-Str 'pre.ram_ok' $Facts.ram_gb $tier) '' $tier)) }
  return $r.ToArray()
}

function Test-UrlReachable {
  # Reachable = a 2xx/3xx answer. A 403 counts as blocked: that is how download.docker.com answers from Sudan.
  # HEAD first; when it fails, GET (the license server's Worker answers HEAD /health with 404, D-356).
  param([Parameter(Mandatory = $true)][string]$Url, [int]$TimeoutSec = 15)
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  foreach ($m in 'Head', 'Get') {
    try {
      $res = Invoke-WebRequest -Uri $Url -Method $m -UseBasicParsing -TimeoutSec $TimeoutSec -MaximumRedirection 5 -ErrorAction Stop
      if ([int]$res.StatusCode -ge 200 -and [int]$res.StatusCode -lt 400) { return $true }
    } catch {
      Write-Verbose ('{0} {1}: {2}' -f $m, $Url, $_.Exception.Message)
    }
  }
  return $false
}

# D-356: the check asks for the signed release file, not the archive's front page (its directory listing is 403 for
# everyone, which read as "blocked"). archive.ubuntu.com first; the other mirrors only if a customer network blocks it
# (Docker Hub and download.docker.com are blocked from Sudan). All carry noble, noble-updates and noble-security, and
# apt checks Ubuntu's signature on every index, so a mirror cannot alter packages.
$script:UbuntuMirrors = @(
  'http://archive.ubuntu.com/ubuntu',
  'http://azure.archive.ubuntu.com/ubuntu',
  'https://mirrors.edge.kernel.org/ubuntu',
  'http://de.archive.ubuntu.com/ubuntu'
)

function Select-UbuntuMirror {
  # The first mirror whose signed noble release file answers; $null when none does.
  param([scriptblock]$Probe)
  if (-not $Probe) { $Probe = { param($u) Test-UrlReachable -Url $u } }
  foreach ($m in $script:UbuntuMirrors) {
    if ([bool](& $Probe "$m/dists/noble/InRelease")) { return $m }
  }
  return $null
}

function Test-NetworkTarget {
  param([Parameter(Mandatory = $true)][string]$ServerUrl, [scriptblock]$Probe)
  if (-not $Probe) { $Probe = { param($u) Test-UrlReachable -Url $u } }
  $base = $ServerUrl.TrimEnd('/')
  $targets = @(
    @{ id = 'net_github'; url = 'https://github.com/'; name = 'GitHub'; code = 'E-NET-01'; needed = $true },
    @{ id = 'net_license'; url = "$base/health"; name = (Get-Str 'pre.license_server'); code = 'E-NET-02'; needed = $true },
    @{ id = 'net_ubuntu_images'; url = 'https://cloud-images.ubuntu.com/wsl/'; name = 'cloud-images.ubuntu.com'; code = 'E-NET-03'; needed = $true },
    @{ id = 'net_docker'; url = 'https://download.docker.com/'; name = 'download.docker.com'; code = ''; needed = $false }
  )
  $r = New-Object System.Collections.ArrayList
  # Ubuntu packages: any mirror will do (D-356); the check names the one that answered.
  $mirror = Select-UbuntuMirror -Probe $Probe
  $archive = if ($mirror) { New-Check 'net_ubuntu_archive' 'pass' (Get-Str 'pre.net_ok' ([uri]$mirror).Host) }
  else { New-Check 'net_ubuntu_archive' 'fail' (Get-Str 'pre.net_bad' (Get-Str 'pre.ubuntu_packages')) 'E-NET-04' }
  foreach ($t in $targets) {
    if ($t.id -eq 'net_docker') { [void]$r.Add($archive) }
    $ok = [bool](& $Probe $t.url)
    if ($ok) { [void]$r.Add((New-Check $t.id 'pass' (Get-Str 'pre.net_ok' $t.name))) }
    elseif ($t.needed) { [void]$r.Add((New-Check $t.id 'fail' (Get-Str 'pre.net_bad' $t.name) $t.code)) }
    else { [void]$r.Add((New-Check $t.id 'info' (Get-Str 'pre.net_not_needed' $t.name))) }
  }
  return $r.ToArray()
}

function Invoke-StepPreflight {
  # Prints one line per check; stops on the first failing check with its code. Returns the suggested tier and facts.
  param([Parameter(Mandatory = $true)][string]$ServerUrl, $Facts, [scriptblock]$Probe)
  if (-not $Facts) { $Facts = Get-MachineFact }
  $checks = @(Test-MachineFact -Facts $Facts) + @(Test-NetworkTarget -ServerUrl $ServerUrl -Probe $Probe)
  foreach ($c in $checks) {
    Write-InstallLog ('preflight {0} {1} {2}' -f $c.id, $c.status, $c.detail)
    switch ($c.status) {
      'pass' { Write-Ok $c.detail }
      'warn' { Write-Warn $c.detail }
      'info' { Write-Info $c.detail }
      default { Write-Fail -Message $c.detail -Code $c.code }
    }
  }
  $failed = @($checks | Where-Object { $_.status -eq 'fail' })
  if ($failed.Count -gt 0) { Stop-Install -Code $failed[0].code -Message (Get-Str 'pre.failed') }
  $tier = (@($checks | Where-Object { $_.id -eq 'ram' })[0]).tier
  return [pscustomobject]@{ tier = $tier; facts = $Facts }
}

# ---- src/Server.ps1 ----
# T-P6-11 step 2: the early, unsigned key check (POST /v1/check, D-350) before the WSL distro exists. Binds nothing;
# the signed activation with the machine key runs in step 6 inside the distro (Windows PowerShell 5.1 has no Ed25519).

function Invoke-JsonPost {
  # Never throws: returns @{ status; body; error }. status 0 = no answer (network, DNS, TLS, timeout).
  param([Parameter(Mandatory = $true)][string]$Url, [Parameter(Mandatory = $true)][hashtable]$Body, [int]$TimeoutSec = 30)
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  $json = $Body | ConvertTo-Json -Compress
  try {
    $res = Invoke-WebRequest -Uri $Url -Method Post -Body ([Text.Encoding]::UTF8.GetBytes($json)) -ContentType 'application/json' `
      -UseBasicParsing -TimeoutSec $TimeoutSec -ErrorAction Stop
    $parsed = $null
    if ($res.Content) { $parsed = $res.Content | ConvertFrom-Json }
    return [pscustomobject]@{ status = [int]$res.StatusCode; body = $parsed; error = $null }
  } catch {
    $resp = $null
    if ($_.Exception -is [System.Net.WebException]) { $resp = $_.Exception.Response }
    if ($resp) {
      $text = ''
      try {
        $reader = New-Object IO.StreamReader($resp.GetResponseStream())
        $text = $reader.ReadToEnd()
        $reader.Dispose()
      } catch { $text = '' }
      $parsed = $null
      try { $parsed = $text | ConvertFrom-Json } catch { $parsed = $null }
      return [pscustomobject]@{ status = [int]$resp.StatusCode; body = $parsed; error = $null }
    }
    return [pscustomobject]@{ status = 0; body = $null; error = $_.Exception.Message }
  }
}

function Get-RefusalCode {
  param([string]$Reason)
  switch ($Reason) {
    'revoked' { return 'E-LIC-02' }
    'expired' { return 'E-LIC-03' }
    'rate_limited' { return 'E-LIC-04' }
    'locked' { return 'E-LIC-04' }
    default { return 'E-LIC-01' }
  }
}

function Invoke-KeyCheck {
  # Returns @{ ok = $true; customer; max_employees; max_agents; expires_at; bound; this_machine }
  #      or @{ ok = $false; code; message; reason }.
  param([Parameter(Mandatory = $true)][string]$ServerUrl, [Parameter(Mandatory = $true)][string]$Key, [Parameter(Mandatory = $true)][string]$Fingerprint)
  $r = Invoke-JsonPost -Url ($ServerUrl.TrimEnd('/') + '/v1/check') -Body @{ key = $Key; fingerprint = $Fingerprint }
  if ($r.status -eq 0) {
    return [pscustomobject]@{ ok = $false; code = 'E-LIC-05'; reason = 'unreachable'; message = (Get-Str 'lic.unreachable') }
  }
  if ($r.status -ne 200) {
    $reason = 'invalid_key'
    if ($r.body -and $r.body.error) { $reason = [string]$r.body.error }
    $code = Get-RefusalCode $reason
    return [pscustomobject]@{ ok = $false; code = $code; reason = $reason; message = (Get-Str ('lic.' + $code)) }
  }
  $b = $r.body
  if ($b.bound -and -not $b.this_machine) {
    return [pscustomobject]@{ ok = $false; code = 'E-LIC-06'; reason = 'bound'; message = (Get-Str 'lic.E-LIC-06') }
  }
  return [pscustomobject]@{
    ok = $true; customer = $b.customer; max_employees = $b.max_employees; max_agents = $b.max_agents
    expires_at = $b.expires_at; bound = [bool]$b.bound; this_machine = [bool]$b.this_machine
  }
}

function Invoke-StepLicense {
  # Asks for the key (local checksum first), checks it on the server, shows the company and asks to confirm.
  # Returns @{ key; customer; ... }. Five wrong tries stop the install (the server locks a key after five anyway).
  param([Parameter(Mandatory = $true)][string]$ServerUrl, [Parameter(Mandatory = $true)][string]$Fingerprint, [string]$Key)
  Write-Info (Get-Str 'lic.machine_id' (Format-MachineId $Fingerprint))
  for ($try = 1; $try -le 5; $try++) {
    $typed = $Key
    $Key = $null
    if (-not $typed) { $typed = Read-Text -Prompt (Get-Str 'lic.ask_key') -Required }
    $shape = Test-ActivationKeyShape -Key $typed
    if (-not $shape.ok) {
      if ($shape.reason -eq 'checksum') { Write-Warn (Get-Str 'lic.typo') } else { Write-Warn (Get-Str 'lic.shape') }
      continue
    }
    Write-InstallLog ('license check {0}' -f $shape.key)
    $r = Invoke-KeyCheck -ServerUrl $ServerUrl -Key $shape.key -Fingerprint $Fingerprint
    if (-not $r.ok) {
      Write-InstallLog ('license refused {0} {1}' -f $r.code, $r.reason) -Level WARN
      if ($r.code -eq 'E-LIC-01') { Write-Fail -Message $r.message -Code $r.code; continue }
      Stop-Install -Code $r.code -Message $r.message
    }
    $until = "$($r.expires_at)"
    if ($until.Length -ge 10) { $until = $until.Substring(0, 10) }
    if ($r.this_machine) { Write-Info (Get-Str 'lic.reinstall') }
    Write-Ok (Get-Str 'lic.ok' $r.customer $r.max_employees $r.max_agents $until)
    if (Read-YesNo -Prompt (Get-Str 'lic.confirm') -Default $true) {
      return [pscustomobject]@{ key = $shape.key; customer = $r.customer; max_employees = $r.max_employees; max_agents = $r.max_agents; expires_at = $r.expires_at }
    }
  }
  Stop-Install -Code 'E-LIC-07' -Message (Get-Str 'lic.too_many_tries')
}

# ---- src/Wsl.ps1 ----
# T-P6-11 steps 3-5 (spec section 3): the data drive, WSL2 (with resume after the reboot it may need), .wslconfig, and the
# Ubuntu 24.04 rootfs imported as the CorBot distro. Windows is changed only after the step says what it will do.

# Pinned Ubuntu WSL image (D-351): a dated release, so a new upstream build never changes what customers get.
$script:UbuntuRootfsUrl = 'https://cloud-images.ubuntu.com/wsl/releases/24.04/20240423/ubuntu-noble-wsl-amd64-wsl.rootfs.tar.gz'
$script:UbuntuSumsUrl = 'https://cloud-images.ubuntu.com/wsl/releases/24.04/20240423/SHA256SUMS'
$script:UbuntuRootfsSha256 = '8251e27ffff381a4af5f41dcb94d867de3e0d9774a9241908ab34555d99315ea'
$script:ResumeTaskName = 'CorBot Install Resume'

function ConvertTo-WslPath {
  param([Parameter(Mandatory = $true)][string]$WindowsPath)
  $m = [regex]::Match($WindowsPath, '^([A-Za-z]):\\?(.*)$')
  if (-not $m.Success) { throw "not a drive path: $WindowsPath" }
  $rest = $m.Groups[2].Value -replace '\\', '/'
  $p = '/mnt/' + $m.Groups[1].Value.ToLower()
  if ($rest) { $p = $p + '/' + $rest.TrimEnd('/') }
  return $p
}

$script:WslCommandDir = $null # tests point this at TestDrive

function ConvertTo-WslTransport {
  # D-357: wsl.exe hands everything after `--` to an outer `bash -c` as raw text, so `$`, `"` and backticks in a
  # `bash -lc <command>` were expanded by that outer shell first ($(seq 1 60) became 60 lines: E-ENG-01 on the first
  # real run). The command is written to a script file instead (LF, no BOM) and run as `bash -l <file>`; the file
  # path has no special characters. Other wsl.exe calls pass through. Returns @{ arguments; file }.
  param([Parameter(Mandatory = $true)][string[]]$Arguments)
  $n = $Arguments.Count
  if ($n -lt 4 -or $Arguments[$n - 4] -ne '--' -or $Arguments[$n - 3] -ne 'bash' -or $Arguments[$n - 2] -ne '-lc') {
    return [pscustomobject]@{ arguments = $Arguments; file = $null }
  }
  $dir = if ($script:WslCommandDir) { $script:WslCommandDir } else { Join-Path $env:ProgramData 'CorBot\tmp' }
  if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  $file = Join-Path $dir ('cmd-{0}.sh' -f [guid]::NewGuid().ToString('N'))
  $text = ($Arguments[$n - 1] -replace "`r`n", "`n").TrimEnd("`n") + "`n"
  [IO.File]::WriteAllText($file, $text, (New-Object Text.UTF8Encoding($false)))
  $out = @($Arguments[0..($n - 3)]) + @('-l', (ConvertTo-WslPath $file))
  return [pscustomobject]@{ arguments = [string[]]$out; file = $file }
}

function Invoke-WslExe {
  # wsl.exe writes UTF-16 unless WSL_UTF8=1. Returns @{ exit; output } and never throws.
  param([Parameter(Mandatory = $true)][string[]]$Arguments)
  $env:WSL_UTF8 = '1'
  $t = ConvertTo-WslTransport -Arguments $Arguments
  try {
    $a = $t.arguments
    $out = & wsl.exe @a 2>&1 | Out-String
    return [pscustomobject]@{ exit = $LASTEXITCODE; output = $out.Trim() }
  } finally {
    if ($t.file) { Remove-Item -LiteralPath $t.file -Force -ErrorAction SilentlyContinue }
  }
}

function Get-WslDistroName {
  $r = Invoke-WslExe -Arguments @('--list', '--quiet')
  if ($r.exit -ne 0) { return @() }
  return @($r.output -split "`r?`n" | ForEach-Object { $_.Trim([char]0, ' ') } | Where-Object { $_ })
}

function Assert-OwnDistroName {
  param([Parameter(Mandatory = $true)][string]$Name)
  if ($Name -match '^docker-desktop') { throw "refusing to touch Docker Desktop's distro $Name" }
}

# ---- step 3: data drive -------------------------------------------------------------------------------------------

function Get-DataVolume {
  return @(Get-Volume | Where-Object { $_.DriveLetter } | ForEach-Object {
      $bl = 'unknown'
      try { $bl = "$((Get-BitLockerVolume -MountPoint "$($_.DriveLetter):" -ErrorAction Stop).ProtectionStatus)" } catch { $bl = 'unknown' }
      [pscustomobject]@{ letter = "$($_.DriveLetter):"; free_gb = [math]::Round($_.SizeRemaining / 1GB, 1); bitlocker = $bl; type = "$($_.DriveType)"; fs = "$($_.FileSystem)" }
    })
}

function Get-DataDriveChoice {
  param([Parameter(Mandatory = $true)][object[]]$Volumes, [string]$SystemDrive = $env:SystemDrive)
  $sys = $SystemDrive.TrimEnd('\').ToUpper()
  $ok = @($Volumes | Where-Object { $_.type -eq 'Fixed' -and $_.fs -eq 'NTFS' })
  $others = @($ok | Where-Object { $_.letter.ToUpper() -ne $sys } | Sort-Object -Property free_gb -Descending)
  $system = @($ok | Where-Object { $_.letter.ToUpper() -eq $sys })
  $list = @($others + $system)
  $i = 0
  return @($list | ForEach-Object {
      $i++
      [pscustomobject]@{ n = $i; letter = $_.letter.ToUpper(); free_gb = $_.free_gb; bitlocker = $_.bitlocker; system = ($_.letter.ToUpper() -eq $sys); recommended = ($i -eq 1) }
    })
}

function Invoke-StepDataDrive {
  param([Parameter(Mandatory = $true)][double]$MinFreeGB, [string]$DataDir)
  if ($DataDir) { Write-Info (Get-Str 'dsk.using' $DataDir); return $DataDir }
  $choices = @(Get-DataDriveChoice -Volumes (Get-DataVolume))
  if ($choices.Count -eq 0) { Stop-Install -Code 'E-DSK-01' -Message (Get-Str 'dsk.none') }
  foreach ($c in $choices) {
    $tag = ''
    if ($c.recommended) { $tag = '   ' + (Get-Str 'dsk.recommended') }
    Write-Info ('{0}) {1}  {2,6:N0} GB free{3}' -f $c.n, $c.letter, $c.free_gb, $tag)
  }
  $pick = Read-Choice -Prompt (Get-Str 'dsk.choose') -Default '1' -Choices @($choices | ForEach-Object { [string]$_.n })
  $c = @($choices | Where-Object { [string]$_.n -eq $pick })[0]
  if ($c.free_gb -lt $MinFreeGB) { Stop-Install -Code 'E-DSK-01' -Message (Get-Str 'dsk.small' $c.letter $c.free_gb $MinFreeGB) }
  if ($c.bitlocker -ne 'On') { Write-Warn (Get-Str 'dsk.bitlocker' $c.letter) }
  $dir = Join-Path ($c.letter + '\') 'CorBot'
  Write-InstallLog ('data dir {0} free={1}GB bitlocker={2}' -f $dir, $c.free_gb, $c.bitlocker)
  return $dir
}

# ---- step 4: WSL ---------------------------------------------------------------------------------------------------

function Test-WslReady {
  # The Store WSL answers --version (the inbox stub does not); the VM platform feature must be on.
  $v = Invoke-WslExe -Arguments @('--version')
  if ($v.exit -ne 0) { return $false }
  try {
    $f = Get-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -ErrorAction Stop
    return ("$($f.State)" -eq 'Enabled')
  } catch { return $false }
}

function Install-WslIfMissing {
  if (Test-WslReady) { return 'ready' }
  $r = Invoke-WslExe -Arguments @('--install', '--no-distribution')
  Write-InstallLog ('wsl --install exit={0} {1}' -f $r.exit, $r.output)
  if ($r.exit -ne 0) { Stop-Install -Code 'E-WSL-01' -Message (Get-Str 'wsl.install_failed') }
  if (Test-WslReady) { return 'ready' }
  return 'reboot-needed'
}

function Register-Resume {
  param([Parameter(Mandatory = $true)][string]$ScriptPath)
  $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
  $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -Resume' -f $ScriptPath)
  $trigger = New-ScheduledTaskTrigger -AtLogOn -User $me
  $principal = New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Highest
  Register-ScheduledTask -TaskName $script:ResumeTaskName -Action $action -Trigger $trigger -Principal $principal -Force | Out-Null
}

function Unregister-Resume {
  Unregister-ScheduledTask -TaskName $script:ResumeTaskName -Confirm:$false -ErrorAction SilentlyContinue
}

function Get-WslLimit {
  # Provisional until VER-040 (D-351): S and M take the ch.17 section 17.2 figures; XS takes half the machine, at most 8 GB.
  param([Parameter(Mandatory = $true)][string]$Tier, [Parameter(Mandatory = $true)][double]$RamGb, [Parameter(Mandatory = $true)][int]$Logical)
  switch ($Tier) {
    'M' { $mem = 64; $cpu = 16 }
    'S' { $mem = 32; $cpu = 8 }
    default { $mem = [int][math]::Min(8, [math]::Floor($RamGb / 2)); $cpu = [int][math]::Max(2, [math]::Floor($Logical / 2)) }
  }
  $cpu = [int][math]::Min($cpu, [math]::Max(1, $Logical))
  return [pscustomobject]@{ memory_gb = $mem; processors = $cpu }
}

function Write-WslConfig {
  # Sets memory, processors and networkingMode=nat in [wsl2] and keeps every other line and section (D-361: mirrored
  # mode puts a seccomp filter on every process in the distro, and gVisor's systrap platform then cannot start - the
  # worker's sandboxes failed on the first real install, 2026-12-09). Drops the hostAddressLoopback line an earlier
  # installer wrote for mirrored mode.
  param([Parameter(Mandatory = $true)][string]$Tier, [Parameter(Mandatory = $true)][double]$RamGb, [Parameter(Mandatory = $true)][int]$Logical, [string]$Path)
  if (-not $Path) { $Path = Join-Path $env:USERPROFILE '.wslconfig' }
  $lim = Get-WslLimit -Tier $Tier -RamGb $RamGb -Logical $Logical
  $want = [ordered]@{
    wsl2 = [ordered]@{ memory = ('{0}GB' -f $lim.memory_gb); processors = [string]$lim.processors; networkingMode = 'nat' }
  }
  $drop = @{ 'experimental.hostAddressLoopback' = $true }
  $lines = @()
  if (Test-Path $Path) { $lines = @(Get-Content $Path) }
  $out = New-Object System.Collections.ArrayList
  $section = ''
  $seen = @{}
  $done = @{}
  $flush = {
    if ($want.Contains($section)) {
      foreach ($k in $want[$section].Keys) { if (-not $done["$section.$k"]) { [void]$out.Add("$k=$($want[$section][$k])"); $done["$section.$k"] = $true } }
    }
  }
  foreach ($line in $lines) {
    $m = [regex]::Match($line, '^\s*\[(.+)\]\s*$')
    if ($m.Success) {
      & $flush
      $section = $m.Groups[1].Value.Trim().ToLower()
      $seen[$section] = $true
      [void]$out.Add($line)
      continue
    }
    $kv = [regex]::Match($line, '^\s*([A-Za-z0-9_.]+)\s*=')
    if ($kv.Success -and $drop[('{0}.{1}' -f $section, $kv.Groups[1].Value)]) { continue }
    if ($want.Contains($section) -and $kv.Success -and $want[$section].Contains($kv.Groups[1].Value)) {
      $k = $kv.Groups[1].Value
      if (-not $done["$section.$k"]) { [void]$out.Add("$k=$($want[$section][$k])"); $done["$section.$k"] = $true }
      continue
    }
    [void]$out.Add($line)
  }
  & $flush
  foreach ($sec in $want.Keys) {
    if ($seen[$sec]) { continue }
    [void]$out.Add("[$sec]")
    foreach ($k in $want[$sec].Keys) { [void]$out.Add("$k=$($want[$sec][$k])") }
  }
  Set-Content -Path $Path -Value $out.ToArray() -Encoding ASCII
}

# ---- step 5: Ubuntu ------------------------------------------------------------------------------------------------

function Get-CurlArgument {
  param([Parameter(Mandatory = $true)][string]$Url, [Parameter(Mandatory = $true)][string]$OutFile)
  return @('-L', '--fail', '--retry', '5', '--retry-delay', '5', '--connect-timeout', '30', '-C', '-', '-o', $OutFile, $Url)
}

function Invoke-CurlDownload {
  # curl.exe ships with Windows 11; -C - resumes a partial file (HTTP Range). Its meter shows size, speed, time left.
  param([Parameter(Mandatory = $true)][string]$Url, [Parameter(Mandatory = $true)][string]$OutFile)
  & curl.exe @(Get-CurlArgument -Url $Url -OutFile $OutFile)
  return $LASTEXITCODE
}

function Get-FileSha256 {
  param([Parameter(Mandatory = $true)][string]$Path)
  return (Get-FileHash -Algorithm SHA256 -Path $Path).Hash.ToLowerInvariant()
}

function Get-UbuntuImage {
  param([Parameter(Mandatory = $true)][string]$Dest, [string]$Url = $script:UbuntuRootfsUrl, [string]$Sha256 = $script:UbuntuRootfsSha256)
  $dir = Split-Path -Parent $Dest
  if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  if ((Test-Path $Dest) -and (Get-FileSha256 $Dest) -eq $Sha256) { Write-Ok (Get-Str 'ubu.have'); return }
  Write-Info (Get-Str 'ubu.downloading')
  $code = Invoke-CurlDownload -Url $Url -OutFile $Dest
  if ($code -is [array]) { $code = $code[-1] }
  if ($code -and [int]$code -ne 0 -and [int]$code -ne 33) {
    # 33 = the server refused the range because the file is already complete; the hash below decides.
    Write-InstallLog ('rootfs curl exit {0}' -f $code) -Level ERROR
    Stop-Install -Code 'E-UBU-01' -Message (Get-Str 'ubu.download_failed')
  }
  $got = Get-FileSha256 $Dest
  if ($got -ne $Sha256) {
    Write-InstallLog ('rootfs sha256 {0} expected {1}' -f $got, $Sha256) -Level ERROR
    Remove-Item -Path $Dest -Force -ErrorAction SilentlyContinue
    Stop-Install -Code 'E-UBU-02' -Message (Get-Str 'ubu.bad_hash')
  }
  Write-Ok (Get-Str 'ubu.verified')
}

function Test-UbuntuSumsPin {
  # The pinned hash must still be what Ubuntu publishes for that release (a cross-check, not the trust anchor).
  try {
    $t = (Invoke-WebRequest -Uri $script:UbuntuSumsUrl -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop).Content
    return ($t -match [regex]::Escape($script:UbuntuRootfsSha256))
  } catch { return $true }
}

function Import-CorBotDistro {
  param([Parameter(Mandatory = $true)][string]$Name, [Parameter(Mandatory = $true)][string]$Dir, [Parameter(Mandatory = $true)][string]$Rootfs)
  Assert-OwnDistroName $Name
  if ((Get-WslDistroName) -contains $Name) { Write-Ok (Get-Str 'ubu.already' $Name); return }
  if (-not (Test-Path $Dir)) { New-Item -ItemType Directory -Path $Dir -Force | Out-Null }
  $r = Invoke-WslExe -Arguments @('--import', $Name, $Dir, $Rootfs, '--version', '2')
  Write-InstallLog ('wsl --import {0} exit={1} {2}' -f $Name, $r.exit, $r.output)
  if ($r.exit -ne 0) { Stop-Install -Code 'E-WSL-03' -Message (Get-Str 'wsl.import_failed') }
  Write-Ok (Get-Str 'ubu.imported' $Name)
}

# ---- src/Distro.ps1 ----
# T-P6-11 inside the CorBot distro: run commands as root and provision the engine from the Ubuntu archive only
# (nodejs 18 for the helper, docker.io + docker-compose-v2 per D-333, zstd for the release images). Nothing comes
# from download.docker.com or Docker Hub.

function Invoke-InDistro {
  param([Parameter(Mandatory = $true)][string]$Name, [Parameter(Mandatory = $true)][string]$Command, [string]$Code = 'E-WSL-04', [switch]$AllowFail)
  Assert-OwnDistroName $Name
  $r = Invoke-WslExe -Arguments @('-d', $Name, '-u', 'root', '--', 'bash', '-lc', $Command)
  if ($r.exit -ne 0 -and -not $AllowFail) {
    $tail = (($r.output -split "`r?`n") | Select-Object -Last 15) -join "`n"
    Write-InstallLog ('in-distro failed ({0}) exit={1}: {2}`n{3}' -f $Code, $r.exit, $Command, $tail) -Level ERROR
    Stop-Install -Code $Code -Message (Get-Str ('err.' + $Code))
  }
  return $r
}

function Test-OutputLine {
  # True when one line of a command's output is exactly $Want (other lines may be warnings).
  param([string]$Output, [Parameter(Mandatory = $true)][string]$Want)
  return [bool](@("$Output" -split "`r?`n" | Where-Object { $_.Trim() -eq $Want }).Count)
}

function Initialize-Distro {
  # $Mirror: the Ubuntu package mirror Select-UbuntuMirror found reachable (D-356).
  param([Parameter(Mandatory = $true)][string]$Name, [Parameter(Mandatory = $true)][string]$Mirror)
  # PID 1 from /proc, not ps: ps prints a terminal warning first under wsl.exe ("screen size is bogus"), and the
  # merged output then never equalled 'systemd' (E-WSL-05 on the first real run, 2026-12-08).
  $pid1 = (Invoke-InDistro -Name $Name -Command 'cat /proc/1/comm' -AllowFail).output
  if (-not (Test-OutputLine $pid1 'systemd')) {
    Invoke-InDistro -Name $Name -Command "printf '[boot]\nsystemd=true\n' > /etc/wsl.conf" | Out-Null
    Invoke-WslExe -Arguments @('--terminate', $Name) | Out-Null
    $pid1 = (Invoke-InDistro -Name $Name -Command 'cat /proc/1/comm' -AllowFail).output
    if (-not (Test-OutputLine $pid1 'systemd')) { Stop-Install -Code 'E-WSL-05' -Message (Get-Str 'err.E-WSL-05') }
  }
  Write-Info (Get-Str 'eng.apt')
  if ($Mirror.TrimEnd('/') -ne 'http://archive.ubuntu.com/ubuntu') {
    # archive and security.ubuntu.com -> the mirror, in the deb822 files and the classic one. No quotes and no `$` in
    # the command: wsl.exe re-joins its arguments inside double quotes, so an outer shell would expand them first
    # (D-348). Idempotent: the pattern no longer matches after the first run.
    $sed = 's#https?://[a-z]+[.]ubuntu[.]com/ubuntu/?#' + $Mirror.TrimEnd('/') + '/#g'
    Write-InstallLog ('apt mirror: {0}' -f $Mirror)
    Invoke-InDistro -Name $Name -Code 'E-APT-01' -Command ('cd / && find /etc/apt -maxdepth 2 -type f -name *.sources -o -maxdepth 2 -type f -name sources.list | xargs -r sed -i -E ' + $sed) | Out-Null
  }
  Invoke-InDistro -Name $Name -Code 'E-APT-01' -Command 'export DEBIAN_FRONTEND=noninteractive; apt-get update -q && apt-get install -y -q nodejs docker.io docker-compose-v2 zstd bzip2 curl ca-certificates' | Out-Null
  Invoke-InDistro -Name $Name -Code 'E-ENG-01' -Command 'systemctl enable --now docker && for i in $(seq 1 60); do docker info >/dev/null 2>&1 && exit 0; sleep 1; done; exit 1' | Out-Null
  $v = @("$((Invoke-InDistro -Name $Name -Command 'node --version').output)" -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^v\d+' })[0]
  $m = [regex]::Match($v, '^v(\d+)\.')
  if (-not $m.Success -or [int]$m.Groups[1].Value -lt 18) { Stop-Install -Code 'E-ENG-02' -Message (Get-Str 'err.E-ENG-02') }
  Write-Ok (Get-Str 'eng.ready' $v)
}

# ---- src/Product.ps1 ----
# T-P6-11 steps 6-8 (spec section 3): activation inside the distro with the Node helper (the machine key never leaves WSL),
# the signed release download with progress, docker load and the release files, the boot task, the panel firewall
# rule, and the wait for /health.

$script:DistroInstallerDir = '/opt/corbot/installer'
$script:DistroLicenseDir = '/var/lib/corbot/license'
$script:DistroReleaseDir = '/var/lib/corbot/release'
$script:BootTaskName = 'CorBot'
# D-358: the panel's port on Windows. 80 unless something already listens there (IIS answered 404 on the first real
# run, hiding the panel behind it); then the first free one of these. Chosen once and kept in the install state.
$script:PanelPortCandidates = @(80, 8080, 8081, 8088, 8888)

function Test-WindowsPortFree {
  param([Parameter(Mandatory = $true)][int]$Port)
  return -not (Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue)
}

function Select-PanelPort {
  param([scriptblock]$IsFree)
  if (-not $IsFree) { $IsFree = { param($p) Test-WindowsPortFree -Port $p } }
  foreach ($p in $script:PanelPortCandidates) {
    if ([bool](& $IsFree $p)) { return $p }
  }
  Stop-Install -Code 'E-RUN-04' -Message (Get-Str 'err.E-RUN-04' ($script:PanelPortCandidates -join ', '))
}

function Get-PanelPort {
  $saved = Get-StateValue -Name 'panel_port' -Default $null
  if ($saved) { return [int]$saved }
  $p = [int](Select-PanelPort)
  Set-StateValue -Name 'panel_port' -Value $p
  if ($p -ne 80) { Write-InstallLog ('port 80 is taken on Windows; the panel uses {0}' -f $p) }
  return $p
}

function Get-PanelHost {
  # The panel address without the scheme: "localhost", or "localhost:8080" when the panel is not on 80. D-361: the
  # panel is opened on the server itself (WSL NAT forwards localhost; the sign-in cookie is Secure, which browsers
  # accept over http only on localhost).
  $p = Get-PanelPort
  if ($p -eq 80) { return 'localhost' }
  return ('localhost:{0}' -f $p)
}

function Get-InstallerDir {
  if ($script:CorbotInstallerDir) { return $script:CorbotInstallerDir }
  return (Join-Path $env:ProgramData 'CorBot\installer')
}

function Get-ErrorText {
  param([Parameter(Mandatory = $true)][string]$Code)
  foreach ($k in @("err.$Code", "lic.$Code", "rel.$Code")) {
    if ($script:CorbotStrings.ContainsKey($k)) { return (Get-Str $k) }
  }
  return (Get-Str 'err.generic' $Code)
}

function Get-EmbeddedFile {
  # build.ps1 inlines distro/*.sh into $script:CorbotEmbedded; from source they are read from the repository.
  param([Parameter(Mandatory = $true)][string]$Name)
  if ($script:CorbotEmbedded -and $script:CorbotEmbedded.ContainsKey($Name)) { return $script:CorbotEmbedded[$Name] }
  return (Get-Content -Path (Join-Path $script:CorbotSourceRoot "distro\$Name") -Raw)
}

function Write-InstallerFile {
  # Writes a file for the distro under C:\ProgramData\CorBot\installer with LF line ends; returns its /mnt path.
  param([Parameter(Mandatory = $true)][string]$Name, [Parameter(Mandatory = $true)][string]$Content)
  $dir = Get-InstallerDir
  if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  $p = Join-Path $dir $Name
  [IO.File]::WriteAllText($p, ($Content -replace "`r`n", "`n"), (New-Object Text.UTF8Encoding($false)))
  return (ConvertTo-WslPath $p)
}

# ---- the helper ----------------------------------------------------------------------------------------------------

function Install-Helper {
  param([Parameter(Mandatory = $true)][string]$Distro, [Parameter(Mandatory = $true)]$Config)
  $dir = Get-InstallerDir
  if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  $local = Join-Path $dir 'corbot-helper.mjs'
  if ($Config.helper_file) { Copy-Item -Path $Config.helper_file -Destination $local -Force }
  else {
    $code = Invoke-CurlDownload -Url $Config.helper_url -OutFile $local
    if ($code -is [array]) { $code = $code[-1] }
    if ($code -and [int]$code -ne 0 -and [int]$code -ne 33) { Stop-Install -Code 'E-HLP-02' -Message (Get-Str 'err.E-HLP-02') }
  }
  if ($Config.helper_sha256 -and (Get-FileSha256 $local) -ne $Config.helper_sha256) {
    Remove-Item $local -Force -ErrorAction SilentlyContinue
    Stop-Install -Code 'E-HLP-01' -Message (Get-Str 'err.E-HLP-01')
  }
  $helperWsl = ConvertTo-WslPath $local
  $rootWsl = Write-InstallerFile -Name 'root.pem' -Content $Config.root_pem
  Invoke-InDistro -Name $Distro -Command ("install -D -m 0755 '{0}' {1}/corbot-helper.mjs && install -m 0644 '{2}' {1}/root.pem" -f $helperWsl, $script:DistroInstallerDir, $rootWsl) | Out-Null
}

function ConvertFrom-HelperLine {
  param([AllowEmptyString()][string]$Line)
  if (-not $Line -or -not $Line.TrimStart().StartsWith('{')) { return $null }
  try { return ($Line | ConvertFrom-Json) } catch { return $null }
}

function Invoke-HelperStream {
  # Runs the helper in the distro and calls OnEvent for every JSON line as it arrives; returns the last event.
  param([Parameter(Mandatory = $true)][string]$Distro, [Parameter(Mandatory = $true)][string[]]$Arguments, [scriptblock]$OnEvent)
  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = 'wsl.exe'
  $quoted = @($Arguments | ForEach-Object { '"' + ($_ -replace '"', '\"') + '"' }) -join ' '
  $psi.Arguments = ('-d {0} -u root -- node {1}/corbot-helper.mjs {2}' -f $Distro, $script:DistroInstallerDir, $quoted)
  $psi.UseShellExecute = $false
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
  $p = [Diagnostics.Process]::Start($psi)
  $last = $null
  while ($null -ne ($line = $p.StandardOutput.ReadLine())) {
    $e = ConvertFrom-HelperLine $line
    if ($null -eq $e) { Write-InstallLog ('helper: {0}' -f $line); continue }
    if ($e.event -ne 'progress') { Write-InstallLog ('helper event {0} {1}' -f $e.event, ($line.Substring(0, [Math]::Min(300, $line.Length)))) }
    $last = $e
    if ($OnEvent) { & $OnEvent $e }
  }
  $err = $p.StandardError.ReadToEnd()
  $p.WaitForExit()
  if ($err) { Write-InstallLog ('helper stderr: {0}' -f $err) -Level WARN }
  if ($null -eq $last) { $last = [pscustomobject]@{ event = 'error'; code = 'E-GEN-02'; reason = "exit $($p.ExitCode)" } }
  return $last
}

function Assert-HelperResult {
  param($Last, [Parameter(Mandatory = $true)][string]$Expect)
  if ($Last -and $Last.event -eq $Expect) { return }
  $code = 'E-GEN-02'
  if ($Last -and $Last.code) { $code = [string]$Last.code }
  Write-InstallLog ('helper failed {0} {1}' -f $code, $Last.reason) -Level ERROR
  Stop-Install -Code $code -Message (Get-ErrorText $code)
}

# ---- step 6: activation --------------------------------------------------------------------------------------------

function Invoke-Activation {
  param([Parameter(Mandatory = $true)][string]$Distro, [Parameter(Mandatory = $true)][string]$Key, [Parameter(Mandatory = $true)][string]$Fingerprint, [Parameter(Mandatory = $true)]$Config)
  $args6 = @('activate', '--server', $Config.server_url, '--key', $Key, '--fingerprint', $Fingerprint, '--hostname', $env:COMPUTERNAME,
    '--data', $script:DistroLicenseDir, '--root-pem-file', "$($script:DistroInstallerDir)/root.pem", '--installer-version', $Config.version)
  $last = Invoke-HelperStream -Distro $Distro -Arguments $args6
  Assert-HelperResult -Last $last -Expect 'activated'
  Write-Ok (Get-Str 'act.ok' $last.customer)
  return $last
}

# ---- step 7: the release -------------------------------------------------------------------------------------------

function Invoke-ReleaseDownload {
  param([Parameter(Mandatory = $true)][string]$Distro, [Parameter(Mandatory = $true)]$Config)
  $activity = Get-Str 'rel.downloading'
  $start = Get-Date
  $onEvent = {
    param($e)
    if ($e.event -eq 'progress') {
      Show-Progress -Activity $activity -Done ([double]$e.all_done) -Total ([double]$e.all_total) -Seconds ((Get-Date) - $start).TotalSeconds
    }
  }
  $last = Invoke-HelperStream -Distro $Distro -Arguments @('download', '--data', $script:DistroLicenseDir, '--root-pem-file', "$($script:DistroInstallerDir)/root.pem", '--installer-version', $Config.version, '--out', $script:DistroReleaseDir) -OnEvent $onEvent
  Show-Progress -Activity $activity -Completed
  Assert-HelperResult -Last $last -Expect 'done'
  Write-Ok (Get-Str 'rel.verified' $last.version)
  return [string]$last.version
}

function Install-Release {
  param([Parameter(Mandatory = $true)][string]$Distro, [Parameter(Mandatory = $true)][string]$Version, [Parameter(Mandatory = $true)]$Config)
  $sh = Write-InstallerFile -Name 'install-release.sh' -Content (Get-EmbeddedFile 'install-release.sh')
  Write-Info (Get-Str 'rel.installing')
  $releaseDir = '{0}/{1}' -f $script:DistroReleaseDir, $Version
  # D-364: the license's company name for the first tenant.yaml, as base64 (any script, no quoting in the shell)
  $company = ([string](Get-StateValue -Name 'customer' -Default '')).Trim()
  if ($company.Length -gt 60) { $company = $company.Substring(0, 60) }
  $company64 = if ($company) { [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($company)) } else { '' }
  $cmd = "bash '{0}' {1} {2} {3} {4} {5}" -f $sh, $releaseDir, $script:DistroLicenseDir, $Config.server_url, (Get-PanelPort), (Get-PanelHost)
  if ($company64) { $cmd += " '$company64'" }
  Invoke-InDistro -Name $Distro -Code 'E-REL-06' -Command $cmd | Out-Null
  Write-Ok (Get-Str 'rel.installed' $Version)
}

# ---- step 8: boot, firewall, health --------------------------------------------------------------------------------

function Register-BootTask {
  # WSL distros belong to the user who imported them, so the task runs as that user with S4U (no stored password,
  # runs whether or not anyone signs in) - not as SYSTEM, which cannot see the distro (D-353, VER-043).
  param([Parameter(Mandatory = $true)][string]$Distro)
  $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
  $action = New-ScheduledTaskAction -Execute 'wsl.exe' -Argument ('-d {0} -u root -- bash -lc "systemctl start corbot.service; exec sleep infinity"' -f $Distro)
  $trigger = New-ScheduledTaskTrigger -AtStartup
  $principal = New-ScheduledTaskPrincipal -UserId $me -LogonType S4U -RunLevel Highest
  $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
  Register-ScheduledTask -TaskName $script:BootTaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
  # Start it now as well: WSL stops an idle distro within seconds, so without this CorBot stopped right after the
  # install and stayed down until the next reboot (first real run, 2026-12-08).
  Start-ScheduledTask -TaskName $script:BootTaskName
}

function Remove-PanelFirewallRule {
  # D-361: the panel is opened on the server only, so no inbound rule; removes the ones an earlier (mirrored) install
  # added. Also run by "corbot uninstall".
  Remove-NetFirewallRule -Name 'CorBot-Panel' -ErrorAction SilentlyContinue
  if (Get-Command Remove-NetFirewallHyperVRule -ErrorAction SilentlyContinue) {
    Remove-NetFirewallHyperVRule -Name 'CorBot-Panel' -ErrorAction SilentlyContinue
  }
}

function Test-HttpOk {
  param([Parameter(Mandatory = $true)][string]$Url)
  try {
    $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop
    return ([int]$r.StatusCode -eq 200)
  } catch { return $false }
}

function Wait-Health {
  param([int]$TimeoutSec = 300, [string]$Url = ('http://localhost:{0}/health' -f (Get-PanelPort)))
  $script:HealthUrl = $Url
  $ok = Wait-Until -Message (Get-Str 'run.waiting') -TimeoutSec $TimeoutSec -Condition { Test-HttpOk -Url $script:HealthUrl }
  if (-not $ok) { Stop-Install -Code 'E-RUN-01' -Message (Get-Str 'err.E-RUN-01') }
  Write-Ok (Get-Str 'run.healthy')
}

function Start-CorbotStack {
  param([Parameter(Mandatory = $true)][string]$Distro)
  Write-Info (Get-Str 'run.starting')
  Invoke-InDistro -Name $Distro -Code 'E-RUN-02' -Command 'systemctl restart corbot.service' | Out-Null
}

# ---- src/Setup.ps1 ----
# T-P6-11 step 9 (spec section 3, "corbot setup"): the admin bot token (hidden input, checked with getMe, proxy when Telegram
# is blocked, D-319) and the model endpoint (key stored, worker restarted so it runs the D-318/D-336 qualification).
# Secrets go to the app's own secrets CLI (apps/main/src/cli.ts) on stdin: never argv, never a file, never the log.
# D-359 (OQ-107): the token is followed by "cli.js bot primary" (id and username from getMe here) and a server restart;
# the first admin gets a one-time code from "cli.js admin first", shown on the screen only. Registering the model
# endpoint: D-362, the provider list (Invoke-SetupModel).

$script:PrimaryBotSecret = 'telegram.bot.primary.token'
$script:AppCli = 'cd /opt/corbot/deploy && docker compose exec -T ours-server node dist/cli.js'

function ConvertTo-StdinByte {
  # UTF-8 with no byte order mark: StandardInput.Write in Windows PowerShell 5.1 puts a BOM in front, which became part
  # of the stored Telegram token on the first real install (Telegram then refused it).
  param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text)
  return , ([Text.UTF8Encoding]::new($false).GetBytes($Text))
}

function Invoke-InDistroStdin {
  # Like Invoke-InDistro, but writes InputText to the command's stdin (for secrets). Returns @{ exit; output }.
  param([Parameter(Mandatory = $true)][string]$Name, [Parameter(Mandatory = $true)][string]$Command, [Parameter(Mandatory = $true)][string]$InputText)
  Assert-OwnDistroName $Name
  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = 'wsl.exe'
  $psi.Arguments = ('-d {0} -u root -- bash -lc "{1}"' -f $Name, ($Command -replace '"', '\"'))
  $psi.UseShellExecute = $false
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  # .NET Framework opens the child's stdin with [Console]::InputEncoding and writes its BOM at once (AutoFlush), before
  # anything of ours: start the process under UTF-8 with no BOM, then put the console back.
  $oldIn = [Console]::InputEncoding
  try {
    [Console]::InputEncoding = [Text.UTF8Encoding]::new($false)
    $p = [Diagnostics.Process]::Start($psi)
  } finally {
    [Console]::InputEncoding = $oldIn
  }
  $bytes = ConvertTo-StdinByte -Text $InputText
  $p.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
  $p.StandardInput.BaseStream.Flush()
  $p.StandardInput.Close()
  $out = $p.StandardOutput.ReadToEnd() + $p.StandardError.ReadToEnd()
  $p.WaitForExit()
  return [pscustomobject]@{ exit = $p.ExitCode; output = $out.Trim() }
}

function Set-AppSecret {
  param([Parameter(Mandatory = $true)][string]$Distro, [Parameter(Mandatory = $true)][string]$Name, [Parameter(Mandatory = $true)][string]$Value)
  $cmd = '{0} secret set {1}' -f $script:AppCli, $Name
  $r = Invoke-InDistroStdin -Name $Distro -Command $cmd -InputText $Value
  Write-InstallLog ('secret set {0} exit={1} {2}' -f $Name, $r.exit, $r.output)
  if ($r.exit -ne 0) { Stop-Install -Code 'E-SET-01' -Message (Get-Str 'err.E-SET-01') }
}

function Test-TelegramToken {
  # getMe from Windows. Returns @{ ok; id; username; reason = 'invalid' | 'unreachable' }.
  param([Parameter(Mandatory = $true)][string]$Token, [string]$Proxy)
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  $p = @{ Uri = "https://api.telegram.org/bot$Token/getMe"; TimeoutSec = 20; ErrorAction = 'Stop' }
  if ($Proxy) { $p.Proxy = $Proxy }
  try {
    $r = Invoke-RestMethod @p
    if ($r.ok) { return [pscustomobject]@{ ok = $true; id = [long]$r.result.id; username = [string]$r.result.username; reason = $null } }
    return [pscustomobject]@{ ok = $false; username = $null; reason = 'invalid' }
  } catch {
    $ex = $_.Exception
    if ($ex -is [System.Net.WebException] -and $ex.Status -eq [System.Net.WebExceptionStatus]::ProtocolError) {
      return [pscustomobject]@{ ok = $false; username = $null; reason = 'invalid' }
    }
    return [pscustomobject]@{ ok = $false; username = $null; reason = 'unreachable' }
  }
}

function Register-PrimaryBot {
  # D-359: the bot row (id and username are not secret), then a server restart so the gateway reads the bot registry.
  param([Parameter(Mandatory = $true)][string]$Distro, [Parameter(Mandatory = $true)][long]$Id, [Parameter(Mandatory = $true)][string]$Username)
  if ($Username -notmatch '^[A-Za-z][A-Za-z0-9_]{3,31}$') { Stop-Install -Code 'E-SET-01' -Message (Get-Str 'err.E-SET-01') }
  $r = Invoke-InDistro -Name $Distro -Code 'E-SET-01' -Command ('{0} bot primary --telegram-id {1} --username {2}' -f $script:AppCli, $Id, $Username)
  Write-InstallLog ('bot primary @{0}: {1}' -f $Username, $r.output)
  Invoke-InDistro -Name $Distro -Code 'E-SET-01' -Command 'cd /opt/corbot/deploy && docker compose restart ours-server' | Out-Null
  Set-StateValue -Name 'bot_username' -Value $Username
}

function Invoke-SetupAdmin {
  # D-359: a one-time code for the first admin (8 characters, 72 hours, once). On the screen only: not in the log.
  param([Parameter(Mandatory = $true)][string]$Distro)
  $bot = [string](Get-StateValue -Name 'bot_username' -Default '')
  if (-not $bot) { Write-Info (Get-Str 'set.admin_needs_bot'); return }
  $r = Invoke-InDistro -Name $Distro -AllowFail -Command ('{0} admin first' -f $script:AppCli)
  if ($r.exit -eq 3) { Write-InstallLog 'admin first: an admin is already linked'; Write-Info (Get-Str 'set.admin_exists'); return }
  $line = @("$($r.output)" -split "`r?`n" | Where-Object { $_ -match '^\{"code":' }) | Select-Object -Last 1
  if ($r.exit -ne 0 -or -not $line) {
    Write-InstallLog ('admin first failed exit={0}' -f $r.exit) -Level ERROR
    Stop-Install -Code 'E-SET-01' -Message (Get-Str 'err.E-SET-01')
  }
  $c = $line | ConvertFrom-Json
  Write-InstallLog 'admin first: one-time code issued (not logged)'
  Write-Host ''
  Write-Ok (Get-Str 'set.admin_code' $c.code)
  Write-Info (Get-Str 'set.admin_send' $bot)
  Write-Info (Get-Str 'set.admin_then')
}

function Invoke-SetupTelegram {
  param([Parameter(Mandatory = $true)][string]$Distro)
  Write-Info (Get-Str 'set.tg_intro')
  for ($try = 1; $try -le 3; $try++) {
    $token = ConvertFrom-SecureToPlain (Read-Secret -Prompt (Get-Str 'set.tg_ask'))
    if (-not $token) { Write-Info (Get-Str 'set.skipped'); return }
    $proxy = Get-StateValue -Name 'telegram_proxy' -Default ''
    $r = Test-TelegramToken -Token $token -Proxy $proxy
    if (-not $r.ok -and $r.reason -eq 'unreachable') {
      Write-Warn (Get-Str 'set.tg_blocked')
      $proxy = Read-Text -Prompt (Get-Str 'set.tg_proxy_ask')
      if ($proxy) { $r = Test-TelegramToken -Token $token -Proxy $proxy }
    }
    if ($r.ok) {
      Set-AppSecret -Distro $Distro -Name $script:PrimaryBotSecret -Value $token
      if ($proxy) { Set-StateValue -Name 'telegram_proxy' -Value $proxy }
      Register-PrimaryBot -Distro $Distro -Id $r.id -Username $r.username
      Write-Ok (Get-Str 'set.tg_ok' $r.username)
      return
    }
    if ($r.reason -eq 'invalid') { Write-Fail -Message (Get-Str 'set.tg_invalid') -Code 'E-SET-02' }
    else { Write-Fail -Message (Get-Str 'set.tg_unreachable') -Code 'E-SET-03' }
    if (-not (Read-YesNo -Prompt (Get-Str 'set.try_again') -Default $true)) { Write-Info (Get-Str 'set.later'); return }
  }
}

function Get-AppJson {
  # The last JSON line of an app command (docker compose may print warnings first).
  param([Parameter(Mandatory = $true)][string]$Distro, [Parameter(Mandatory = $true)][string]$Arguments)
  $r = Invoke-InDistro -Name $Distro -Code 'E-SET-04' -Command ('{0} {1}' -f $script:AppCli, $Arguments)
  $line = @("$($r.output)" -split "`r?`n" | Where-Object { $_ -match '^\s*[\[{]' }) | Select-Object -Last 1
  if (-not $line) { Stop-Install -Code 'E-SET-04' -Message (Get-Str 'err.E-SET-04') }
  # Windows PowerShell 5.1 gives a JSON array back as one object: return its items (the caller wraps them in @())
  $parsed = $line | ConvertFrom-Json
  return @($parsed)
}

function Assert-ModelId {
  # A model name goes into a bash command in single quotes: letters, digits and . _ : / @ - only.
  param([Parameter(Mandatory = $true)][string]$Id)
  if ($Id -notmatch '^[A-Za-z0-9][A-Za-z0-9._:/@-]{0,127}$') { throw "not a model name: $Id" }
}

function Select-ModelId {
  # A number from the list, or a name typed as is. Empty returns $Default.
  param([string[]]$Ids, [Parameter(Mandatory = $true)][string]$Prompt, [string]$Default)
  while ($true) {
    $a = Read-Text -Prompt $Prompt -Required:(-not $Default)
    if (-not $a) { return $Default }
    $n = 0
    if ([int]::TryParse($a, [ref]$n) -and $n -ge 1 -and $n -le $Ids.Count) { return $Ids[$n - 1] }
    try { Assert-ModelId $a; return $a } catch { Write-Warn (Get-Str 'set.model_bad_name') }
  }
}

function Select-Embedding {
  # D-409 (T-P6-32): the embedding model, for search by meaning (documents, memory, terms). (1) the local embed service
  # (bge-m3, about 3 GB of memory and disk; no text leaves the machine); (2) a cloud provider's embeddings (internal text
  # goes to it; confidential text stays keyword-only); (3) none: keyword search only. Returns the render argument.
  param([Parameter(Mandatory = $true)][string]$Distro, [string]$ChatProvider, [string]$ChatKey)
  Write-Info (Get-Str 'set.embed_intro')
  Write-Info (' 1) {0}' -f (Get-Str 'set.embed_local'))
  Write-Info (' 2) {0}' -f (Get-Str 'set.embed_cloud'))
  Write-Info (' 3) {0}' -f (Get-Str 'set.embed_none'))
  $pick = Read-Choice -Prompt (Get-Str 'dsk.choose') -Default '1' -Choices @('1', '2', '3')
  if ($pick -eq '1') { return 'local' }
  if ($pick -ne '2') { return 'none' }
  $cloud = @(@(Get-AppJson -Distro $Distro -Arguments 'model embeddings') | Where-Object { $_.location -eq 'api' })
  for ($i = 0; $i -lt $cloud.Count; $i++) { Write-Info ('{0,2}) {1}' -f ($i + 1), $cloud[$i].label) }
  $n = Read-Choice -Prompt (Get-Str 'dsk.choose') -Default '1' -Choices @(1..$cloud.Count | ForEach-Object { "$_" })
  $e = $cloud[[int]$n - 1]
  if ($e.id -eq $ChatProvider -and $ChatKey) { return [string]$e.id } # the chat model's key serves its embeddings too
  $key = ConvertFrom-SecureToPlain (Read-Secret -Prompt (Get-Str 'set.model_key' $e.label))
  if (-not $key) { Write-Info (Get-Str 'set.embed_skipped'); return 'none' }
  Set-AppSecret -Distro $Distro -Name ('model.{0}.api_key' -f $e.id) -Value $key
  return [string]$e.id
}

function Invoke-SetupModel {
  # D-362: the provider list (Hermes-style). A cloud provider: its key, then its models from the catalog with prices.
  # A server on the company network: its address, then the models it lists itself. The app renders models.yaml; it is
  # kept in /var/lib/corbot/config (install-release.sh puts it back after every update) and copied to /opt/corbot/config.
  param([Parameter(Mandatory = $true)][string]$Distro)
  Write-Info (Get-Str 'set.model_intro')
  $providers = @(Get-AppJson -Distro $Distro -Arguments 'model providers')
  for ($i = 0; $i -lt $providers.Count; $i++) { Write-Info ('{0,2}) {1}' -f ($i + 1), $providers[$i].label) }
  $pick = Read-Choice -Prompt (Get-Str 'dsk.choose') -Default '1' -Choices @(1..$providers.Count | ForEach-Object { "$_" })
  $p = $providers[[int]$pick - 1]
  $url = ''
  if ($p.location -eq 'local') {
    $url = Read-Text -Prompt (Get-Str 'set.model_url' $p.label $p.url_hint) -Required
    if ($url -notmatch '^https?://[A-Za-z0-9.:/_-]+$') { Write-Fail -Message (Get-Str 'set.model_bad_url') -Code 'E-SET-04'; return }
    $url = $url.TrimEnd('/')
  }
  $key = ''
  if ($p.key -ne 'none') {
    $key = ConvertFrom-SecureToPlain (Read-Secret -Prompt (Get-Str 'set.model_key' $p.label))
    if (-not $key -and $p.key -eq 'required') { Write-Info (Get-Str 'set.skipped'); return }
  }
  if ($p.location -eq 'api') {
    $models = @(Get-AppJson -Distro $Distro -Arguments ('model models --provider {0}' -f $p.id))
    Write-Info (Get-Str 'set.model_list' $p.label)
    for ($i = 0; $i -lt $models.Count; $i++) {
      Write-Info ('{0,3}) {1}   {2} / {3}' -f ($i + 1), $models[$i].id, $models[$i].input_per_mtok_usd, $models[$i].output_per_mtok_usd)
    }
    $ids = @($models | ForEach-Object { [string]$_.id })
  } else {
    $r = Invoke-InDistro -Name $Distro -AllowFail -Command ("curl -fsS --max-time 10 '{0}/models'" -f $url)
    $ids = @()
    try { $ids = @((("$($r.output)" | ConvertFrom-Json).data) | ForEach-Object { [string]$_.id } | Where-Object { $_ }) } catch { $ids = @() }
    if ($r.exit -ne 0 -or -not $ids.Count) { Write-Warn (Get-Str 'set.model_no_list' $url) }
    else {
      Write-Info (Get-Str 'set.model_list' $p.label)
      for ($i = 0; $i -lt $ids.Count; $i++) { Write-Info ('{0,3}) {1}' -f ($i + 1), $ids[$i]) }
    }
  }
  $standard = Select-ModelId -Ids $ids -Prompt (Get-Str 'set.model_pick')
  $strong = Select-ModelId -Ids $ids -Prompt (Get-Str 'set.model_strong') -Default $standard
  if ($key) { Set-AppSecret -Distro $Distro -Name ('model.{0}.api_key' -f $p.id) -Value $key }
  $render = "{0} model render --provider {1} --standard '{2}' --strong '{3}'" -f $script:AppCli, $p.id, $standard, $strong
  if ($url) { $render += " --base-url '$url'" }
  if ($key -and $p.key -eq 'optional') { $render += ' --with-key' }
  $embedding = Select-Embedding -Distro $Distro -ChatProvider $p.id -ChatKey $key
  $render += " --embedding $embedding"
  $kept = '/var/lib/corbot/config/models.yaml'
  Invoke-InDistro -Name $Distro -Code 'E-SET-04' -Command ('mkdir -p /var/lib/corbot/config && {0} > {1}.new && mv {1}.new {1} && cp {1} /opt/corbot/config/models.yaml' -f $render, $kept) | Out-Null
  Set-StateValue -Name 'model_provider' -Value $p.id
  Set-StateValue -Name 'embedding' -Value $embedding
  # D-409: the embed service runs under its compose profile; the profile is kept for updates (install-release.sh)
  $extra = '/var/lib/corbot/config/compose-profiles.extra'
  if ($embedding -eq 'local') {
    Invoke-InDistro -Name $Distro -Code 'E-SET-04' -Command ("echo embed > $extra && cd /opt/corbot/deploy && (grep -q '^COMPOSE_PROFILES=.*embed' .env || sed -i 's/^COMPOSE_PROFILES=.*/&,embed/' .env) && docker compose up -d embed") | Out-Null
    Write-Info (Get-Str 'set.embed_started')
  } else {
    Invoke-InDistro -Name $Distro -AllowFail -Command ("rm -f $extra && cd /opt/corbot/deploy && sed -i 's/,embed//' .env && docker compose stop embed") | Out-Null
  }
  Write-InstallLog ('model provider {0}: {1} / {2} {3}' -f $p.id, $standard, $strong, $url)
  Invoke-InDistro -Name $Distro -Code 'E-SET-04' -Command 'cd /opt/corbot/deploy && docker compose restart ours-worker ours-admin' | Out-Null
  Write-Ok (Get-Str 'set.model_saved')
  Write-Info (Get-Str 'set.model_pending')
}

function Invoke-StepSetup {
  param([Parameter(Mandatory = $true)][string]$Distro, [ValidateSet('all', 'admin', 'telegram', 'model')][string]$Part = 'all')
  # the bot first: the admin's code is sent to it (D-359)
  if ($Part -eq 'all' -or $Part -eq 'telegram') { Invoke-SetupTelegram -Distro $Distro }
  if ($Part -eq 'all' -or $Part -eq 'admin') { Invoke-SetupAdmin -Distro $Distro }
  if ($Part -eq 'all' -or $Part -eq 'model') { Invoke-SetupModel -Distro $Distro }
}

# ---- src/Cli.ps1 ----
# T-P6-11 the corbot command (spec section 4): C:\Program Files\CorBot\corbot.cmd runs this same script with arguments.
#   corbot status | setup [admin|telegram|model] | update | logs [service] | license [renew] | doctor | backup |
#          restore | uninstall [--delete-data]

$script:CommandDir = Join-Path $env:ProgramFiles 'CorBot'

function Get-CorbotDistro { return [string](Get-StateValue -Name 'distro' -Default 'CorBot') }

function Show-CorbotHelp {
  foreach ($k in 'cli.help1', 'cli.help2', 'cli.help3', 'cli.help4', 'cli.help5', 'cli.help6', 'cli.help7', 'cli.help8', 'cli.help11', 'cli.help12', 'cli.help10', 'cli.help13', 'cli.help9') { Write-Host (Get-Str $k) }
}

function Get-InstalledVersion {
  param([Parameter(Mandatory = $true)][string]$Distro)
  return ("$((Invoke-InDistro -Name $Distro -Command 'cat /var/lib/corbot/current-version 2>/dev/null || true' -AllowFail).output)").Trim()
}

function Get-PreviousVersion {
  param([Parameter(Mandatory = $true)][string]$Distro)
  return ("$((Invoke-InDistro -Name $Distro -Command 'cat /var/lib/corbot/previous-version 2>/dev/null || true' -AllowFail).output)").Trim()
}

function Show-CorbotStatus {
  param([Parameter(Mandatory = $true)][string]$Distro)
  Write-Host (Get-Str 'cli.version' (Get-InstalledVersion -Distro $Distro))
  $lease = 'node -e "const f=require(''fs'');const d=JSON.parse(f.readFileSync(''/var/lib/corbot/license/corbot.lease'',''utf8''));const p=JSON.parse(Buffer.from(d.payload,''base64url''));console.log(''lease until ''+p.lease_until)" 2>/dev/null || echo lease unknown'
  Write-Host (Invoke-InDistro -Name $Distro -Command $lease -AllowFail).output
  Write-Host (Invoke-InDistro -Name $Distro -Command 'cd /opt/corbot/deploy && docker compose ps --format "{{.Service}}: {{.State}} {{.Health}}"' -AllowFail).output
  Write-Host (Invoke-InDistro -Name $Distro -Command 'df -h /var/lib | tail -1' -AllowFail).output
}

function Show-CorbotLog {
  param([Parameter(Mandatory = $true)][string]$Distro, [string]$Service)
  $cmd = 'cd /opt/corbot/deploy && docker compose logs --tail 200'
  if ($Service) { $cmd = "$cmd $Service" }
  Write-Host (Protect-LogText (Invoke-InDistro -Name $Distro -Command $cmd -AllowFail).output)
}

function Show-CorbotLicense {
  param([Parameter(Mandatory = $true)][string]$Distro, [string]$Action)
  if ($Action -eq 'renew') {
    $last = Invoke-HelperStream -Distro $Distro -Arguments @('renew', '--data', $script:DistroLicenseDir)
    Assert-HelperResult -Last $last -Expect 'renewed'
    Write-Ok (Get-Str 'cli.renewed')
    return
  }
  Show-CorbotStatus -Distro $Distro
}

function Invoke-CorbotBackup {
  # D-377: a database snapshot on the data drive (inside the distro disk) by corbot-backup.sh, which a timer also runs
  # daily (14 kept). Destinations off this disk (D-322) wait on OQ-108.
  param([Parameter(Mandatory = $true)][string]$Distro, [string]$Label = 'manual')
  if ($Label -notmatch '^[a-z0-9][a-z0-9.-]{0,40}$') { throw "bad backup label $Label" }
  $r = Invoke-InDistro -Name $Distro -Code 'E-UPD-02' -Command ('/opt/corbot/bin/corbot-backup.sh {0}' -f $Label)
  $file = @("$($r.output)" -split "`r?`n" | Where-Object { $_ -match '\.sql\.gz$' } | Select-Object -Last 1)
  Write-Ok (Get-Str 'cli.backup_ok' ($file -join ''))
}

function Get-CorbotSnapshots {
  # The snapshots, newest first: @{ name; size }
  param([Parameter(Mandatory = $true)][string]$Distro)
  $r = Invoke-InDistro -Name $Distro -Code 'E-UPD-02' -Command '/opt/corbot/bin/corbot-restore.sh list'
  return @("$($r.output)" -split "`r?`n" | Where-Object { $_ -match '^\S+\.sql\.gz \d+$' } | ForEach-Object {
      $p = $_ -split ' '
      [pscustomobject]@{ name = $p[0]; size = [long]$p[1] }
    })
}

function Invoke-CorbotRestore {
  # D-377: corbot restore            the snapshots, newest first
  #        corbot restore <name>     put the database back from one (typed confirmation; a pre-restore snapshot first)
  param([Parameter(Mandatory = $true)][string]$Distro, [string]$Name = '')
  $all = @(Get-CorbotSnapshots -Distro $Distro)
  if (-not $Name) {
    if ($all.Count -eq 0) { Write-Info (Get-Str 'cli.restore_none'); return }
    Write-Info (Get-Str 'cli.restore_list')
    foreach ($s in $all) { Write-Host ('      {0}  ({1:N1} MB)' -f $s.name, ($s.size / 1MB)) }
    Write-Info (Get-Str 'cli.restore_how')
    return
  }
  if (-not ($all | Where-Object { $_.name -ceq $Name })) { Write-Warn (Get-Str 'cli.restore_unknown' $Name); return }
  Write-Warn (Get-Str 'cli.restore_warn' $Name)
  $typed = Read-Text -Prompt (Get-Str 'cli.restore_type')
  if ($typed -cne 'RESTORE') { Write-Info (Get-Str 'cli.restore_cancelled'); return }
  Invoke-InDistro -Name $Distro -Code 'E-RST-01' -Command ('/opt/corbot/bin/corbot-restore.sh {0}' -f $Name) | Out-Null
  Wait-Health
  Write-Ok (Get-Str 'cli.restore_ok' $Name)
}

function ConvertTo-DistroFolder {
  # D-470: a Windows folder on a drive (E:\CorBotBackup) as the distro sees it (/mnt/e/CorBotBackup); a distro path stays.
  param([Parameter(Mandatory = $true)][string]$Path)
  $p = $Path.Trim()
  if ($p -match '^([A-Za-z]):[\\/](.*)$') { $p = '/mnt/{0}/{1}' -f $Matches[1].ToLowerInvariant(), ($Matches[2] -replace '\\', '/') }
  $p = $p.TrimEnd('/')
  if ($p -notmatch '^/[A-Za-z0-9._/-]+$') { throw (Get-Str 'cli.target_bad_path' $Path) }
  return $p
}

function ConvertTo-SmbShare {
  # D-470: \\server\share\folder as //server/share/folder
  param([Parameter(Mandatory = $true)][string]$Path)
  $p = ($Path.Trim() -replace '\\', '/').TrimEnd('/')
  if ($p -notmatch '^//[A-Za-z0-9.-]+/[A-Za-z0-9._$-]+(/[A-Za-z0-9._-]+)*$') { throw (Get-Str 'cli.target_bad_share' $Path) }
  return $p
}

function Read-NewPassword {
  # Asks twice, hidden; returns the text once both agree and it is long enough. Never printed or logged.
  param([Parameter(Mandatory = $true)][string]$Prompt)
  $a = ConvertFrom-SecureToPlain -Secure (Read-Secret -Prompt $Prompt)
  $b = ConvertFrom-SecureToPlain -Secure (Read-Secret -Prompt (Get-Str 'cli.target_again'))
  if ($a -cne $b) { throw (Get-Str 'cli.target_mismatch') }
  if ($a.Length -lt 8) { throw (Get-Str 'cli.target_short') }
  return $a
}

function Get-FreeDriveLetter {
  # The first drive letter from Z down that nothing uses.
  $used = @(Get-PSDrive -PSProvider FileSystem | ForEach-Object { $_.Name })
  foreach ($l in 'Z', 'Y', 'X', 'W', 'V', 'U') { if ($used -notcontains $l) { return $l } }
  Stop-Install -Code 'E-BKP-01' -Message (Get-Str 'err.E-BKP-01')
}

function Connect-WindowsShare {
  # D-476: maps \\server\share on a free drive letter (persistent: Windows keeps the credentials, not CorBot) and returns
  # the folder as the distro sees it (/mnt/<letter>[/folder]), created if missing.
  param([Parameter(Mandatory = $true)][string]$Distro, [Parameter(Mandatory = $true)][string]$Share,
    [Parameter(Mandatory = $true)][string]$User, [Parameter(Mandatory = $true)][Security.SecureString]$Password)
  $parts = $Share.TrimStart('/').Split('/')
  $root = '\\{0}\{1}' -f $parts[0], $parts[1]
  $sub = ''
  if ($parts.Count -gt 2) { $sub = '/' + (($parts | Select-Object -Skip 2) -join '/') }
  $letter = Get-FreeDriveLetter
  try {
    New-SmbMapping -LocalPath ('{0}:' -f $letter) -RemotePath $root -UserName $User -Password (ConvertFrom-SecureToPlain -Secure $Password) -Persistent $true -ErrorAction Stop | Out-Null
  } catch {
    Write-InstallLog ('smb mapping failed: {0}' -f $_.Exception.Message) -Level ERROR
    Stop-Install -Code 'E-BKP-01' -Message (Get-Str 'err.E-BKP-01')
  }
  $mnt = '/mnt/{0}' -f $letter.ToLowerInvariant()
  $folder = '{0}{1}' -f $mnt, $sub
  # a drive mapped after the distro started may not be mounted in it yet
  Invoke-InDistro -Name $Distro -Code 'E-BKP-01' -Command ('mountpoint -q {0} || {{ mkdir -p {0} && mount -t drvfs {1}: {0}; }}; mkdir -p {2}' -f $mnt, $letter.ToUpperInvariant(), $folder) | Out-Null
  return $folder
}

function Invoke-CorbotBackupTarget {
  # D-423 (OQ-108), D-470: where the daily backup also goes, off this machine's data disk. One command:
  #   corbot backup target show | test | clear
  #   corbot backup target set disk <folder on an external disk>      e.g. E:\CorBotBackup
  #   corbot backup target set smb <\\server\share[\folder]>
  # The passwords are asked hidden and travel on stdin to corbot-backup-target.sh, which keeps them in files only root
  # reads: never on a command line, in the log or in the screen output.
  param([Parameter(Mandatory = $true)][string]$Distro, [string[]]$Argv = @())
  $sh = '/opt/corbot/bin/corbot-backup-target.sh'
  $sub = ''
  if ($Argv.Count -gt 0) { $sub = $Argv[0] }
  if (@('show', 'test', 'clear') -contains $sub) {
    $r = Invoke-InDistro -Name $Distro -Code 'E-BKP-01' -Command ('{0} {1}' -f $sh, $sub)
    Write-Host $r.output
    return
  }
  if ($sub -ne 'set' -or $Argv.Count -lt 2) { Write-Info (Get-Str 'cli.target_usage'); return }
  $kind = $Argv[1]
  if ($kind -eq 's3' -or $kind -eq 'sftp') { Write-Warn (Get-Str 'cli.target_not_built' $kind); return }
  if (@('disk', 'smb') -notcontains $kind -or $Argv.Count -lt 3) { Write-Info (Get-Str 'cli.target_usage'); return }
  if ($kind -eq 'disk') { $where = ConvertTo-DistroFolder -Path $Argv[2] } else { $where = ConvertTo-SmbShare -Path $Argv[2] }
  $pw = Read-NewPassword -Prompt (Get-Str 'cli.target_password')
  $payload = "$pw`n"
  if ($kind -eq 'smb') {
    $user = Read-Text -Prompt (Get-Str 'cli.target_smb_user')
    $spwSecure = Read-Secret -Prompt (Get-Str 'cli.target_smb_password')
    $spw = ConvertFrom-SecureToPlain -Secure $spwSecure
    $payload = "$pw`n$user`n$spw`n"
  }
  if ($kind -eq 'smb') {
    # D-476: the WSL kernel builds CIFS as a module that may be missing. Then Windows opens the share (a mapped drive
    # that Windows keeps, with its own stored credentials) and the distro sees it as a disk; the share password never
    # reaches the distro and a disk target is set on that drive.
    $probe = Invoke-InDistro -Name $Distro -Command ('{0} cifs-check' -f $sh) -AllowFail
    if ($probe.exit -eq 9) {
      $where = Connect-WindowsShare -Distro $Distro -Share $where -User $user -Password $spwSecure
      $kind = 'disk'
      $payload = "$pw`n"
      Write-Info (Get-Str 'cli.target_via_windows')
    }
  }
  $r = Invoke-InDistroStdin -Name $Distro -Command ('{0} set {1} {2}' -f $sh, $kind, $where) -InputText $payload
  if ($r.exit -ne 0) {
    $code = 'E-BKP-01'
    if ($r.exit -eq 5) { $code = 'E-BKP-02' }
    Stop-Install -Code $code -Message (Get-Str "err.$code")
  }
  Write-Ok (Get-Str 'cli.target_ok' $where)
  Write-Warn (Get-Str 'cli.target_keep_password')
}

function Invoke-CorbotRestoreFromTarget {
  # D-472: corbot restore from-target list            the runs on the backup target, newest first
  #        corbot restore from-target <latest|run>    the database, the employees' files, the config and the keys,
  #                                                   read back from the target (typed confirmation)
  param([Parameter(Mandatory = $true)][string]$Distro, [Parameter(Mandatory = $true)][string]$Run)
  $sh = '/opt/corbot/bin/corbot-restore.sh'
  if ($Run -eq 'list') {
    $r = Invoke-InDistro -Name $Distro -Code 'E-RST-02' -Command ('{0} from-target list' -f $sh)
    $runs = @("$($r.output)" -split "`r?`n" | Where-Object { $_ -match '^[0-9]{8}T[0-9]{6}Z$' })
    if ($runs.Count -eq 0) { Write-Info (Get-Str 'cli.target_no_runs'); return }
    Write-Info (Get-Str 'cli.target_runs')
    foreach ($x in $runs) { Write-Host ('      {0}' -f $x) }
    Write-Info (Get-Str 'cli.target_runs_how')
    return
  }
  Write-Warn (Get-Str 'cli.target_restore_warn' $Run)
  $typed = Read-Text -Prompt (Get-Str 'cli.restore_type')
  if ($typed -cne 'RESTORE') { Write-Info (Get-Str 'cli.restore_cancelled'); return }
  Invoke-InDistro -Name $Distro -Code 'E-RST-01' -Command ('{0} from-target {1}' -f $sh, $Run) | Out-Null
  Wait-Health
  Write-Ok (Get-Str 'cli.restore_ok' $Run)
}

function Invoke-CorbotUpdate {
  $distro = Get-CorbotDistro
  $cfg = Get-InstallConfig
  Install-Helper -Distro $distro -Config $cfg
  $links = Invoke-HelperStream -Distro $distro -Arguments @('links', '--data', $script:DistroLicenseDir)
  Assert-HelperResult -Last $links -Expect 'links'
  $current = Get-InstalledVersion -Distro $distro
  if ([string]$links.version -eq $current) { Write-Ok (Get-Str 'cli.up_to_date' $current); return }
  Write-Info (Get-Str 'cli.updating' $current $links.version)
  $new = Invoke-ReleaseDownload -Distro $distro -Config $cfg
  Invoke-CorbotBackup -Distro $distro -Label ('pre-update-' + $new)
  Install-Release -Distro $distro -Version $new -Config $cfg
  Start-CorbotStack -Distro $distro
  try {
    Wait-Health
  } catch {
    Write-Warn (Get-Str 'cli.rolling_back' $current)
    Install-Release -Distro $distro -Version $current -Config $cfg
    Start-CorbotStack -Distro $distro
    Wait-Health
    Stop-Install -Code 'E-UPD-01' -Message (Get-Str 'err.E-UPD-01' $new $current)
  }
  Write-Ok (Get-Str 'cli.updated' $new)
}

function Invoke-CorbotDoctor {
  # Everything step 1 checks, plus the distro, the services and the lease. Output is safe to send (Protect-LogText).
  $distro = Get-CorbotDistro
  $lines = New-Object System.Collections.ArrayList
  $server = ''
  try { $server = (Get-InstallConfig).server_url } catch { [void]$lines.Add('config: ' + $_.Exception.Message) }
  foreach ($c in @(Test-MachineFact -Facts (Get-MachineFact))) { [void]$lines.Add(('{0,-5} {1}' -f $c.status.ToUpper(), $c.detail)) }
  if ($server) { foreach ($c in @(Test-NetworkTarget -ServerUrl $server)) { [void]$lines.Add(('{0,-5} {1}' -f $c.status.ToUpper(), $c.detail)) } }
  [void]$lines.Add('distro: ' + $distro)
  $r = Invoke-InDistro -Name $distro -AllowFail -Command 'cat /var/lib/corbot/current-version 2>/dev/null; cd /opt/corbot/deploy 2>/dev/null && docker compose ps --format "{{.Service}} {{.State}} {{.Health}}"; systemctl is-active corbot.service docker 2>&1; ls -l /var/lib/corbot/license 2>&1'
  [void]$lines.Add($r.output)
  [void]$lines.Add('health: ' + (Test-HttpOk -Url ('http://localhost:{0}/health' -f (Get-PanelPort))))
  Write-Host (Protect-LogText ($lines -join "`n"))
}

function Remove-CorbotCommand {
  Remove-Item -Path (Join-Path $script:CommandDir 'corbot.cmd') -Force -ErrorAction SilentlyContinue
  Remove-Item -Path (Join-Path $script:CommandDir 'corbot.ps1') -Force -ErrorAction SilentlyContinue
}

function Install-CorbotCommand {
  # corbot.cmd on the machine PATH runs a copy of this installer with arguments (one script, two roles).
  param([Parameter(Mandatory = $true)][string]$ScriptPath)
  if (-not (Test-Path $script:CommandDir)) { New-Item -ItemType Directory -Path $script:CommandDir -Force | Out-Null }
  Copy-Item -Path $ScriptPath -Destination (Join-Path $script:CommandDir 'corbot.ps1') -Force
  Set-Content -Path (Join-Path $script:CommandDir 'corbot.cmd') -Encoding ASCII -Value '@powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0corbot.ps1" %*'
  $path = [Environment]::GetEnvironmentVariable('Path', 'Machine')
  if (($path -split ';') -notcontains $script:CommandDir) {
    [Environment]::SetEnvironmentVariable('Path', ($path.TrimEnd(';') + ';' + $script:CommandDir), 'Machine')
  }
}

function Invoke-CorbotUninstall {
  param([string[]]$Argv = @())
  $distro = Get-CorbotDistro
  $deleteData = $Argv -contains '--delete-data'
  if (-not (Read-YesNo -Prompt (Get-Str 'cli.uninstall_ask') -Default $false)) { return }
  if ($deleteData) {
    $customer = [string](Get-StateValue -Name 'customer' -Default '')
    Write-Warn (Get-Str 'cli.delete_warn')
    $typed = Read-Text -Prompt (Get-Str 'cli.delete_type' $customer)
    if (-not $customer -or $typed -cne $customer) { Write-Info (Get-Str 'cli.delete_cancelled'); $deleteData = $false }
  }
  $last = Invoke-HelperStream -Distro $distro -Arguments @('deactivate', '--data', $script:DistroLicenseDir)
  if ($last.event -ne 'deactivated') { Write-Warn (Get-Str 'cli.deactivate_failed') }
  Invoke-InDistro -Name $distro -AllowFail -Command 'systemctl disable --now corbot.service; cd /opt/corbot/deploy && docker compose stop' | Out-Null
  Unregister-ScheduledTask -TaskName $script:BootTaskName -Confirm:$false -ErrorAction SilentlyContinue
  Remove-PanelFirewallRule
  Remove-CorbotCommand
  if ($deleteData) {
    Invoke-WslExe -Arguments @('--unregister', $distro) | Out-Null
    $dir = [string](Get-StateValue -Name 'data_dir' -Default '')
    if ($dir -and (Test-Path $dir)) { Remove-Item -Path $dir -Recurse -Force -ErrorAction SilentlyContinue }
    Write-Ok (Get-Str 'cli.removed_all')
  } else {
    Invoke-WslExe -Arguments @('--terminate', $distro) | Out-Null
    Write-Ok (Get-Str 'cli.removed_kept' $distro)
  }
}

function Invoke-CorbotCommand {
  # Returns 0 on success, 2 on a usage error. Install errors propagate to the caller's trap.
  param([string[]]$Argv = @())
  $cmd = ''
  if ($Argv.Count -gt 0) { $cmd = $Argv[0] }
  $arg1 = ''
  if ($Argv.Count -gt 1) { $arg1 = $Argv[1] }
  $distro = Get-CorbotDistro
  switch ($cmd) {
    'status' { Show-CorbotStatus -Distro $distro }
    'setup' {
      $part = 'all'
      if ($arg1) { $part = $arg1 }
      if (@('all', 'admin', 'telegram', 'model') -notcontains $part) { Show-CorbotHelp; return 2 }
      Invoke-StepSetup -Distro $distro -Part $part
    }
    'update' { Invoke-CorbotUpdate }
    'logs' {
      if ($arg1 -and $arg1 -notmatch '^[a-z0-9][a-z0-9_-]*$') { Show-CorbotHelp; return 2 }
      Show-CorbotLog -Distro $distro -Service $arg1
    }
    'license' { Show-CorbotLicense -Distro $distro -Action $arg1 }
    'doctor' { Invoke-CorbotDoctor }
    'backup' {
      # D-470: `corbot backup target ...` sets where a copy goes off this machine's data disk
      if ($arg1 -eq 'target') { Invoke-CorbotBackupTarget -Distro $distro -Argv @($Argv | Select-Object -Skip 2) }
      else { Invoke-CorbotBackup -Distro $distro }
    }
    'restore' {
      if ($arg1 -eq 'from-target') {
        $arg2 = ''
        if ($Argv.Count -gt 2) { $arg2 = $Argv[2] }
        if ($arg2 -notmatch '^(list|latest|[0-9]{8}T[0-9]{6}Z)$') { Show-CorbotHelp; return 2 }
        Invoke-CorbotRestoreFromTarget -Distro $distro -Run $arg2
        return 0
      }
      if ($arg1 -and $arg1 -notmatch '^[0-9TZ]+-[a-z0-9.-]+\.sql\.gz$') { Show-CorbotHelp; return 2 }
      Invoke-CorbotRestore -Distro $distro -Name $arg1
    }
    'uninstall' { Invoke-CorbotUninstall -Argv @($Argv | Select-Object -Skip 1) }
    default { Show-CorbotHelp; return 2 }
  }
  return 0
}

# ---- src/Main.ps1 ----
# T-P6-11 the order of the nine steps, and nothing else (spec section 3). Every finished step is recorded and skipped on a
# re-run; -Resume (the logon task after the WSL reboot) re-enters at the first unfinished step. With a corbot verb as
# the first argument the same script is the corbot command (Cli.ps1).

$script:TotalSteps = 9
$script:MinFreeGB = 40 # provisional until VER-040 (D-351)
$script:CliVerbs = @('status', 'setup', 'update', 'logs', 'license', 'doctor', 'backup', 'restore', 'uninstall', 'help')

function Initialize-InstallEnvironment {
  param([string]$LogPrefix = 'install')
  $root = Join-Path $env:ProgramData 'CorBot'
  foreach ($d in @($root, (Join-Path $root 'logs'), (Join-Path $root 'installer'))) {
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
  }
  # the state holds the activation key until step 6: Administrators and SYSTEM only (only an elevated run may lock it,
  # or a plain user would lock themselves out of a folder they just created)
  if (Test-IsAdmin) { & icacls.exe $root /inheritance:r /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' 2>&1 | Out-Null }
  $script:CorbotStatePath = Join-Path $root 'install-state.json'
  $script:CorbotInstallerDir = Join-Path $root 'installer'
  $script:CorbotLogPath = Join-Path $root ('logs\{0}-{1}.log' -f $LogPrefix, (Get-Date).ToString('yyyyMMdd-HHmmss'))
}

function Test-IsAdmin {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  return ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Save-InstallerCopy {
  # irm | iex leaves no file behind: keep a copy of this exact version for elevation, resume and corbot.ps1.
  param([string]$ScriptPath)
  $dest = Join-Path (Get-InstallerDir) 'install.ps1'
  if ($ScriptPath -and (Test-Path $ScriptPath)) {
    if ((Resolve-Path $ScriptPath).Path -ne $dest) { Copy-Item -Path $ScriptPath -Destination $dest -Force }
    return $dest
  }
  if ($env:CORBOT_INSTALLER_FILE) { Copy-Item -Path $env:CORBOT_INSTALLER_FILE -Destination $dest -Force; return $dest }
  $url = '{0}/v{1}/install.ps1' -f $script:CorbotHelperBaseUrl, $script:CorbotVersion
  $code = Invoke-CurlDownload -Url $url -OutFile $dest
  if ($code -is [array]) { $code = $code[-1] }
  if ($code -and [int]$code -ne 0 -and [int]$code -ne 33) { Stop-Install -Code 'E-HLP-02' -Message (Get-Str 'err.E-HLP-02') }
  return $dest
}

function Show-InstallFailure {
  param($ErrorRecord)
  $code = Get-InstallErrorCode $ErrorRecord
  $msg = $ErrorRecord.Exception.Message
  if ($code -eq 'E-GEN-01') { $msg = Get-Str 'err.E-GEN-01' }
  Write-InstallLog ('FAILED {0}: {1}`n{2}' -f $code, $ErrorRecord.Exception.Message, $ErrorRecord.ScriptStackTrace) -Level ERROR
  Write-Host ''
  Write-Fail -Message $msg -Code $code
  Write-Info (Get-Str 'main.log_at' $script:CorbotLogPath)
  Write-Info (Get-Str 'main.doctor')
}

function Invoke-InstallSequence {
  param([string]$DistroName = 'CorBot', [string]$DataDir, [string]$InstallerCopy)
  $started = Get-Date
  $cfg = Get-InstallConfig
  $distro = [string](Get-StateValue -Name 'distro' -Default $DistroName)
  Set-StateValue -Name 'distro' -Value $distro
  $n = $script:TotalSteps

  Start-Step 1 $n (Get-Str 'pre.title')
  if (Test-StepDone 'preflight') { Write-Ok (Get-Str 'main.done_before') } else {
    $p = Invoke-StepPreflight -ServerUrl $cfg.server_url
    Set-StateValue -Name 'tier' -Value $p.tier
    Set-StateValue -Name 'ram_gb' -Value ([double]$p.facts.ram_gb)
    Set-StateValue -Name 'logical' -Value ([int]$p.facts.logical)
    Set-StepDone 'preflight'
  }

  Start-Step 2 $n (Get-Str 'lic.title')
  $fingerprint = Get-MachineFingerprint
  if (Test-StepDone 'license') { Write-Ok (Get-Str 'main.done_before') } else {
    $l = Invoke-StepLicense -ServerUrl $cfg.server_url -Fingerprint $fingerprint
    Set-StateValue -Name 'activation_key' -Value $l.key
    Set-StateValue -Name 'customer' -Value $l.customer
    Set-StepDone 'license'
  }

  Start-Step 3 $n (Get-Str 'dsk.title')
  if (Test-StepDone 'data') { Write-Ok (Get-Str 'dsk.using' (Get-StateValue 'data_dir')) } else {
    $dir = Invoke-StepDataDrive -MinFreeGB $script:MinFreeGB -DataDir $DataDir
    Set-StateValue -Name 'data_dir' -Value $dir
    Set-StepDone 'data'
  }
  $dataDir = [string](Get-StateValue 'data_dir')

  Start-Step 4 $n (Get-Str 'wsl.title')
  if (Test-StepDone 'wsl') { Write-Ok (Get-Str 'main.done_before') } else {
    $lim = Get-WslLimit -Tier (Get-StateValue 'tier' 'XS') -RamGb ([double](Get-StateValue 'ram_gb' 8)) -Logical ([int](Get-StateValue 'logical' 4))
    Write-WslConfig -Tier (Get-StateValue 'tier' 'XS') -RamGb ([double](Get-StateValue 'ram_gb' 8)) -Logical ([int](Get-StateValue 'logical' 4))
    Write-Info (Get-Str 'wsl.config' $lim.memory_gb $lim.processors)
    if (Test-WslReady) { Write-Ok (Get-Str 'wsl.ready') } else {
      Write-Info (Get-Str 'wsl.will_install')
      if (-not (Read-YesNo -Prompt (Get-Str 'wsl.ask_install') -Default $true)) { Stop-Install -Code 'E-WSL-02' -Message (Get-Str 'wsl.declined') }
      Write-Info (Get-Str 'wsl.installing')
      if ((Install-WslIfMissing) -eq 'reboot-needed') {
        Register-Resume -ScriptPath $InstallerCopy
        Write-Warn (Get-Str 'wsl.reboot_needed')
        if (Read-YesNo -Prompt (Get-Str 'wsl.ask_reboot') -Default $true) { Restart-Computer -Force } else { Write-Info (Get-Str 'wsl.reboot_later') }
        return 'reboot'
      }
      Write-Ok (Get-Str 'wsl.ready')
    }
    Set-StepDone 'wsl'
  }

  Start-Step 5 $n (Get-Str 'ubu.title')
  if (Test-StepDone 'ubuntu') { Write-Ok (Get-Str 'main.done_before') } else {
    $rootfs = Join-Path $dataDir 'downloads\ubuntu-noble-wsl-amd64-wsl.rootfs.tar.gz'
    Get-UbuntuImage -Dest $rootfs
    Import-CorBotDistro -Name $distro -Dir (Join-Path $dataDir 'wsl') -Rootfs $rootfs
    $mirror = Select-UbuntuMirror
    if (-not $mirror) { Stop-Install -Code 'E-NET-04' -Message (Get-Str 'pre.net_bad' (Get-Str 'pre.ubuntu_packages')) }
    Initialize-Distro -Name $distro -Mirror $mirror
    Set-StepDone 'ubuntu'
  }

  Start-Step 6 $n (Get-Str 'act.title')
  if (Test-StepDone 'activation') { Write-Ok (Get-Str 'main.done_before') } else {
    Install-Helper -Distro $distro -Config $cfg
    $null = Invoke-Activation -Distro $distro -Key ([string](Get-StateValue 'activation_key')) -Fingerprint $fingerprint -Config $cfg
    Set-StateValue -Name 'activation_key' -Value $null # the machine is bound now; the key is not needed on disk
    Set-StepDone 'activation'
  }

  Start-Step 7 $n (Get-Str 'rel.title')
  if (Test-StepDone 'release') { Write-Ok (Get-Str 'main.done_before') } else {
    $version = Invoke-ReleaseDownload -Distro $distro -Config $cfg
    Install-Release -Distro $distro -Version $version -Config $cfg
    Set-StepDone 'release' -Data @{ version = $version }
  }

  Start-Step 8 $n (Get-Str 'run.title')
  if (Test-StepDone 'boot') { Write-Ok (Get-Str 'main.done_before') } else {
    if (-not (Read-YesNo -Prompt (Get-Str 'run.ask_changes') -Default $true)) { Stop-Install -Code 'E-RUN-03' -Message (Get-Str 'err.E-RUN-03') }
    Register-BootTask -Distro $distro
    Write-Ok (Get-Str 'run.boot_task')
    Remove-PanelFirewallRule
    Start-CorbotStack -Distro $distro
    Wait-Health
    Install-CorbotCommand -ScriptPath $InstallerCopy
    Set-StepDone 'boot'
  }

  Start-Step 9 $n (Get-Str 'set.title')
  if (Test-StepDone 'setup') { Write-Ok (Get-Str 'main.done_before') } else {
    try { Invoke-StepSetup -Distro $distro } catch { Write-Warn (Get-Str 'main.setup_later' (Get-InstallErrorCode $_)) }
    Set-StepDone 'setup'
  }

  Unregister-Resume
  $mins = [int][math]::Ceiling(((Get-Date) - $started).TotalMinutes)
  Write-Host ''
  Write-Ok (Get-Str 'main.finished' $mins)
  Write-Info (Get-Str 'main.panel' (Get-PanelHost))
  Write-Info (Get-Str 'main.sign_in')
  Write-Info (Get-Str 'main.commands')
  return 'done'
}

function Invoke-CorbotMain {
  # Returns an exit code; never calls exit (under irm | iex that would close the technician's window).
  param([switch]$Resume, [string]$DistroName = 'CorBot', [string]$DataDir, [string[]]$Rest = @(), [string]$ScriptPath)
  $verb = ''
  if ($Rest.Count -gt 0) { $verb = [string]$Rest[0] }
  try {
    if ($verb) {
      # help and a typo touch nothing on the machine
      if ($script:CliVerbs -notcontains $verb) { Show-CorbotHelp; return 2 }
      if ($verb -eq 'help') { Show-CorbotHelp; return 0 }
      if (-not (Test-IsAdmin)) { Write-Fail -Message (Get-Str 'main.need_admin'); return 1 }
      Initialize-InstallEnvironment -LogPrefix 'corbot'
      return (Invoke-CorbotCommand -Argv $Rest)
    }
    Initialize-InstallEnvironment
    $copy = Save-InstallerCopy -ScriptPath $ScriptPath
    if (-not (Test-IsAdmin)) {
      Write-Info (Get-Str 'main.elevating')
      $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $copy))
      if ($DistroName -ne 'CorBot') { $argList += @('-DistroName', $DistroName) }
      if ($DataDir) { $argList += @('-DataDir', ('"{0}"' -f $DataDir)) }
      Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argList | Out-Null
      return 0
    }
    Write-Banner -Version $script:CorbotVersion -LogPath $script:CorbotLogPath
    Write-InstallLog ('installer {0} resume={1} distro={2}' -f $script:CorbotVersion, [bool]$Resume, $DistroName)
    $null = Invoke-InstallSequence -DistroName $DistroName -DataDir $DataDir -InstallerCopy $copy
    return 0
  } catch {
    Show-InstallFailure $_
    return 1
  }
}

# ---- Strings.en.psd1 ----
$script:CorbotStrings = @{
  'banner.title'  = 'CorBot installer {0}'
  'banner.by'     = 'by TREND ai'
  'banner.log'    = 'Full log: {0}'
  'step.title'    = '[{0}/{1}] {2}'
  'ui.choose_one' = 'Please type one of: {0}'
  'ui.yes_no'     = 'Please type y or n.'
  'ui.timed_out'  = '{0} timed out after {1} seconds.'

  # step 1 - this computer
  'pre.title'            = 'Checking this computer'
  'pre.os_ok'            = '{0} (build {1})'
  'pre.os_bad'           = '{0}: CorBot needs Windows 11 Pro or Enterprise.'
  'pre.admin_ok'         = 'Running as Administrator'
  'pre.admin_bad'        = 'Not running as Administrator. Open PowerShell with "Run as administrator".'
  'pre.virt_ok'          = 'Virtualization enabled'
  'pre.virt_bad'         = 'Virtualization is off. Turn on Intel VT-x or AMD-V (SVM) in the BIOS/UEFI, then run this again.'
  'pre.arch_ok'          = '64-bit Intel/AMD processor'
  'pre.arch_bad'         = '{0}: CorBot needs 64-bit Windows on an Intel or AMD processor.'
  'pre.ram_ok'           = 'RAM {0} GB (tier {1})'
  'pre.ram_low'          = 'RAM {0} GB (tier {1}): fine for up to 3 employees.'
  'pre.license_server'   = 'License server'
  'pre.ubuntu_packages'  = 'Ubuntu package servers'
  'pre.net_ok'           = '{0} reachable'
  'pre.net_bad'          = '{0} not reachable. Check the internet connection or the firewall.'
  'pre.net_not_needed'   = '{0} blocked (not needed)'
  'pre.failed'           = 'This computer is not ready. Fix the item marked above, then run the same command again.'

  # step 2 - license
  'lic.title'            = 'License'
  'lic.machine_id'       = 'Machine ID: {0}'
  'lic.ask_key'          = 'Enter your license key'
  'lic.typo'             = 'This key has a typing mistake. Check each character and type it again.'
  'lic.shape'            = 'A license key looks like CB-XXXXX-XXXXX-XXXXX-XXXXX.'
  'lic.checking'         = 'Checking the key'
  'lic.ok'               = 'Valid for "{0}" - {1} employees, {2} agents, until {3}'
  'lic.reinstall'        = 'This key is already active on this computer. Reinstalling.'
  'lic.confirm'          = 'Is this the right company?'
  'lic.unreachable'      = 'Could not reach the license server. Check the internet connection and try again.'
  'lic.E-LIC-01'         = 'This license key is not valid. Check it with TREND ai.'
  'lic.E-LIC-02'         = 'This license key was cancelled. Contact TREND ai.'
  'lic.E-LIC-03'         = 'This license key has expired. Contact TREND ai to renew it.'
  'lic.E-LIC-04'         = 'Too many attempts. Wait one hour, then try again.'
  'lic.E-LIC-06'         = 'This key is already used on another computer. Ask TREND ai to reset it.'
  'lic.too_many_tries'   = 'Too many wrong keys. Run the command again when you have the right key.'

  # step 3 - data drive
  'dsk.title'            = 'Where should CorBot keep its data?'
  'dsk.using'            = 'Data folder: {0}'
  'dsk.recommended'      = '(recommended)'
  'dsk.choose'           = 'Choose'
  'dsk.none'             = 'No internal NTFS drive was found for the data.'
  'dsk.small'            = '{0} has {1} GB free. CorBot needs at least {2} GB. Free some space or choose another drive.'
  'dsk.bitlocker'        = '{0} is not protected by BitLocker. Turn BitLocker on to protect company data.'

  # step 4 - WSL
  'wsl.title'            = 'Windows Subsystem for Linux (WSL2)'
  'wsl.ready'            = 'WSL2 is installed'
  'wsl.will_install'     = 'CorBot needs WSL2. It will be installed now, and Windows may need a restart.'
  'wsl.ask_install'      = 'Install WSL2 now?'
  'wsl.declined'         = 'CorBot cannot run without WSL2. Run the command again when you are ready.'
  'wsl.installing'       = 'Installing WSL2'
  'wsl.install_failed'   = 'WSL2 could not be installed. See the log, then run the command again.'
  'wsl.reboot_needed'    = 'Windows must restart to finish installing WSL2. The installer continues by itself after you sign in.'
  'wsl.ask_reboot'       = 'Restart now?'
  'wsl.reboot_later'     = 'Restart Windows when you are ready. The installer continues after you sign in.'
  'wsl.config'           = 'WSL limits: {0} GB memory, {1} processors'
  'wsl.import_failed'    = 'The Linux system could not be created. See the log.'

  # step 5 - Ubuntu
  'ubu.title'            = 'Ubuntu 24.04'
  'ubu.downloading'      = 'Downloading Ubuntu 24.04 (about 360 MB). It continues where it stopped if the network drops.'
  'ubu.have'             = 'Ubuntu image already downloaded'
  'ubu.verified'         = 'Ubuntu image verified'
  'ubu.download_failed'  = 'The Ubuntu download did not finish. Run the command again to continue it.'
  'ubu.bad_hash'         = 'The Ubuntu image is damaged. It was deleted. Run the command again to download it again.'
  'ubu.already'          = 'The {0} Linux system already exists'
  'ubu.imported'         = 'Created the {0} Linux system'
  'eng.apt'              = 'Installing Node.js and Docker from the Ubuntu packages (a few minutes)'
  'eng.ready'            = 'Engine ready (Node.js {0}, Docker)'

  # step 6 - activation and engine
  'act.title'            = 'Activation and engine'
  'act.ok'               = 'Activated for "{0}" on this computer'

  # step 7 - the product
  'rel.title'            = 'Downloading CorBot'
  'rel.downloading'      = 'Downloading CorBot'
  'rel.verified'         = 'CorBot {0} downloaded and verified'
  'rel.installing'       = 'Installing CorBot (loading images takes a few minutes)'
  'rel.installed'        = 'CorBot {0} installed'
  'rel.E-REL-01'         = 'The CorBot release failed its signature check. Nothing was installed. Contact TREND ai.'
  'rel.E-REL-02'         = 'A downloaded file was damaged. It was deleted. Run the command again to download it again.'
  'rel.E-REL-03'         = 'This installer is too old for the current CorBot release. Run the one-line command again to get the new installer.'
  'rel.E-REL-04'         = 'The download stopped. Check the internet connection and run the command again. It continues where it stopped.'
  'rel.E-REL-05'         = 'No CorBot release is published yet. Contact TREND ai.'

  # step 8 - start at boot
  'run.title'            = 'Starting CorBot'
  'run.starting'         = 'Starting the CorBot services (the first start takes a few minutes)'
  'run.waiting'          = 'Waiting for CorBot to answer'
  'run.healthy'          = 'CorBot is running'
  'run.boot_task'        = 'CorBot will start by itself when Windows starts'
  'run.ask_changes'      = 'CorBot will add a start-up task. Continue?'

  # step 9 - setup
  'set.title'            = 'Setup (you can run "corbot setup" again later)'
  'set.admin_needs_bot'  = 'First admin: set up the admin bot first ("corbot setup telegram"), then run "corbot setup admin".'
  'set.admin_exists'     = 'An admin is already active. Add more admins from the panel.'
  'set.admin_code'       = 'First admin code: {0}'
  'set.admin_send'       = 'The admin opens @{0} in Telegram and sends this code within 72 hours. It works once.'
  'set.admin_then'       = 'Then the admin sends /admin to sign in to the panel. A new code: "corbot setup admin".'
  'set.tg_intro'         = 'Admin bot: create a bot with @BotFather in Telegram and paste its token. Press Enter to skip.'
  'set.tg_ask'           = 'Bot token (hidden)'
  'set.tg_blocked'       = 'Telegram is not reachable from this network.'
  'set.tg_proxy_ask'     = 'Proxy address for Telegram, like http://10.0.0.5:3128 (Enter to skip)'
  'set.tg_ok'            = 'Admin bot @{0} saved'
  'set.tg_invalid'       = 'Telegram did not accept this token. Copy it again from @BotFather.'
  'set.tg_unreachable'   = 'Telegram is still not reachable. Check the proxy address.'
  'set.try_again'        = 'Try again?'
  'set.later'            = 'You can finish this later with "corbot setup telegram".'
  'set.skipped'          = 'Skipped. Run "corbot setup" later.'
  'set.model_intro'      = 'AI model: choose the provider CorBot sends its requests to.'
  'set.model_url'        = 'Address of the {0} server, like {1}'
  'set.model_bad_url'    = 'That address is not valid. Run "corbot setup model" again.'
  'set.model_key'        = '{0} API key (hidden, Enter to skip)'
  'set.model_list'       = 'Models of {0} (USD per 1M tokens: input / output):'
  'set.model_no_list'    = 'Could not read the model list from {0}. Type the model name.'
  'set.model_pick'       = 'Model (number or name)'
  'set.model_strong'     = 'Stronger model for harder work (number or name, Enter for the same)'
  'set.model_bad_name'   = 'Use a number from the list or the exact model name.'
  'set.model_saved'      = 'Model settings saved. CorBot is testing the model now.'
  'set.model_pending'    = 'Open the panel to see the test result and choose the model.'
  'set.embed_intro'      = 'Search by meaning (documents, memory, terms) needs an embedding model:'
  'set.embed_local'      = 'On this machine (recommended; about 3 GB of memory and disk, no text leaves the machine)'
  'set.embed_cloud'      = 'A cloud provider (internal documents are sent to it; confidential ones stay keyword-only)'
  'set.embed_none'       = 'None: search by keywords only'
  'set.embed_skipped'    = 'No key: search stays by keywords. Run "corbot setup model" again to add one.'
  'set.embed_started'    = 'The embedding service is starting; it downloads its model once (about 2 GB).'

  # the corbot command
  'cli.help1'            = 'Usage:'
  'cli.help2'            = '  corbot status                 services, license, version, disk'
  'cli.help3'            = '  corbot setup [telegram|model] the setup questions again'
  'cli.help4'            = '  corbot update                 install the newest CorBot (goes back if it fails)'
  'cli.help5'            = '  corbot logs [service]         recent logs'
  'cli.help6'            = '  corbot license [renew]        license status, or renew now'
  'cli.help7'            = '  corbot doctor                 all checks, safe to send to support'
  'cli.help8'            = '  corbot backup                 database snapshot on the data drive (also daily, 14 kept)'
  'cli.help10'           = '  corbot restore [snapshot]     list the snapshots, or put the database back from one'
  'cli.help11'           = '  corbot backup target set disk|smb <folder>   also copy every backup, encrypted, to an external disk or network folder'
  'cli.help12'           = '  corbot backup target show|test|clear         look at, check or forget that target'
  'cli.help13'           = '  corbot restore from-target list|latest|<run> put everything back from that target (new machine too)'
  'cli.help9'            = '  corbot uninstall [--delete-data]   remove CorBot (data is kept unless --delete-data)'
  'cli.version'          = 'CorBot version: {0}'
  'cli.renewed'          = 'License renewed'
  'cli.restore_none'     = 'No snapshots yet. Run: corbot backup'
  'cli.restore_list'     = 'Database snapshots on this machine (newest first):'
  'cli.restore_how'      = 'To put one back: corbot restore <snapshot name>'
  'cli.restore_unknown'  = 'No snapshot named {0}. Run: corbot restore'
  'cli.restore_warn'     = 'This replaces ALL CorBot data in the database with the snapshot {0}. Everything since then is lost (a snapshot of the current data is taken first). CorBot stops for a few minutes.'
  'cli.restore_type'     = 'Type RESTORE to continue'
  'cli.restore_cancelled'= 'Cancelled. Nothing was changed.'
  'cli.restore_ok'       = 'Restored from {0}. CorBot is running.'
  'err.E-RST-01'         = 'The restore did not finish. The snapshot taken just before it is in /var/lib/corbot/backups (pre-restore). Run: corbot restore'
  'cli.backup_ok'        = 'Backup saved: {0}'
  'err.E-BKP-01'         = 'The backup target did not open. Check that the disk is connected or the network folder is reachable and the user and password are right, then run: corbot backup target test'
  'err.E-BKP-02'         = 'That folder is on the same disk as the CorBot data, so it would not protect it. Choose an external disk or a network folder.'
  'err.E-BKP-03'         = 'The copy to the backup target did not finish. The snapshot on this machine is kept. Run: corbot backup target test'
  'err.E-RST-02'         = 'Could not read the backup from the target. Nothing was changed. Run: corbot backup target test, then corbot restore from-target list'
  'err.E-BKP-04'         = 'This Linux system cannot open network folders itself. CorBot uses Windows to open it instead.'
  'cli.target_usage'     = 'Usage: corbot backup target set disk E:\CorBotBackup | set smb \\server\share | show | test | clear'
  'cli.target_bad_path'  = 'Not a usable folder: {0}. Use a folder on a drive, like E:\CorBotBackup (letters, digits, dots, dashes, no spaces).'
  'cli.target_bad_share' = 'Not a usable network folder: {0}. Use the form \\server\share or \\server\share\folder (no spaces).'
  'cli.target_password'  = 'Password for the backup (at least 8 characters). Keep it safe: without it nobody can open the backup'
  'cli.target_again'     = 'Type it again'
  'cli.target_mismatch'  = 'The two passwords are not the same. Nothing was changed.'
  'cli.target_short'     = 'The password must be at least 8 characters. Nothing was changed.'
  'cli.target_smb_user'  = 'User name of the network folder'
  'cli.target_smb_password' = 'Password of the network folder'
  'cli.target_ok'        = 'Backup target set: {0}. Every backup is now also copied there, encrypted.'
  'cli.target_keep_password' = 'Write the backup password down and keep it away from this machine. It is not stored anywhere else; a new machine needs it to read these backups.'
  'cli.target_not_built' = 'The {0} target is not built yet. Use an external disk or a network folder now.'
  'cli.target_via_windows' = 'This Linux system cannot open network folders itself, so Windows opens it and CorBot uses that drive. Windows keeps the user and password; CorBot does not.'
  'cli.target_runs'      = 'Backups on the target (newest first):'
  'cli.target_no_runs'   = 'No backups on the target yet. Run: corbot backup'
  'cli.target_runs_how'  = 'To put one back: corbot restore from-target <name> (or latest)'
  'cli.target_restore_warn' = 'This replaces ALL CorBot data on this machine (the database, the employees files, the settings and the keys) with the backup {0} from the target. Everything since then is lost (a snapshot of the current database is taken first). CorBot stops for a while.'
  'cli.up_to_date'       = 'CorBot {0} is the newest version.'
  'cli.updating'         = 'Updating CorBot {0} to {1}'
  'cli.rolling_back'     = 'The new version did not start. Going back to {0}.'
  'cli.updated'          = 'CorBot updated to {0}'
  'cli.uninstall_ask'    = 'Remove CorBot from this computer?'
  'cli.delete_warn'      = 'This deletes all CorBot data on this computer. It cannot be undone.'
  'cli.delete_type'      = 'Type the company name to confirm ({0})'
  'cli.delete_cancelled' = 'The name did not match. The data is kept.'
  'cli.deactivate_failed' = 'Could not tell the license server. Ask TREND ai to reset the key before using it on another computer.'
  'cli.removed_all'      = 'CorBot and its data were removed.'
  'cli.removed_kept'     = 'CorBot was removed. The data is kept in the {0} Linux system for a later install.'

  # whole install
  'main.done_before'     = 'Already done'
  'main.elevating'       = 'Administrator rights are needed. Windows will ask for permission, then the installer opens in a new window.'
  'main.need_admin'      = 'The corbot command needs an administrator PowerShell. Right-click PowerShell, choose "Run as administrator", then run it again.'
  'main.log_at'         = 'Full log: {0}'
  'main.doctor'          = 'Run "corbot doctor" and send the result to TREND ai. To try again, run the same command; finished steps are skipped.'
  'main.setup_later'     = 'Setup did not finish ({0}). Run "corbot setup" later.'
  'main.finished'        = 'Done in {0} min.'
  'main.panel'           = 'Panel:     http://{0}/admin   (open it on this server)'
  'main.sign_in'         = 'Sign in:   send /admin to your admin bot in Telegram'
  'main.commands'        = 'Commands:  corbot status | corbot setup | corbot update | corbot doctor'

  # errors with no step of their own
  'err.E-WSL-02'         = 'CorBot cannot run without WSL2. Run the command again when you are ready.'
  'err.E-RUN-03'         = 'CorBot needs the start-up task and the firewall rule. Run the command again when you are ready.'
  'err.E-RUN-04'         = 'No free port for the panel on this computer (tried {0}). Free one of them, then run the command again.'
  'err.E-SET-01'         = 'Could not save the setting inside CorBot. Check that CorBot is running ("corbot status").'
  'err.E-SET-04'         = 'Could not restart the CorBot worker. Run "corbot doctor".'
  'err.E-UPD-01'         = 'CorBot {0} did not start, so CorBot {1} is running again. Send "corbot doctor" to TREND ai.'
  'err.E-UPD-02'         = 'The backup before the update failed. Nothing was changed.'
  'err.generic'          = 'Unexpected problem ({0}). See the log, then run "corbot doctor".'
  'err.E-GEN-01'         = 'Unexpected problem. See the log, then run "corbot doctor".'
  'err.E-GEN-02'         = 'The CorBot helper stopped unexpectedly. See the log.'
  'err.E-GEN-03'         = 'The CorBot helper was called the wrong way. This is a bug: send the log to TREND ai.'
  'err.E-CFG-01'         = 'This installer has no license server address. Download it again with the one-line command.'
  'err.E-CFG-02'         = 'This installer has no CorBot public key. Download it again with the one-line command.'
  'err.E-HLP-01'         = 'The CorBot helper file is damaged. Run the command again.'
  'err.E-HLP-02'         = 'Could not download the CorBot helper from GitHub. Check the internet connection.'
  'err.E-REL-06'         = 'Installing the CorBot release failed. See the log, then run the command again.'
  'err.E-RUN-01'         = 'CorBot did not start within 5 minutes. Run "corbot doctor" and send the result to TREND ai.'
  'err.E-RUN-02'         = 'The CorBot services could not be started. Run "corbot doctor".'
  'lic.E-LIC-05'         = 'Could not reach the license server. Check the internet connection and try again.'
  'lic.E-LIC-07'         = 'Too many wrong keys. Run the command again when you have the right key.'
  'lic.E-LIC-08'         = 'The license server refused the request. Check that the date and time of this computer are correct.'
  'lic.E-LIC-09'         = 'The license from the server does not match this installer. Contact TREND ai.'

  # error messages raised inside the distro
  'err.E-WSL-04'         = 'A command inside the CorBot Linux system failed. See the log.'
  'err.E-WSL-05'         = 'systemd did not start inside the CorBot Linux system.'
  'err.E-APT-01'         = 'Could not install the Ubuntu packages. Check the internet connection and run the command again.'
  'err.E-ENG-01'         = 'Docker did not start inside the CorBot Linux system.'
  'err.E-ENG-02'         = 'Node.js 18 or newer is needed inside the CorBot Linux system.'
}

# ---- distro/*.sh ----
$script:CorbotEmbedded = @{}
$script:CorbotEmbedded['install-release.sh'] = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('IyEvdXNyL2Jpbi9lbnYgYmFzaAojIFQtUDYtMTEgc3RlcCA3IChzcGVjIDIwMjYtMTItMDUgwqczKTogaW5zdGFsbCBhIHJlbGVhc2UgdGhlIGhlbHBlciBoYXMgZG93bmxvYWRlZCBhbmQgdmVyaWZpZWQsIGluc2lkZSB0aGUgQ29yQm90CiMgZGlzdHJvLCBhcyByb290LiBNaXJyb3JzIGRlcGxveS93aW5kb3dzL2Rpc3Ryby9wcm92aXNpb24uc2gsIGJ1dCB0aGUgZmlsZXMgY29tZSBmcm9tIHRoZSBzaWduZWQgcmVsZWFzZSAoVC1QNi0xMCkKIyBpbnN0ZWFkIG9mIGEgZnJvemVuIHBheWxvYWQsIGFuZCBEb2NrZXIgY29tZXMgZnJvbSB0aGUgVWJ1bnR1IGFyY2hpdmUgKEQtMzMzKS4KIyAgIGluc3RhbGwtcmVsZWFzZS5zaCA8cmVsZWFzZSBkaXI+IDxsaWNlbnNlIGRpcj4gPGxpY2Vuc2Ugc2VydmVyIHVybD4gW3BhbmVsIHBvcnQsIGRlZmF1bHQgODBdIFtwYW5lbCBhZGRyZXNzXQojICAgICAgICAgICAgICAgICAgICAgIFtjb21wYW55IG5hbWUsIGJhc2U2NCBvZiBVVEYtOF0KIyBbcGFuZWwgYWRkcmVzc10gPSAiUEMxIiBvciAiUEMxOjgwODAiOiB0aGUgcHJpbWFyeSBib3QncyBwYW5lbCBzaWduLWluIGxpbmtzIHBvaW50IHRvIGh0dHA6Ly88aXQ+L2FkbWluIChELTM2MCkuCiMgW2NvbXBhbnkgbmFtZV0gPSB0aGUgbGljZW5zZSdzIGN1c3RvbWVyOiB0aGUgZmlyc3QgdGVuYW50LnlhbWwgdGFrZXMgaXQgYXMgdGhlIGNvbXBhbnkncyBuYW1lIChELTM2NCkuCiMgPHJlbGVhc2UgZGlyPiA9IC92YXIvbGliL2NvcmJvdC9yZWxlYXNlLzx2ZXJzaW9uPiB3aXRoIGZpbGVzLzxuYW1lPiwgaW1hZ2VzLzxibG9iPiwgaW1hZ2VzLnR4dCAoIjxyZWY+IDxpZD4gPGJsb2I+IikuCiMgU2FmZSB0byBydW4gYWdhaW4gKHJlc3VtZSwgcmVwYWlyLCB1cGRhdGUpOiBpbWFnZXMgYWxyZWFkeSBwcmVzZW50IGJ5IGlkIGFyZSBub3QgbG9hZGVkIGFnYWluLgpzZXQgLWV1byBwaXBlZmFpbApSPSIkMSI7IExJQz0iJDIiOyBTRVJWRVI9IiQzIjsgUE9SVD0iJHs0Oi04MH0iCiMgdGhlIGxpY2Vuc2UgZm9sZGVyIGlzIGNob3duZWQgYmVsb3c6IG9ubHkgYSBmb2xkZXIgdW5kZXIgL3Zhci9saWIvY29yYm90ICh0aGUgaW5zdGFsbGVyIHBhc3NlcyAvdmFyL2xpYi9jb3Jib3QvbGljZW5zZSkKW1sgIiRMSUMiID1+IF4vdmFyL2xpYi9jb3Jib3QvW0EtWmEtejAtOS5fLV0rJCBdXSAmJiBbWyAiJExJQyIgIT0gKi8uKiBdXSB8fCB7IGVjaG8gImluc3RhbGwtcmVsZWFzZTogYmFkIGxpY2Vuc2UgZm9sZGVyICRMSUMiID4mMjsgZXhpdCAyOyB9CltbICIkU0VSVkVSIiA9fiBeaHR0cHM/Oi8vW0EtWmEtejAtOS46LV0rKC9bQS1aYS16MC05Ll8vLV0qKT8kIF1dIHx8IHsgZWNobyAiaW5zdGFsbC1yZWxlYXNlOiBiYWQgbGljZW5zZSBzZXJ2ZXIgJFNFUlZFUiIgPiYyOyBleGl0IDI7IH0KW1sgIiRQT1JUIiA9fiBeWzAtOV0rJCBdXSAmJiBbICIkUE9SVCIgLWdlIDEgXSAmJiBbICIkUE9SVCIgLWxlIDY1NTM1IF0gfHwgeyBlY2hvICJpbnN0YWxsLXJlbGVhc2U6IGJhZCBwYW5lbCBwb3J0ICRQT1JUIiA+JjI7IGV4aXQgMjsgfQpQQU5FTD0iJHs1Oi19IgpDT01QQU5ZX0I2ND0iJHs2Oi19IgpbIC16ICIkQ09NUEFOWV9CNjQiIF0gfHwgW1sgIiRDT01QQU5ZX0I2NCIgPX4gXltBLVphLXowLTkrLz1dezEsNDAwfSQgXV0gfHwgeyBlY2hvICJpbnN0YWxsLXJlbGVhc2U6IGJhZCBjb21wYW55IG5hbWUiID4mMjsgZXhpdCAyOyB9ClsgLXogIiRQQU5FTCIgXSB8fCBbWyAiJFBBTkVMIiA9fiBeW0EtWmEtejAtOV0oW0EtWmEtejAtOS4tXSpbQS1aYS16MC05XSk/KDpbMC05XXsxLDV9KT8kIF1dIHx8IHsgZWNobyAiaW5zdGFsbC1yZWxlYXNlOiBiYWQgcGFuZWwgYWRkcmVzcyAkUEFORUwiID4mMjsgZXhpdCAyOyB9ClY9IiQoYmFzZW5hbWUgIiRSIikiCkY9IiRSL2ZpbGVzIgpsb2coKSB7IGVjaG8gImluc3RhbGwtcmVsZWFzZTogJCoiOyB9CmZvciBmIGluIGNvbXBvc2UueWFtbCBkYWVtb24uanNvbiBpbml0LXNlY3JldHMuc2ggY29yYm90LXVwLnNoIGNvcmJvdC5zZXJ2aWNlIGNvcmJvdC1iYWNrdXAuc2ggY29yYm90LXJlc3RvcmUuc2ggY29yYm90LWJhY2t1cC10YXJnZXQuc2ggY29yYm90LWJhY2t1cC1tZXRyaWNzLnNoIFwKICBjb3Jib3QtYmFja3VwLW1ldHJpY3Muc2VydmljZSBjb3Jib3QtYmFja3VwLW1ldHJpY3MudGltZXIgXAogIGNvcmJvdC1iYWNrdXAuc2VydmljZSBjb3Jib3QtYmFja3VwLnRpbWVyIGNvcmJvdC1jb25maWcudGFyIGd2aXNvci50YXIuYnoyOyBkbwogIFsgLXMgIiRGLyRmIiBdIHx8IHsgZWNobyAiaW5zdGFsbC1yZWxlYXNlOiBtaXNzaW5nICRmIGluIHRoZSByZWxlYXNlIiA+JjI7IGV4aXQgMzsgfQpkb25lCgpsb2cgImdWaXNvciBydW50aW1lIChWRVItMDM5KSIKdG1wPSIkKG1rdGVtcCAtZCkiOyB0cmFwICdybSAtcmYgIiR0bXAiJyBFWElUCnRhciAteGpmICIkRi9ndmlzb3IudGFyLmJ6MiIgLUMgIiR0bXAiCnJ1bnNjPSIkKGZpbmQgIiR0bXAiIC10eXBlIGYgLW5hbWUgcnVuc2MgfCBoZWFkIC0xKSI7IHNoaW09IiQoZmluZCAiJHRtcCIgLXR5cGUgZiAtbmFtZSBjb250YWluZXJkLXNoaW0tcnVuc2MtdjEgfCBoZWFkIC0xKSIKWyAtbiAiJHJ1bnNjIiBdICYmIFsgLW4gIiRzaGltIiBdIHx8IHsgZWNobyAiaW5zdGFsbC1yZWxlYXNlOiBydW5zYyBub3QgZm91bmQgaW4gZ3Zpc29yLnRhci5iejIiID4mMjsgZXhpdCAzOyB9Cmluc3RhbGwgLW0gNzU1ICIkcnVuc2MiICIkc2hpbSIgL3Vzci9sb2NhbC9iaW4vCmJpbj0iJChmaW5kICIkdG1wIiAtdHlwZSBkIC1uYW1lIGd2aXNvci1iaW4gfCBoZWFkIC0xKSIKaWYgWyAtbiAiJGJpbiIgXTsgdGhlbiBta2RpciAtcCAvdXNyL2xvY2FsL2Jpbi9ndmlzb3ItYmluICYmIGNwIC1yICIkYmluIi8uIC91c3IvbG9jYWwvYmluL2d2aXNvci1iaW4vICYmIGNobW9kIC1SIGErcnggL3Vzci9sb2NhbC9iaW4vZ3Zpc29yLWJpbjsgZmkKCmxvZyAiRG9ja2VyIHNldHRpbmdzIgpta2RpciAtcCAvZXRjL2RvY2tlcgppZiAhIGNtcCAtcyAiJEYvZGFlbW9uLmpzb24iIC9ldGMvZG9ja2VyL2RhZW1vbi5qc29uOyB0aGVuCiAgaW5zdGFsbCAtbSA2NDQgIiRGL2RhZW1vbi5qc29uIiAvZXRjL2RvY2tlci9kYWVtb24uanNvbgogIHN5c3RlbWN0bCByZXN0YXJ0IGRvY2tlcgpmaQpmb3IgXyBpbiAkKHNlcSAxIDYwKTsgZG8gZG9ja2VyIGluZm8gPi9kZXYvbnVsbCAyPiYxICYmIGJyZWFrOyBzbGVlcCAxOyBkb25lCmRvY2tlciBpbmZvID4vZGV2L251bGwKCmxvZyAicmVsZWFzZSBmaWxlcyAkViIKbWtkaXIgLXAgL29wdC9jb3Jib3QvYmluIC9vcHQvY29yYm90L2RlcGxveQp0YXIgLXhmICIkRi9jb3Jib3QtY29uZmlnLnRhciIgLUMgL29wdC9jb3Jib3QKIyBELTM2NDogdGhlIHRlbmFudCBmaWxlIGlzIHRoZSBjdXN0b21lcidzLiBUaGUgcmVsZWFzZSBzaGlwcyBhbiBleGFtcGxlOyB0aGUgZmlyc3QgaW5zdGFsbCB3cml0ZXMgdGhlIGN1c3RvbWVyJ3Mgb3duCiMgaW50byAvdmFyL2xpYi9jb3Jib3QvY29uZmlnIChrZXB0IGFjcm9zcyB1cGRhdGVzLCBELTM2Mikgd2l0aCBhIGZyZXNoIHRlbmFudCBpZCBhbmQgdGhlIGxpY2Vuc2UncyBjb21wYW55IG5hbWUuIEFuCiMgaW5zdGFsbCBmcm9tIGJlZm9yZSBELTM2NCBrZWVwcyB0aGUgaWQgaXQgaGFzIGJlZW4gcnVubmluZyB3aXRoIChpdHMgZGF0YWJhc2Ugcm93cyBjYXJyeSBpdCkuIFRoZSBwYW5lbCBlZGl0cyB0aGUKIyByZXN0IChjb21wYW55IHNldHRpbmdzLCBhIGxheWVyIGluIHRoZSBkYXRhYmFzZSBvdmVyIHRoaXMgZmlsZSkuCmlmIFsgISAtcyAvdmFyL2xpYi9jb3Jib3QvY29uZmlnL3RlbmFudC55YW1sIF07IHRoZW4KICBta2RpciAtcCAvdmFyL2xpYi9jb3Jib3QvY29uZmlnCiAgaWYgWyAtcyAvdmFyL2xpYi9jb3Jib3QvY3VycmVudC12ZXJzaW9uIF07IHRoZW4KICAgIHRpZD0iJChzZWQgLW4gJ3MvXiAgdGVuYW50X2lkOiAqIlx7MCwxXH1cKFswLTlhLWZBLUYtXVx7MzZcfVwpIlx7MCwxXH0uKiQvXDEvcCcgL29wdC9jb3Jib3QvY29uZmlnL3RlbmFudC55YW1sIHwgaGVhZCAtMSkiCiAgZWxzZQogICAgdGlkPSIkKGNhdCAvcHJvYy9zeXMva2VybmVsL3JhbmRvbS91dWlkKSIKICBmaQogIFtbICIkdGlkIiA9fiBeWzAtOWEtZkEtRi1dezM2fSQgXV0gfHwgeyBlY2hvICJpbnN0YWxsLXJlbGVhc2U6IG5vIHRlbmFudCBpZCIgPiYyOyBleGl0IDM7IH0KICBjb21wYW55PSIiCiAgaWYgWyAtbiAiJENPTVBBTllfQjY0IiBdOyB0aGVuIGNvbXBhbnk9IiQocHJpbnRmICclcycgIiRDT01QQU5ZX0I2NCIgfCBiYXNlNjQgLWQgMj4vZGV2L251bGwgfCB0ciAtZCAnXHJcbiJcXCcgfHwgdHJ1ZSkiOyBmaQogIGF3ayAtdiBpZD0iJHRpZCIgLXYgY289IiRjb21wYW55IiAnCiAgICAvXiAgdGVuYW50X2lkOi8geyBwcmludCAiICB0ZW5hbnRfaWQ6IFwiIiBpZCAiXCIiOyBuZXh0IH0KICAgIGNvICE9ICIiICYmIC9eICBsZWdhbF9uYW1lOi8geyBwcmludCAiICBsZWdhbF9uYW1lOiBcIiIgY28gIlwiIjsgbmV4dCB9CiAgICBjbyAhPSAiIiAmJiAvXiAgZGlzcGxheV9uYW1lOi8geyBwcmludCAiICBkaXNwbGF5X25hbWU6IFwiIiBjbyAiXCIiOyBuZXh0IH0KICAgIGNvICE9ICIiICYmIC9eICBib3RfZGlzcGxheV9uYW1lOi8geyBwcmludCAiICBib3RfZGlzcGxheV9uYW1lOiBcItmF2LPYp9i52K8gIiBjbyAiXCIiOyBuZXh0IH0KICAgIHsgcHJpbnQgfScgL29wdC9jb3Jib3QvY29uZmlnL3RlbmFudC55YW1sID4gL3Zhci9saWIvY29yYm90L2NvbmZpZy90ZW5hbnQueWFtbC5uZXcKICBtdiAvdmFyL2xpYi9jb3Jib3QvY29uZmlnL3RlbmFudC55YW1sLm5ldyAvdmFyL2xpYi9jb3Jib3QvY29uZmlnL3RlbmFudC55YW1sCiAgbG9nICJ0ZW5hbnQgZmlsZSAodGVuYW50IGlkICR0aWQpIgpmaQojIEQtMzYyOiB0aGUgY3VzdG9tZXIncyBvd24gY29uZmlnIChtb2RlbHMueWFtbCBmcm9tICJjb3Jib3Qgc2V0dXAgbW9kZWwiLCB0ZW5hbnQueWFtbCkgd2lucyBvdmVyIHRoZSByZWxlYXNlIGRlZmF1bHRzCmlmIFsgLWQgL3Zhci9saWIvY29yYm90L2NvbmZpZyBdOyB0aGVuIGNwIC1hIC92YXIvbGliL2NvcmJvdC9jb25maWcvLiAvb3B0L2NvcmJvdC9jb25maWcvOyBmaQppbnN0YWxsIC1tIDY0NCAiJEYvY29tcG9zZS55YW1sIiAvb3B0L2NvcmJvdC9kZXBsb3kvY29tcG9zZS55YW1sCmluc3RhbGwgLW0gNzU1ICIkRi9pbml0LXNlY3JldHMuc2giIC9vcHQvY29yYm90L2RlcGxveS9pbml0LXNlY3JldHMuc2gKaW5zdGFsbCAtbSA3NTUgIiRGL2NvcmJvdC11cC5zaCIgL29wdC9jb3Jib3QvYmluL2NvcmJvdC11cC5zaAppbnN0YWxsIC1tIDY0NCAiJEYvY29yYm90LnNlcnZpY2UiIC9ldGMvc3lzdGVtZC9zeXN0ZW0vY29yYm90LnNlcnZpY2UKIyBELTM3NzogdGhlIGRhaWx5IGRhdGFiYXNlIHNuYXBzaG90IGFuZCBgY29yYm90IHJlc3RvcmVgOyBELTQ3MDogYGNvcmJvdCBiYWNrdXAgdGFyZ2V0YCAoYSBjb3B5IG9mZiB0aGUgZGF0YSBkaXNrKQppbnN0YWxsIC1tIDc1NSAiJEYvY29yYm90LWJhY2t1cC5zaCIgIiRGL2NvcmJvdC1yZXN0b3JlLnNoIiAiJEYvY29yYm90LWJhY2t1cC10YXJnZXQuc2giICIkRi9jb3Jib3QtYmFja3VwLW1ldHJpY3Muc2giIC9vcHQvY29yYm90L2Jpbi8KaW5zdGFsbCAtbSA2NDQgIiRGL2NvcmJvdC1iYWNrdXAuc2VydmljZSIgIiRGL2NvcmJvdC1iYWNrdXAudGltZXIiICIkRi9jb3Jib3QtYmFja3VwLW1ldHJpY3Muc2VydmljZSIgIiRGL2NvcmJvdC1iYWNrdXAtbWV0cmljcy50aW1lciIgL2V0Yy9zeXN0ZW1kL3N5c3RlbS8KCmxvZyAiaW1hZ2VzIgp3aGlsZSByZWFkIC1yIHJlZiBpZCBibG9iOyBkbwogIFsgLW4gIiRyZWYiIF0gfHwgY29udGludWUKICBpZiAhIGRvY2tlciBpbWFnZSBpbnNwZWN0ICIkaWQiID4vZGV2L251bGwgMj4mMTsgdGhlbgogICAgenN0ZCAtZGMgIiRSL2ltYWdlcy8kYmxvYiIgfCBkb2NrZXIgbG9hZCB8IHRhaWwgLTEKICBmaQogICMgVGhpcmQtcGFydHkgaW1hZ2VzIGFyZSBwaW5uZWQgYXMgbmFtZUBkaWdlc3QgKGNvbXBvc2UgbmFtZXMgdGhlbSB0aGUgc2FtZSB3YXkpLiBkb2NrZXIgcmVmdXNlcyB0byB0YWcgYSBkaWdlc3QKICAjIHJlZmVyZW5jZSwgc28gdGhlIG5hbWUgYWxvbmUgaXMgdGFnZ2VkIGFuZCB0aGUgY29udGFpbmVyZCBzdG9yZSByZXNvbHZlcyBuYW1lQGRpZ2VzdCBmcm9tIGl0IChhcyBwcm92aXNpb24uc2gpLgogIG5hbWU9IiR7cmVmJSVAKn0iCiAgaWYgWyAiJG5hbWUiICE9ICIkcmVmIiBdICYmIFsgInNoYTI1Njoke3JlZiMjKkBzaGEyNTY6fSIgIT0gIiRpZCIgXTsgdGhlbgogICAgZWNobyAiaW5zdGFsbC1yZWxlYXNlOiBkaWdlc3QgbWlzbWF0Y2ggZm9yICRyZWYgKGltYWdlICRpZCkiID4mMjsgZXhpdCA0CiAgZmkKICBkb2NrZXIgdGFnICIkaWQiICIkbmFtZSIKZG9uZSA8ICIkUi9pbWFnZXMudHh0Igpjb3JlPSIkKGRvY2tlciBpbWFnZSBpbnNwZWN0IC0tZm9ybWF0ICd7ey5JZH19JyAiY29yYm90L3NieC1jb3JlOiRWIiAyPi9kZXYvbnVsbCB8fCB0cnVlKSIKZG9jcz0iJChkb2NrZXIgaW1hZ2UgaW5zcGVjdCAtLWZvcm1hdCAne3suSWR9fScgImNvcmJvdC9zYngtZG9jczokViIgMj4vZGV2L251bGwgfHwgdHJ1ZSkiCmlmIFsgLW4gIiRjb3JlIiBdICYmIFsgLW4gIiRkb2NzIiBdOyB0aGVuCiAgbWtkaXIgLXAgL29wdC9jb3Jib3QvZGVwbG95L3NhbmRib3gKICBwcmludGYgJ3NieC1jb3JlOiBjb3Jib3Qvc2J4LWNvcmVAJXNcbnNieC1kb2NzOiBjb3Jib3Qvc2J4LWRvY3NAJXNcbicgIiRjb3JlIiAiJGRvY3MiID4gL29wdC9jb3Jib3QvZGVwbG95L3NhbmRib3gvaW1hZ2VzLnlhbWwKICAjIEQtMzczOiB0aGUgYnJvd3NlciBzYW5kYm94LCB3aGVuIHRoZSByZWxlYXNlIGNhcnJpZXMgaXQgKGFuIG9sZGVyIHJlbGVhc2UgaGFzIG5vbmU6IHRoZSB3ZWIgdG9vbHMgc3RheSBvZmYpCiAgYnJvd3Nlcj0iJChkb2NrZXIgaW1hZ2UgaW5zcGVjdCAtLWZvcm1hdCAne3suSWR9fScgImNvcmJvdC9zYngtYnJvd3NlcjokViIgMj4vZGV2L251bGwgfHwgdHJ1ZSkiCiAgWyAtbiAiJGJyb3dzZXIiIF0gJiYgcHJpbnRmICdzYngtYnJvd3NlcjogY29yYm90L3NieC1icm93c2VyQCVzXG4nICIkYnJvd3NlciIgPj4gL29wdC9jb3Jib3QvZGVwbG95L3NhbmRib3gvaW1hZ2VzLnlhbWwKICBtY3A9IiQoZG9ja2VyIGltYWdlIGluc3BlY3QgLS1mb3JtYXQgJ3t7LklkfX0nICJjb3Jib3Qvc2J4LW1jcDokViIgMj4vZGV2L251bGwgfHwgdHJ1ZSkiCiAgWyAtbiAiJG1jcCIgXSAmJiBwcmludGYgJ3NieC1tY3A6IGNvcmJvdC9zYngtbWNwQCVzXG4nICIkbWNwIiA+PiAvb3B0L2NvcmJvdC9kZXBsb3kvc2FuZGJveC9pbWFnZXMueWFtbApmaQoKbG9nICJsaWNlbnNlIGZvbGRlciIKIyBELTQzMyAoQTEpOiB0aGUgY29tcG9zZSBtb3VudHMgaXQgYXQgL3J1bi9jb3Jib3QgaW4gb3Vycy1zZXJ2ZXIsIG91cnMtYWRtaW4gYW5kIHRoZSB3b3JrZXJzLCB3aGljaCBydW4gYXMgbm9kZSAoMTAwMCk6CiMgdGhleSByZWFkIHRoZSBtYWNoaW5lIGtleSAoMDYwMCkgYW5kIHJld3JpdGUgdGhlIGxlYXNlLCB0aGUgc3RhdGUgZmlsZSBhbmQgYW4gZXh0ZW5kZWQgbGljZW5zZS4gUHJpdmF0ZSB0byB0aGVtLgpbIC1kICIkTElDIiBdIHx8IHsgZWNobyAiaW5zdGFsbC1yZWxlYXNlOiBubyBsaWNlbnNlIGZvbGRlciAkTElDIiA+JjI7IGV4aXQgMzsgfQpjaG93biAtUiAxMDAwOjEwMDAgIiRMSUMiCmNobW9kIDcwMCAiJExJQyIKCmxvZyAic2V0dGluZ3MiCiMgTElDRU5TRV9ESVIgYW5kIExJQ0VOU0VfU0VSVkVSX1VSTDogdGhlIHJlbGVhc2UgY29tcG9zZSByZXF1aXJlcyBib3RoIGFuZCBoYW5kcyB0aGUgbGljZW5zZSB0byB0aGUgYXBwcyAoRC00MzMpLgojIFdFQl9TRUFSQ0hfVVJMOiB3ZWIuc2VhcmNoJ3MgcHJvdmlkZXIsIHRoZSBzZWFyeG5nIHNlcnZpY2Ugb2YgdGhlIHNhbmRib3ggcHJvZmlsZSAoRC00MTEpLgojIEQtNDA5IChULVA2LTMyKTogcHJvZmlsZXMgdGhlIGN1c3RvbWVyIHR1cm5lZCBvbiAoImNvcmJvdCBzZXR1cCBtb2RlbCIgd3JpdGVzIGVtYmVkIGZvciB0aGUgbG9jYWwgZW1iZWQgc2VydmljZSkKZXh0cmE9IiIKaWYgWyAtZiAvdmFyL2xpYi9jb3Jib3QvY29uZmlnL2NvbXBvc2UtcHJvZmlsZXMuZXh0cmEgXTsgdGhlbgogIGV4dHJhPSIkKHRyIC1jcyAnYS16XG4nICdcbicgPCAvdmFyL2xpYi9jb3Jib3QvY29uZmlnL2NvbXBvc2UtcHJvZmlsZXMuZXh0cmEgfCBncmVwIC14ICdlbWJlZCcgfCBzZWQgJ3MvXi8sLycgfCB0ciAtZCAnXG4nIHx8IHRydWUpIgpmaQp1bWFzayAwNzcKY2F0ID4gL29wdC9jb3Jib3QvZGVwbG95Ly5lbnYgPDxFTlYKT1VSU19WRVJTSU9OPSRWCkNPTVBPU0VfUFJPRklMRVM9c2FuZGJveCRleHRyYQpTQU5EQk9YX01BTkFHRVJfVVJMPWh0dHA6Ly9zYW5kYm94LW1hbmFnZXI6NzA3MApDTEFNQVZfSE9TVD1jbGFtYXYKRUdSRVNTX1BST1hZPWh0dHA6Ly9lZ3Jlc3M6MzEyOApXRUJfU0VBUkNIX1VSTD1odHRwOi8vc2VhcnhuZzo4MDgwCkxJQ0VOU0VfRElSPSRMSUMKTElDRU5TRV9TRVJWRVJfVVJMPSRTRVJWRVIKRU5WCiMgRC0zNjA6IHdpdGhvdXQgaXQgdGhlIHByaW1hcnkgYm90IHNob3dzIG5vIHBhbmVsIHNpZ24taW4gYnV0dG9uIChjb21wb3NlLnlhbWw6IGVtcHR5ID0gbm8gYnV0dG9uKQppZiBbIC1uICIkUEFORUwiIF07IHRoZW4gZWNobyAiQURNSU5fUFVCTElDX1VSTD1odHRwOi8vJFBBTkVML2FkbWluIiA+PiAvb3B0L2NvcmJvdC9kZXBsb3kvLmVudjsgZmkKIyBELTM1ODogdGhlIHBhbmVsJ3MgcG9ydCBvbiBXaW5kb3dzLiBjb21wb3NlLnlhbWwgcHVibGlzaGVzIDgwOyB3aGVuIDgwIGlzIHRha2VuIG9uIFdpbmRvd3MgKElJUyksIGEgc21hbGwgb3ZlcnJpZGUKIyBtYXBzIHRoZSBjaG9zZW4gcG9ydCBvbnRvIENhZGR5J3MgOjgwIGluc3RlYWQsIGFuZCBjb21wb3NlLnlhbWwgc3RheXMgYXMgc2lnbmVkIGluIHRoZSByZWxlYXNlLgppZiBbICIkUE9SVCIgIT0gIjgwIiBdOyB0aGVuCiAgcHJpbnRmICdzZXJ2aWNlczpcbiAgY2FkZHk6XG4gICAgcG9ydHM6ICFvdmVycmlkZSBbIjQ0Mzo0NDMiLCAiJXM6ODAiXVxuJyAiJFBPUlQiID4gL29wdC9jb3Jib3QvZGVwbG95L2NvbXBvc2UucG9ydC55YW1sCiAgZWNobyAnQ09NUE9TRV9GSUxFPWNvbXBvc2UueWFtbDpjb21wb3NlLnBvcnQueWFtbCcgPj4gL29wdC9jb3Jib3QvZGVwbG95Ly5lbnYKZWxzZQogIHJtIC1mIC9vcHQvY29yYm90L2RlcGxveS9jb21wb3NlLnBvcnQueWFtbApmaQpta2RpciAtcCAvdmFyL2xpYi9jb3Jib3QKb2xkPSIkKGNhdCAvdmFyL2xpYi9jb3Jib3QvY3VycmVudC12ZXJzaW9uIDI+L2Rldi9udWxsIHx8IHRydWUpIgppZiBbIC1uICIkb2xkIiBdICYmIFsgIiRvbGQiICE9ICIkViIgXTsgdGhlbiBlY2hvICIkb2xkIiA+IC92YXIvbGliL2NvcmJvdC9wcmV2aW91cy12ZXJzaW9uOyBmaQplY2hvICIkViIgPiAvdmFyL2xpYi9jb3Jib3QvY3VycmVudC12ZXJzaW9uCnN5c3RlbWN0bCBkYWVtb24tcmVsb2FkCnN5c3RlbWN0bCBlbmFibGUgY29yYm90LnNlcnZpY2UgPi9kZXYvbnVsbCAyPiYxCnN5c3RlbWN0bCBlbmFibGUgLS1ub3cgY29yYm90LWJhY2t1cC50aW1lciBjb3Jib3QtYmFja3VwLW1ldHJpY3MudGltZXIgPi9kZXYvbnVsbCAyPiYxCmxvZyAiZG9uZSAkViIK'))

# ---- entry ----
$corbotExit = Invoke-CorbotMain -Resume:$Resume -DistroName $DistroName -DataDir $DataDir -Rest $Rest -ScriptPath $PSCommandPath
if ($PSCommandPath) { exit $corbotExit }  # run from a file (corbot.cmd, resume task): pass the exit code; under iex never close the window

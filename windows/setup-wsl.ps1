<#
.SYNOPSIS
  Prepare WSL2 on this Windows machine for the ~/.shell deploy.

.DESCRIPTION
  Steps (each checks first, so re-running is safe):
    1. Preflight       admin, Windows build, virtualization, network
    2. WSL platform    optional features (reboot + auto-resume if needed), WSL update
    3. WSL config      %UserProfile%\.wslconfig networking mode (mirrored or NAT)
    4. Distro          install, register, Linux user, /etc/wsl.conf (systemd, hostname)
    5. SSH server      openssh-server on -SshPort, key-only, firewall rules, keepalive task
    6. SSH client      per-host ed25519 key in WSL, GitHub host key and access check
    7. Fonts           Nerd Fonts installed per-user on Windows (Windows Terminal draws them)
    8. Hand-off        push ~/.shell from another machine, or clone and deploy inside WSL

  Anything that cannot be automated prints instructions and waits.

  Written for Windows PowerShell 5.1 (built in); also runs under PowerShell 7.
  Kept pure ASCII on purpose: 5.1 reads BOM-less scripts as Windows-1252, so
  status symbols are built from code points instead of literals.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\setup-wsl.ps1

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\setup-wsl.ps1 -DryRun

.EXAMPLE
  .\setup-wsl.ps1 -LinuxUser nicholas -Handoff clone -Tier full
#>
[CmdletBinding()]
param(
  # WSL distribution to install (wsl --list --online for names).
  [string]$Distro = 'Ubuntu-24.04',
  # Linux account to create; defaults to the Windows user name, lowercased.
  [string]$LinuxUser = ($env:USERNAME.ToLower() -replace '[^a-z0-9_-]', ''),
  # Hostname inside WSL; selects zsh/profiles/hosts/<name>.* in ~/.shell.
  [string]$WslHostname = ($env:COMPUTERNAME.ToLower() + '-wsl'),
  # sshd port inside WSL. Not 22, so it never collides with Windows' own OpenSSH server.
  [int]$SshPort = 2222,
  # auto: mirrored on Windows 11 22H2+ with WSL 2.0+, otherwise NAT + port proxy.
  [ValidateSet('auto', 'mirrored', 'nat')][string]$Networking = 'auto',
  # Authorize this GitHub user's public keys (https://github.com/<user>.keys) for inbound ssh. '' disables.
  [string]$GitHubKeysUser = 'njhoffman',
  # Extra public key file(s) to authorize for inbound ssh.
  [string[]]$AuthorizedKeyFile = @(),
  # Also allow inbound ssh on networks Windows classifies as Public.
  [switch]$AllowPublicNetwork,
  # Hand-off: push = print the deploy --host command; clone = clone + deploy inside WSL.
  [ValidateSet('ask', 'push', 'clone', 'none')][string]$Handoff = 'ask',
  [string]$RepoUrl = 'git@github.com:njhoffman/shell.git',
  [ValidateSet('minimal', 'full')][string]$Tier = 'full',
  [switch]$SkipFonts,
  # Report what would change; change nothing.
  [switch]$DryRun,
  # Internal: set when the script relaunches itself (elevation, resume after reboot).
  [switch]$Relaunched
)

Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

# --- constants ------------------------------------------------------------

$Script:TaskName = 'ShellDeploy WSL keepalive'
$Script:FirewallRule = 'ShellDeploy-WSL-SSH'
$Script:RunOnceName = 'ShellDeployWslSetup'
# Hyper-V firewall VM creator id for WSL (documented by Microsoft).
$Script:WslVmCreatorId = '{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}'
$Script:StateDir = Join-Path $env:LOCALAPPDATA 'shell-deploy'
$Script:Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$Script:Log = Join-Path $Script:StateDir "setup-wsl-$($Script:Stamp).log"
$Script:DefaultFonts = @(
  @{ Asset = 'DejaVuSansMono'; Family = 'DejaVuSansM Nerd Font' },
  @{ Asset = 'FiraCode'; Family = 'FiraCode Nerd Font' },
  @{ Asset = 'FiraMono'; Family = 'FiraMono Nerd Font' }
)

# --- ui ---------------------------------------------------------------------

$Script:Sym = @{
  changed = [string][char]0x2713; present = [string][char]0x2713; failed = [string][char]0x2717
  skipped = [string][char]0x25CB; planned = [string][char]0x2192; manual = '!'
  info = [string][char]0x00B7; bar = [string][char]0x2501; bullet = [string][char]0x2022
  pipe = [string][char]0x2502
}
$Script:SymColor = @{
  changed = 'Green'; present = 'DarkGray'; failed = 'Red'; skipped = 'Yellow'
  planned = 'Cyan'; manual = 'Magenta'; info = 'Blue'
}
$Script:Spin = @(0x280B, 0x2819, 0x2839, 0x2838, 0x283C, 0x2834, 0x2826, 0x2827, 0x2807, 0x280F) | ForEach-Object { [string][char]$_ }
$Script:Results = New-Object System.Collections.ArrayList
$Script:Notes = New-Object System.Collections.ArrayList
$Script:Phase = ''
$Script:LabelWidth = 34

function Write-Log([string]$Text) {
  Add-Content -LiteralPath $Script:Log -Value $Text -Encoding UTF8
}

function Write-Rule([string]$Title, [string]$Color = 'Blue') {
  $n = [Math]::Max(3, 76 - $Title.Length)
  Write-Host ''
  Write-Host ("$($Script:Sym.bar)$($Script:Sym.bar) $Title " + ($Script:Sym.bar * $n)) -ForegroundColor $Color
}

function Write-Phase([int]$Index, [int]$Total, [string]$Title) {
  $Script:Phase = $Title
  Write-Rule "[$Index/$Total] $Title"
  Write-Log "`n=== [$Index/$Total] $Title ==="
}

function Write-Mark([string]$Kind, [string]$Label, [string]$Detail = '') {
  Write-Host '  ' -NoNewline
  Write-Host $Script:Sym[$Kind] -NoNewline -ForegroundColor $Script:SymColor[$Kind]
  Write-Host (' ' + $Label.PadRight($Script:LabelWidth) + ' ') -NoNewline
  Write-Host $Detail -ForegroundColor DarkGray
  Write-Log "[$Kind] $Label $Detail"
}

# Record an outcome for the summary and print its status line.
function Add-Result([string]$Kind, [string]$Label, [string]$Detail = '') {
  if ($Kind -ne 'info') {
    [void]$Script:Results.Add([pscustomobject]@{ Kind = $Kind; Phase = $Script:Phase; Label = $Label; Detail = $Detail })
  }
  if ($Kind -eq 'present' -and -not $Detail) { $Detail = 'already in place' }
  Write-Mark $Kind $Label $Detail
}

function Add-Note([string]$Text) { [void]$Script:Notes.Add($Text) }

# A step that needs a human. Prints numbered instructions, then waits for Enter
# (or records it as outstanding when -NoWait).
function Request-Manual([string]$Label, [string[]]$Instructions, [switch]$NoWait) {
  Add-Result 'manual' $Label 'needs you'
  $i = 0
  foreach ($line in $Instructions) {
    $i++
    Write-Host ("      $i. ") -NoNewline -ForegroundColor Magenta
    Write-Host $line
  }
  if ($NoWait -or $DryRun) {
    Add-Note "$Label`: $($Instructions -join ' ')"
    return
  }
  [void](Read-Host '      Press Enter when done')
}

function Write-LogTail([int]$Lines = 8) {
  Get-Content -LiteralPath $Script:Log -Tail $Lines | ForEach-Object {
    Write-Host "      $($Script:Sym.pipe) $_" -ForegroundColor DarkGray
  }
}

# --- process helpers --------------------------------------------------------

# Quote one argument per the Windows CommandLineToArgvW rules.
function ConvertTo-NativeArg([string]$Arg) {
  if ($Arg -eq '') { return '""' }
  if ($Arg -notmatch '[\s"]') { return $Arg }
  $sb = New-Object System.Text.StringBuilder
  [void]$sb.Append('"')
  $bs = 0
  foreach ($ch in $Arg.ToCharArray()) {
    if ($ch -eq '\') { $bs++; continue }
    if ($ch -eq '"') {
      [void]$sb.Append('\' * ($bs * 2 + 1)).Append('"')
    }
    else {
      [void]$sb.Append('\' * $bs).Append($ch)
    }
    $bs = 0
  }
  [void]$sb.Append('\' * ($bs * 2)).Append('"')
  return $sb.ToString()
}

function Join-NativeArgs([string[]]$Arguments) {
  return (($Arguments | ForEach-Object { ConvertTo-NativeArg $_ }) -join ' ')
}

# Run a native command with a spinner; output goes to the log.
# Returns @{ ExitCode; Output } (Output: stdout + stderr text, NULs stripped).
function Invoke-Native {
  param(
    [string]$Label,
    [string]$FilePath,
    [string[]]$Arguments = @(),
    [string]$StdinText = $null,
    [int]$TimeoutSec = 0,
    [switch]$Quiet
  )
  Write-Log "`n--- $Label`n> $FilePath $(Join-NativeArgs $Arguments)"
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $FilePath
  $psi.Arguments = Join-NativeArgs $Arguments
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.RedirectStandardInput = $true
  $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
  $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
  # wsl.exe prints UTF-16 unless told otherwise.
  $psi.EnvironmentVariables['WSL_UTF8'] = '1'

  $p = [System.Diagnostics.Process]::Start($psi)
  $outTask = $p.StandardOutput.ReadToEndAsync()
  $errTask = $p.StandardError.ReadToEndAsync()
  if ($StdinText) { $p.StandardInput.Write($StdinText) }
  $p.StandardInput.Close()

  $sw = [System.Diagnostics.Stopwatch]::StartNew()
  $i = 0
  $timedOut = $false
  while (-not $p.WaitForExit(100)) {
    if (-not $Quiet) {
      $frame = $Script:Spin[$i % $Script:Spin.Count]
      Write-Host ("`r  $frame $Label {0:N1}s" -f $sw.Elapsed.TotalSeconds) -NoNewline -ForegroundColor Cyan
    }
    $i++
    if ($TimeoutSec -gt 0 -and $sw.Elapsed.TotalSeconds -gt $TimeoutSec) {
      try { $p.Kill() } catch { }
      $timedOut = $true
      break
    }
  }
  $p.WaitForExit()
  if (-not $Quiet) { Write-Host ("`r" + (' ' * ($Label.Length + 16)) + "`r") -NoNewline }
  $out = ($outTask.Result + $errTask.Result) -replace "`0", ''
  Write-Log $out
  $code = if ($timedOut) { -1 } else { $p.ExitCode }
  return @{ ExitCode = $code; Output = $out; Seconds = $sw.Elapsed.TotalSeconds; TimedOut = $timedOut }
}

# Run a native command as a recorded task: changed on success, failed otherwise.
function Invoke-Task {
  param([string]$Label, [string]$FilePath, [string[]]$Arguments = @(), [int[]]$OkCodes = @(0), [int]$TimeoutSec = 0)
  if ($DryRun) {
    Add-Result 'planned' $Label "would run: $FilePath $(Join-NativeArgs $Arguments)"
    return $true
  }
  $r = Invoke-Native -Label $Label -FilePath $FilePath -Arguments $Arguments -TimeoutSec $TimeoutSec
  if ($OkCodes -contains $r.ExitCode) {
    Add-Result 'changed' $Label ('{0:N1}s' -f $r.Seconds)
    return $true
  }
  $why = if ($r.TimedOut) { "timed out after ${TimeoutSec}s" } else { "exit $($r.ExitCode)" }
  Add-Result 'failed' $Label $why
  Write-LogTail 8
  return $false
}

# Run a PowerShell action as a recorded task.
function Invoke-Action([string]$Label, [scriptblock]$Action, [string]$Detail = '') {
  if ($DryRun) {
    Add-Result 'planned' $Label $Detail
    return $true
  }
  try {
    $out = & $Action
    if ($out) { Write-Log ($out | Out-String) }
    Add-Result 'changed' $Label $Detail
    return $true
  }
  catch {
    Write-Log $_.Exception.ToString()
    Add-Result 'failed' $Label $_.Exception.Message
    return $false
  }
}

function Get-WslText([string[]]$Arguments) {
  $r = Invoke-Native -Label 'wsl' -FilePath 'wsl.exe' -Arguments $Arguments -Quiet -TimeoutSec 120
  return $r
}

# Windows path -> path inside WSL (default /mnt automount root).
function ConvertTo-WslPath([string]$WindowsPath) {
  $full = [System.IO.Path]::GetFullPath($WindowsPath)
  if ($full -notmatch '^([A-Za-z]):\\(.*)$') { throw "not a drive path: $full" }
  return '/mnt/' + $Matches[1].ToLower() + '/' + ($Matches[2] -replace '\\', '/')
}

# Bash preamble for scripts run inside the distro. Lines starting with
# "@<kind> label|detail" become recorded results (see Invoke-WslScript).
$Script:BashPreamble = @'
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
changed() { printf '@changed %s|%s\n' "$1" "${2:-}"; }
present() { printf '@present %s|%s\n' "$1" "${2:-}"; }
skipped() { printf '@skipped %s|%s\n' "$1" "${2:-}"; }
failed()  { printf '@failed %s|%s\n' "$1" "${2:-}"; }
info()    { printf '@info %s|%s\n' "$1" "${2:-}"; }
'@

# Run a bash script inside the distro. The script is written (LF endings) to
# the state dir and executed via its /mnt path, which avoids every layer of
# PowerShell -> wsl.exe -> bash quoting. Returns $true on exit 0; the output
# lines are left in $Script:WslOut for callers that read markers from them.
function Invoke-WslScript {
  param(
    [string]$Label,
    [string]$Body,
    [string]$User = 'root',
    [string[]]$ScriptArgs = @(),
    [string]$StdinText = $null,
    [int]$TimeoutSec = 900
  )
  $Script:WslOut = @()
  if ($DryRun) {
    Add-Result 'planned' $Label "would run as $User in $Distro"
    return $true
  }
  $file = Join-Path $Script:StateDir ("wsl-" + ($Label -replace '[^A-Za-z0-9]+', '-').ToLower() + '.sh')
  $text = ($Script:BashPreamble + "`n" + $Body) -replace "`r`n", "`n"
  [System.IO.File]::WriteAllText($file, $text, (New-Object System.Text.UTF8Encoding($false)))
  $wslArgs = @('-d', $Distro, '-u', $User, '--exec', 'bash', (ConvertTo-WslPath $file)) + $ScriptArgs
  $r = Invoke-Native -Label $Label -FilePath 'wsl.exe' -Arguments $wslArgs -StdinText $StdinText -TimeoutSec $TimeoutSec
  $Script:WslOut = @($r.Output -split "`n" | ForEach-Object { $_.TrimEnd("`r") })
  $reported = $false
  foreach ($line in ($r.Output -split "`n")) {
    if ($line -match '^@(changed|present|skipped|failed|info) ([^|]*)\|(.*)$') {
      Add-Result $Matches[1] $Matches[2] $Matches[3].Trim()
      $reported = $true
    }
  }
  if ($r.ExitCode -ne 0) {
    $why = if ($r.TimedOut) { "timed out after ${TimeoutSec}s" } else { "exit $($r.ExitCode)" }
    Add-Result 'failed' $Label $why
    Write-LogTail 8
    return $false
  }
  if (-not $reported) { Add-Result 'changed' $Label ('{0:N1}s' -f $r.Seconds) }
  return $true
}

# --- small utilities --------------------------------------------------------

function Test-Admin {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Re-create the command line for a relaunch (elevation, RunOnce resume).
function Get-RelaunchArgs {
  $list = New-Object System.Collections.ArrayList
  [void]$list.AddRange(@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath))
  foreach ($k in $Script:BoundParams.Keys) {
    if ($k -eq 'Relaunched') { continue }
    $v = $Script:BoundParams[$k]
    if ($v -is [System.Management.Automation.SwitchParameter]) {
      if ($v.IsPresent) { [void]$list.Add("-$k") }
    }
    elseif ($v -is [array]) {
      [void]$list.Add("-$k")
      [void]$list.Add(($v -join ','))
    }
    else {
      [void]$list.Add("-$k")
      [void]$list.Add([string]$v)
    }
  }
  [void]$list.Add('-Relaunched')
  return [string[]]$list.ToArray()
}

# Merge key=value pairs into one [section] of an INI text, preserving the
# rest. Returns @{ Text; Changed }.
function Merge-IniSection([string]$Text, [string]$Section, [hashtable]$Values) {
  $lines = New-Object System.Collections.ArrayList
  if ($Text) { [void]$lines.AddRange([string[]]($Text -split "`r?`n")) }
  while ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') { $lines.RemoveAt($lines.Count - 1) }
  $changed = $false
  $start = -1
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match "^\s*\[\s*$([regex]::Escape($Section))\s*\]\s*$") { $start = $i; break }
  }
  if ($start -lt 0) {
    if ($lines.Count -gt 0) { [void]$lines.Add('') }
    [void]$lines.Add("[$Section]")
    $start = $lines.Count - 1
    $changed = $true
  }
  foreach ($key in ($Values.Keys | Sort-Object)) {
    $want = "$key=$($Values[$key])"
    $end = $lines.Count
    for ($i = $start + 1; $i -lt $lines.Count; $i++) {
      if ($lines[$i] -match '^\s*\[') { $end = $i; break }
    }
    $found = -1
    for ($i = $start + 1; $i -lt $end; $i++) {
      if ($lines[$i] -match "^\s*$([regex]::Escape($key))\s*=") { $found = $i; break }
    }
    if ($found -ge 0) {
      if ($lines[$found].Trim() -ne $want) { $lines[$found] = $want; $changed = $true }
    }
    else {
      $insert = $end
      while ($insert -gt $start + 1 -and $lines[$insert - 1] -eq '') { $insert-- }
      $lines.Insert($insert, $want)
      $changed = $true
    }
  }
  return @{ Text = (($lines -join "`r`n") + "`r`n"); Changed = $changed }
}

function Read-FontManifest {
  $path = Join-Path $PSScriptRoot '..\manifest\fonts.txt'
  if (-not (Test-Path -LiteralPath $path)) { return $Script:DefaultFonts }
  $fonts = @()
  foreach ($line in Get-Content -LiteralPath $path) {
    if ($line -match '^\s*(#|$)') { continue }
    $parts = $line -split "`t+", 2
    if ($parts.Count -eq 2) { $fonts += @{ Asset = $parts[0].Trim(); Family = $parts[1].Trim() } }
  }
  return $fonts
}

function Get-WslVersion {
  $r = Get-WslText @('--version')
  if ($r.ExitCode -eq 0 -and $r.Output -match '(?m)^\s*WSL[^:]*:\s*([0-9]+(\.[0-9]+)+)') { return [version]$Matches[1] }
  return $null
}

function Get-InstalledDistros {
  $r = Get-WslText @('--list', '--quiet')
  if ($r.ExitCode -ne 0) { return @() }
  return @($r.Output -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

# --- steps --------------------------------------------------------------------

function Step-Preflight {
  $build = [Environment]::OSVersion.Version.Build
  $Script:WinBuild = $build
  if ($build -lt 19041) {
    Add-Result 'failed' 'windows build' "$build; WSL2 needs 19041 (Windows 10 2004) or later"
    return $false
  }
  Add-Result 'present' 'windows build' "$build$(if ($build -ge 22621) { ' (Windows 11 22H2+)' })"

  if (Test-Admin) { Add-Result 'present' 'administrator' 'elevated' }
  else { Add-Result 'failed' 'administrator' 'not elevated'; return $false }

  $cs = Get-CimInstance Win32_ComputerSystem
  $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
  if ($cs.HypervisorPresent) {
    Add-Result 'present' 'virtualization' 'hypervisor running'
  }
  elseif ($cpu.VirtualizationFirmwareEnabled) {
    Add-Result 'present' 'virtualization' 'enabled in firmware'
  }
  else {
    Request-Manual 'virtualization' @(
      'Reboot into the BIOS/UEFI setup (usually Del, F2 or F10 at boot).',
      'Enable Intel VT-x / AMD-V (often "SVM Mode") under CPU or Advanced settings.',
      'Save, boot Windows, and re-run this script.'
    ) -NoWait
    return $false
  }

  try {
    [void](Invoke-WebRequest -Uri 'https://api.github.com' -Method Head -UseBasicParsing -TimeoutSec 15)
    Add-Result 'present' 'network' 'github.com reachable'
  }
  catch {
    Add-Result 'failed' 'network' 'cannot reach api.github.com'
    return $false
  }
  return $true
}

function Step-Platform {
  $features = @('Microsoft-Windows-Subsystem-Linux', 'VirtualMachinePlatform')
  $pending = $false
  foreach ($f in $features) {
    $state = (Get-WindowsOptionalFeature -Online -FeatureName $f).State
    switch ($state) {
      'Enabled' { Add-Result 'present' $f 'enabled' }
      'EnablePending' { Add-Result 'present' $f 'enabled, reboot pending'; $pending = $true }
      default {
        $ok = Invoke-Action $f { Enable-WindowsOptionalFeature -Online -FeatureName $f -All -NoRestart | Out-Null } 'enabled'
        if (-not $ok) { return $false }
        if (-not $DryRun) { $pending = $true }
      }
    }
  }

  if ($pending) {
    $cmd = 'powershell.exe ' + (Join-NativeArgs (Get-RelaunchArgs))
    Set-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce' -Name $Script:RunOnceName -Value $cmd
    Add-Result 'changed' 'resume after reboot' 'setup continues at next logon'
    Write-Host ''
    $answer = Read-Host '  A reboot is required to finish enabling WSL. Reboot now? [Y/n]'
    if ($answer -eq '' -or $answer -match '^[Yy]') { Restart-Computer -Force }
    Add-Note 'Reboot Windows; setup resumes automatically when you log back in.'
    $Script:StopAfterPhase = $true
    return $true
  }

  # Inbox WSL has no --version; the Store build is needed for mirrored
  # networking and --install --no-launch.
  $before = Get-WslVersion
  if ($DryRun) {
    Add-Result 'planned' 'wsl --update' "would update$(if ($before) { " from $before" } else { ' to the Store build' })"
  }
  else {
    $r = Invoke-Native -Label 'wsl --update' -FilePath 'wsl.exe' -Arguments @('--update') -TimeoutSec 900
    $after = Get-WslVersion
    if ($r.ExitCode -ne 0) {
      Add-Result $(if ($after) { 'skipped' } else { 'failed' }) 'wsl --update' "exit $($r.ExitCode)"
      if (-not $after) { Write-LogTail 6; return $false }
    }
    elseif ($before -and $after -and $after -eq $before) { Add-Result 'present' 'wsl' "$after (latest)" }
    else { Add-Result 'changed' 'wsl' "$(if ($before) { "$before -> " })$after" }
    $before = $after
  }
  $Script:WslVersion = $before
  if (-not $DryRun) {
    $r = Get-WslText @('--set-default-version', '2')
    if ($r.ExitCode -eq 0) { Add-Result 'present' 'default version' 'WSL 2' }
  }
  return $true
}

function Step-WslConfig {
  $mode = $Networking
  if ($mode -eq 'auto') {
    $supportsMirrored = $Script:WinBuild -ge 22621 -and $Script:WslVersion -and $Script:WslVersion -ge [version]'2.0.0'
    $mode = if ($supportsMirrored) { 'mirrored' } else { 'nat' }
  }
  $Script:NetMode = $mode
  Add-Result 'info' 'networking' $(if ($mode -eq 'mirrored') { 'mirrored: WSL shares the host IP' } else { 'NAT: port proxy to the WSL VM' })

  $path = Join-Path $env:USERPROFILE '.wslconfig'
  $current = if (Test-Path -LiteralPath $path) { [System.IO.File]::ReadAllText($path) } else { '' }
  $merged = Merge-IniSection $current 'wsl2' @{ networkingMode = $mode }
  if (-not $merged.Changed) {
    Add-Result 'present' '.wslconfig' "networkingMode=$mode"
    return $true
  }
  $ok = Invoke-Action '.wslconfig' {
    if (Test-Path -LiteralPath $path) { Copy-Item -LiteralPath $path "$path.bak-$($Script:Stamp)" }
    [System.IO.File]::WriteAllText($path, $merged.Text, (New-Object System.Text.UTF8Encoding($false)))
  } "networkingMode=$mode"
  if ($ok -and -not $DryRun) { $Script:NeedShutdown = $true }
  return $ok
}

function Step-Distro {
  if ((Get-InstalledDistros) -notcontains $Distro) {
    if (-not (Invoke-Task "install $Distro" 'wsl.exe' @('--install', '-d', $Distro, '--no-launch') -TimeoutSec 1800)) { return $false }
    if (-not $DryRun -and (Get-InstalledDistros) -notcontains $Distro) {
      # Store-packaged distros register on first launch. `install --root`
      # registers without the interactive new-user prompt.
      $launcher = Get-Command ($Distro.ToLower() -replace '[^a-z0-9]', '') -ErrorAction SilentlyContinue
      if ($launcher) {
        [void](Invoke-Task "register $Distro" $launcher.Source @('install', '--root') -TimeoutSec 900)
      }
      else {
        [void](Invoke-Task "register $Distro" 'wsl.exe' @('-d', $Distro, '-u', 'root', '--exec', 'true') -TimeoutSec 900)
      }
    }
    if (-not $DryRun -and (Get-InstalledDistros) -notcontains $Distro) {
      Request-Manual "register $Distro" @(
        "Open '$Distro' from the Start menu once and let it finish installing.",
        'If it asks for a user name and password, enter any; this script manages the account.',
        'Close that window.'
      )
      if ((Get-InstalledDistros) -notcontains $Distro) {
        Add-Result 'failed' $Distro 'still not registered'
        return $false
      }
    }
  }
  else {
    Add-Result 'present' $Distro 'registered'
  }
  if ($DryRun -and (Get-InstalledDistros) -notcontains $Distro) {
    Add-Result 'planned' "user $LinuxUser" 'would create, add to sudo, set password'
    Add-Result 'planned' '/etc/wsl.conf' "would set systemd=true, default=$LinuxUser, hostname=$WslHostname, appendWindowsPath=false"
    return $true
  }

  # Linux user. The password goes over stdin, never to disk or argv.
  $userScript = @'
u=$1
if id -u "$u" >/dev/null 2>&1; then
  present "user $u" "exists"
else
  useradd -m -s /bin/bash -G sudo "$u"
  changed "user $u" "created, in sudo group"
fi
status=$(passwd -S "$u" | awk '{print $2}')
[ "$status" = P ] && echo "@info password|set" || echo "NEEDS_PASSWORD"
'@
  if (-not (Invoke-WslScript "user $LinuxUser" $userScript -ScriptArgs @($LinuxUser) -TimeoutSec 300)) { return $false }
  if ($Script:WslOut -contains 'NEEDS_PASSWORD') {
    $pw = $null
    while (-not $pw) {
      $a = Read-Host "  Password for $LinuxUser (Linux sudo)" -AsSecureString
      $b = Read-Host '  Repeat password' -AsSecureString
      $pa = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($a))
      $pb = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($b))
      if ($pa -and $pa -ceq $pb) { $pw = $pa } else { Write-Host '  Passwords empty or different; try again.' -ForegroundColor Yellow }
    }
    $pwScript = 'tr -d "\r" | chpasswd && changed "password" "set for $1"'
    $ok = Invoke-WslScript 'set password' $pwScript -ScriptArgs @($LinuxUser) -StdinText "$LinuxUser`:$pw`n"
    $pw = $null; $pa = $null; $pb = $null
    if (-not $ok) { return $false }
  }

  # /etc/wsl.conf: systemd (sshd runs as a service), default user, hostname,
  # and no Windows PATH (env/paths.sh adds back the few dirs it needs).
  $confScript = @'
python3 - "$1" "$2" <<'PY'
import configparser, os, shutil, sys, time
path = '/etc/wsl.conf'
cfg = configparser.ConfigParser()
cfg.optionxform = str
cfg.read(path)
want = {
    'boot': {'systemd': 'true'},
    'user': {'default': sys.argv[1]},
    'network': {'hostname': sys.argv[2], 'generateHosts': 'true'},
    'interop': {'appendWindowsPath': 'false'},
}
changes = []
for section, kv in want.items():
    if not cfg.has_section(section):
        cfg.add_section(section)
    for k, v in kv.items():
        if cfg.get(section, k, fallback=None) != v:
            cfg.set(section, k, v)
            changes.append(f'{k}={v}')
if changes:
    if os.path.exists(path):
        shutil.copy2(path, path + time.strftime('.bak-%Y%m%d-%H%M%S'))
    with open(path, 'w') as f:
        cfg.write(f)
    print('@changed /etc/wsl.conf|' + ' '.join(changes))
    print('RESTART_NEEDED')
else:
    print('@present /etc/wsl.conf|systemd, default user, hostname, no Windows PATH')
PY
'@
  if (-not (Invoke-WslScript 'wsl.conf' $confScript -ScriptArgs @($LinuxUser, $WslHostname))) { return $false }
  if (-not $DryRun -and ($Script:WslOut -contains 'RESTART_NEEDED' -or $Script:NeedShutdown)) {
    if (-not (Invoke-Task 'restart WSL' 'wsl.exe' @('--shutdown'))) { return $false }
    $Script:NeedShutdown = $false
  }

  $sysd = @'
state=$(systemctl is-system-running 2>/dev/null || true)
case $state in
  running|degraded) present "systemd" "$state" ;;
  *) failed "systemd" "${state:-not running}"; exit 1 ;;
esac
'@
  return (Invoke-WslScript 'systemd' $sysd -TimeoutSec 120)
}

function Get-InboundKeys {
  $keys = New-Object System.Collections.ArrayList
  if ($GitHubKeysUser) {
    try {
      $resp = Invoke-WebRequest -Uri "https://github.com/$GitHubKeysUser.keys" -UseBasicParsing -TimeoutSec 20
      $gh = @($resp.Content -split "`n" | Where-Object { $_ -match '^(ssh|ecdsa|sk)-' })
      foreach ($k in $gh) { [void]$keys.Add($k.Trim()) }
      Add-Result 'info' 'github keys' "$($gh.Count) from github.com/$GitHubKeysUser.keys"
    }
    catch { Add-Result 'skipped' 'github keys' "could not fetch github.com/$GitHubKeysUser.keys" }
  }
  $files = @($AuthorizedKeyFile) + @(Get-ChildItem -Path (Join-Path $env:USERPROFILE '.ssh') -Filter '*.pub' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
  foreach ($f in $files) {
    if ($f -and (Test-Path -LiteralPath $f)) {
      foreach ($k in Get-Content -LiteralPath $f) { if ($k -match '^(ssh|ecdsa|sk)-') { [void]$keys.Add($k.Trim()) } }
    }
  }
  return @($keys | Select-Object -Unique)
}

function Step-SshServer {
  $keys = Get-InboundKeys
  if ($keys.Count -eq 0 -and -not $DryRun) {
    Request-Manual 'inbound key' @(
      'sshd is key-only and no public key was found (GitHub, %UserProfile%\.ssh\*.pub, -AuthorizedKeyFile).',
      'Paste the public key of the machine you will ssh from (one line, starts with ssh-ed25519 or ssh-rsa).'
    ) -NoWait
    $k = Read-Host '      Public key'
    if ($k -match '^(ssh|ecdsa|sk)-') { $keys = @($k.Trim()) }
    else { Add-Result 'failed' 'inbound key' 'none provided'; return $false }
  }

  $sshScript = @'
user=$1 port=$2
if dpkg-query -W -f='${db:Status-Status}' openssh-server 2>/dev/null | grep -qx installed; then
  present "openssh-server" "installed"
else
  apt-get update -qq
  apt-get install -y -qq openssh-server >/dev/null
  changed "openssh-server" "installed"
fi

conf=/etc/ssh/sshd_config.d/10-shell-deploy.conf
want="# Managed by provision windows/setup-wsl.ps1
Port $port
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
AllowUsers $user"
restart=0
if [ "$(cat "$conf" 2>/dev/null)" = "$want" ]; then
  present "sshd config" "port $port, keys only"
else
  printf '%s\n' "$want" >"$conf"
  changed "sshd config" "port $port, keys only, AllowUsers $user"
  restart=1
fi
install -d -m 755 /run/sshd   # sshd -t refuses to run without it
sshd -t

# Ubuntu socket-activates sshd on :22 (ssh.socket), which ignores Port.
# Run the plain service so the config above applies.
if systemctl is-enabled ssh.socket >/dev/null 2>&1; then
  systemctl disable --now ssh.socket >/dev/null 2>&1
  changed "ssh.socket" "disabled (socket activation ignores Port)"
  restart=1
fi
if ! systemctl is-enabled ssh.service >/dev/null 2>&1; then
  systemctl enable ssh.service >/dev/null 2>&1
  changed "ssh.service" "enabled"
fi
if [ $restart = 1 ] || ! systemctl is-active ssh.service >/dev/null 2>&1; then
  systemctl restart ssh.service
  changed "sshd" "listening on $port"
else
  present "sshd" "listening on $port"
fi

home=$(getent passwd "$user" | cut -d: -f6)
install -d -m 700 -o "$user" -g "$user" "$home/.ssh"
ak="$home/.ssh/authorized_keys"
touch "$ak"
added=0
while IFS= read -r key; do
  [ -n "$key" ] || continue
  key=${key%$'\r'}
  grep -qxF "$key" "$ak" || { printf '%s\n' "$key" >>"$ak"; added=$((added + 1)); }
done
chown "$user:$user" "$ak"
chmod 600 "$ak"
if [ $added -gt 0 ]; then changed "authorized_keys" "$added key(s) added"; else present "authorized_keys" "$(wc -l <"$ak") key(s)"; fi
'@
  $stdin = ($keys -join "`n") + "`n"
  if (-not (Invoke-WslScript 'ssh server' $sshScript -ScriptArgs @($LinuxUser, [string]$SshPort) -StdinText $stdin)) { return $false }

  # Windows Firewall (both modes) and, for mirrored, the Hyper-V firewall
  # that sits in front of the WSL VM.
  $profiles = if ($AllowPublicNetwork) { @('Domain', 'Private', 'Public') } else { @('Domain', 'Private') }
  $rule = Get-NetFirewallRule -Name $Script:FirewallRule -ErrorAction SilentlyContinue
  if ($rule -and (($rule | Get-NetFirewallPortFilter).LocalPort -eq [string]$SshPort)) {
    Add-Result 'present' 'windows firewall' "TCP $SshPort inbound"
  }
  else {
    $ok = Invoke-Action 'windows firewall' {
      if ($rule) { Remove-NetFirewallRule -Name $Script:FirewallRule }
      New-NetFirewallRule -Name $Script:FirewallRule -DisplayName "WSL sshd ($Distro, TCP $SshPort)" -Direction Inbound `
        -Protocol TCP -LocalPort $SshPort -Action Allow -Profile $profiles | Out-Null
    } "TCP $SshPort inbound ($($profiles -join ', '))"
    if (-not $ok) { return $false }
  }

  if ($Script:NetMode -eq 'mirrored') {
    if (-not (Get-Command New-NetFirewallHyperVRule -ErrorAction SilentlyContinue)) {
      Add-Result 'skipped' 'hyper-v firewall' 'cmdlets unavailable on this build'
    }
    elseif (Get-NetFirewallHyperVRule -Name $Script:FirewallRule -ErrorAction SilentlyContinue) {
      Add-Result 'present' 'hyper-v firewall' "TCP $SshPort inbound"
    }
    else {
      $ok = Invoke-Action 'hyper-v firewall' {
        New-NetFirewallHyperVRule -Name $Script:FirewallRule -DisplayName "WSL sshd (TCP $SshPort)" -Direction Inbound `
          -VMCreatorId $Script:WslVmCreatorId -Protocol TCP -LocalPorts $SshPort -Action Allow | Out-Null
      } "TCP $SshPort inbound"
      if (-not $ok) { return $false }
    }
  }

  if (-not (Install-KeepaliveTask)) { return $false }
  return (Test-SshReachable)
}

# The WSL VM stops when no Windows process is attached, systemd or not. A
# logon task keeps one attached (and, under NAT, re-points the port proxy at
# the VM's new address, which changes every boot).
function Install-KeepaliveTask {
  $scriptPath = Join-Path $Script:StateDir 'wsl-keepalive.ps1'
  $body = @"
# Generated by setup-wsl.ps1. Keeps $Distro running so sshd stays reachable.
`$ErrorActionPreference = 'Continue'
`$env:WSL_UTF8 = '1'
`$mode = '$($Script:NetMode)'
if (`$mode -eq 'nat') {
  `$ip = (wsl.exe -d '$Distro' -u root --exec hostname -I) -split '\s+' | Where-Object { `$_ -match '^\d+\.\d+\.\d+\.\d+$' } | Select-Object -First 1
  if (`$ip) {
    netsh interface portproxy delete v4tov4 listenport=$SshPort listenaddress=0.0.0.0 2>`$null | Out-Null
    netsh interface portproxy add v4tov4 listenport=$SshPort listenaddress=0.0.0.0 connectport=$SshPort connectaddress=`$ip | Out-Null
  }
}
wsl.exe -d '$Distro' -u root --exec sleep infinity
"@
  $current = if (Test-Path -LiteralPath $scriptPath) { [System.IO.File]::ReadAllText($scriptPath) } else { '' }
  $task = Get-ScheduledTask -TaskName $Script:TaskName -ErrorAction SilentlyContinue
  if ($current -eq $body -and $task) {
    Add-Result 'present' 'keepalive task' "at logon$(if ($Script:NetMode -eq 'nat') { ', refreshes port proxy' })"
  }
  else {
    $ok = Invoke-Action 'keepalive task' {
      [System.IO.File]::WriteAllText($scriptPath, $body, (New-Object System.Text.UTF8Encoding($true)))
      $action = New-ScheduledTaskAction -Execute 'powershell.exe' `
        -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$scriptPath`""
      $trigger = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
      # Port proxy changes need elevation; mirrored mode does not.
      $level = if ($Script:NetMode -eq 'nat') { 'Highest' } else { 'Limited' }
      $principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel $level
      $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew
      Register-ScheduledTask -TaskName $Script:TaskName -Action $action -Trigger $trigger -Principal $principal `
        -Settings $settings -Force | Out-Null
    } "at logon$(if ($Script:NetMode -eq 'nat') { ', refreshes port proxy' })"
    if (-not $ok) { return $false }
  }
  if (-not $DryRun) {
    $t = Get-ScheduledTask -TaskName $Script:TaskName
    if ($t.State -ne 'Running') {
      Start-ScheduledTask -TaskName $Script:TaskName
      Start-Sleep -Seconds 5
      Add-Result 'changed' 'keepalive' 'started'
    }
    else { Add-Result 'present' 'keepalive' 'running' }
  }
  Add-Note "sshd is reachable while you are logged into Windows (the keepalive task starts at logon)."
  return $true
}

function Get-SshBanner([string]$HostName, [int]$Port) {
  $client = New-Object System.Net.Sockets.TcpClient
  try {
    $iar = $client.BeginConnect($HostName, $Port, $null, $null)
    if (-not $iar.AsyncWaitHandle.WaitOne(5000)) { return $null }
    $client.EndConnect($iar)
    $stream = $client.GetStream()
    $stream.ReadTimeout = 5000
    $reader = New-Object System.IO.StreamReader($stream)
    return $reader.ReadLine()
  }
  catch { return $null }
  finally { $client.Close() }
}

function Get-LanAddresses {
  return @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.)' -and $_.InterfaceAlias -notmatch 'vEthernet|Loopback' } |
    Select-Object -ExpandProperty IPAddress)
}

function Test-SshReachable {
  if ($DryRun) { Add-Result 'planned' 'ssh reachable' "would test port $SshPort"; return $true }
  $banner = Get-SshBanner '127.0.0.1' $SshPort
  if ($banner -match '^SSH-') { Add-Result 'present' "ssh localhost:$SshPort" $banner; $ok = $true }
  else { Add-Result 'failed' "ssh localhost:$SshPort" 'no SSH banner'; $ok = $false }
  # Reaching our own LAN address from this host is not guaranteed in mirrored
  # mode even when other machines can connect, so a miss here is informational.
  foreach ($t in (Get-LanAddresses)) {
    $banner = Get-SshBanner $t $SshPort
    if ($banner -match '^SSH-') { Add-Result 'present' "ssh $t`:$SshPort" 'answers on LAN address' }
    else { Add-Result 'info' "ssh $t`:$SshPort" 'no answer from this host; verify from another machine' }
  }
  $lan = Get-LanAddresses | Select-Object -First 1
  if ($lan) {
    $Script:SshConfigSnippet = @"
Host $WslHostname
  HostName $lan
  Port $SshPort
  User $LinuxUser
"@
  }
  return $ok
}

function Step-SshClient {
  $clientScript = @'
k="$HOME/.ssh/id_ed25519"
install -d -m 700 "$HOME/.ssh"
if [ -f "$k" ]; then
  present "ssh key" "$k"
else
  ssh-keygen -q -t ed25519 -N '' -C "$(id -un)@$(hostname)" -f "$k"
  changed "ssh key" "generated $k"
fi
if ssh-keygen -F github.com >/dev/null 2>&1; then
  present "github.com host key" "known_hosts"
else
  ssh-keyscan -t ed25519 github.com 2>/dev/null >>"$HOME/.ssh/known_hosts"
  changed "github.com host key" "added to known_hosts"
fi
echo "PUBKEY $(cat "$k.pub")"
if ssh -T -o BatchMode=yes git@github.com 2>&1 | grep -q 'successfully authenticated'; then
  echo "@present github access|key accepted"
else
  echo "GITHUB_DENIED"
fi
'@
  if (-not (Invoke-WslScript 'ssh client' $clientScript -User $LinuxUser -TimeoutSec 120)) { return $false }
  if ($DryRun) { return $true }
  $pub = ($Script:WslOut | Where-Object { $_ -like 'PUBKEY *' } | Select-Object -Last 1) -replace '^PUBKEY ', ''
  $Script:WslPubKey = $pub
  $Script:GitHubOk = -not ($Script:WslOut -contains 'GITHUB_DENIED')
  if (-not $Script:GitHubOk) {
    try { Set-Clipboard -Value $pub } catch { }
    $wait = ($Handoff -eq 'clone')
    Request-Manual 'github access' @(
      'Open https://github.com/settings/ssh/new',
      "Title: $WslHostname. Key (already on your clipboard):",
      $pub,
      'Click "Add SSH key".'
    ) -NoWait:(-not $wait)
    if ($wait) {
      $check = 'if ssh -T -o BatchMode=yes git@github.com 2>&1 | grep -q "successfully authenticated"; then present "github access" "key accepted"; else failed "github access" "key not accepted yet"; exit 1; fi'
      $Script:GitHubOk = Invoke-WslScript 'github access' $check -User $LinuxUser -TimeoutSec 60
    }
  }
  return $true
}

function Step-Fonts {
  if ($SkipFonts) { Add-Result 'skipped' 'nerd fonts' '-SkipFonts'; return $true }
  Add-Type -AssemblyName System.Drawing
  $installed = @((New-Object System.Drawing.Text.InstalledFontCollection).Families | ForEach-Object { $_.Name })
  $userFonts = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
  $regPath = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
  $any = $false
  $ok = $true
  foreach ($font in (Read-FontManifest)) {
    if ($installed -contains $font.Family) { Add-Result 'present' $font.Family 'installed'; continue }
    $r = Invoke-Action $font.Family {
      $tmp = Join-Path $env:TEMP "nerd-$($font.Asset)-$($Script:Stamp)"
      New-Item -ItemType Directory -Force -Path $tmp | Out-Null
      $zip = Join-Path $tmp "$($font.Asset).zip"
      Invoke-WebRequest -Uri "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/$($font.Asset).zip" -OutFile $zip -UseBasicParsing
      Expand-Archive -LiteralPath $zip -DestinationPath $tmp -Force
      New-Item -ItemType Directory -Force -Path $userFonts | Out-Null
      if (-not (Test-Path $regPath)) { New-Item -Path $regPath -Force | Out-Null }
      foreach ($f in Get-ChildItem -Path $tmp -Include '*.ttf', '*.otf' -Recurse) {
        $dest = Join-Path $userFonts $f.Name
        Copy-Item -LiteralPath $f.FullName -Destination $dest -Force
        $kind = if ($f.Extension -eq '.otf') { 'OpenType' } else { 'TrueType' }
        Set-ItemProperty -Path $regPath -Name "$($f.BaseName) ($kind)" -Value $dest
      }
      Remove-Item -LiteralPath $tmp -Recurse -Force
    } 'per-user install'
    if ($r) { $any = $true } else { $ok = $false }
  }
  if ($any -and -not $DryRun) {
    Add-Note 'Windows Terminal: Settings > Profiles > Ubuntu-24.04 > Appearance > Font face: "FiraCode Nerd Font Mono" (restart Terminal first so it sees the new fonts).'
  }
  elseif (-not $DryRun) {
    Add-Note 'Windows Terminal font: set the Ubuntu profile to a Nerd Font (Settings > Profiles > Appearance) if it is not already.'
  }
  return $ok
}

function Step-Handoff {
  $choice = $Handoff
  if ($choice -eq 'ask' -and -not $DryRun) {
    Write-Host ''
    Write-Host '  How should ~/.shell get into WSL?' -ForegroundColor White
    Write-Host '    [P] Push from a machine that already has it (deploy --host)'
    Write-Host '    [C] Clone from GitHub here and run deploy now'
    Write-Host '    [S] Skip for now'
    $a = Read-Host '  Choice [P/c/s]'
    $choice = switch -Regex ($a) { '^[Cc]' { 'clone' } '^[Ss]' { 'none' } default { 'push' } }
  }
  switch ($choice) {
    'push' {
      Add-Result 'manual' 'push ~/.shell' 'run on a machine that has ~/.shell'
      if ($Script:SshConfigSnippet) {
        Write-Host '      Add to ~/.ssh/config on that machine:' -ForegroundColor White
        $Script:SshConfigSnippet -split "`r?`n" | ForEach-Object { Write-Host "        $_" -ForegroundColor Cyan }
      }
      Write-Host '      Then run:' -ForegroundColor White
      Write-Host "        ~/.shell/deploy/deploy --host $WslHostname --tier $Tier" -ForegroundColor Cyan
      Add-Note "From a machine with ~/.shell: ~/.shell/deploy/deploy --host $WslHostname --tier $Tier"
    }
    'clone' {
      if ($DryRun) { Add-Result 'planned' 'clone + deploy' "would clone $RepoUrl and run deploy --tier $Tier"; return $true }
      if (-not $Script:GitHubOk) {
        Add-Result 'failed' 'clone + deploy' 'GitHub does not accept the WSL key yet'
        return $false
      }
      Add-Result 'info' 'clone + deploy' 'handing the terminal to deploy (it may ask for your Linux password)'
      Write-Log '--- clone + deploy (interactive, not captured)'
      $cmd = "set -e; test -d ~/.shell/.git || git clone '$RepoUrl' ~/.shell; exec ~/.shell/deploy/deploy --tier $Tier"
      & wsl.exe -d $Distro -u $LinuxUser --exec bash -lc $cmd
      if ($LASTEXITCODE -eq 0) { Add-Result 'changed' 'deploy' 'finished in WSL' }
      else { Add-Result 'failed' 'deploy' "exit $LASTEXITCODE (log: ~/.cache/shell/deploy/latest.log in WSL)"; return $false }
    }
    default { Add-Result 'skipped' 'hand-off' 'run deploy later' }
  }
  return $true
}

# --- summary --------------------------------------------------------------------

function Write-Summary([datetime]$Started) {
  $failed = @($Script:Results | Where-Object Kind -eq 'failed')
  $color = if ($failed.Count) { 'Red' } else { 'Green' }
  Write-Rule 'Summary' $color
  $word = if ($DryRun) { 'dry run complete' } elseif ($failed.Count) { 'finished with failures' } else { 'complete' }
  $elapsed = (Get-Date) - $Started
  Write-Host ''
  Write-Host ("  WSL setup $word in {0:mm\:ss}" -f $elapsed) -ForegroundColor $color
  $counts = foreach ($k in 'changed', 'present', 'skipped', 'failed', 'manual', 'planned') {
    $n = @($Script:Results | Where-Object Kind -eq $k).Count
    if ($n -or $k -in 'changed', 'present', 'failed') { "$k $n" }
  }
  Write-Host ('  ' + ($counts -join '   ')) -ForegroundColor DarkGray

  foreach ($group in @(@('changed', 'Changed'), @('planned', 'Planned'), @('manual', 'Needs you'), @('skipped', 'Skipped'), @('failed', 'Failed'))) {
    $items = @($Script:Results | Where-Object Kind -eq $group[0])
    if (-not $items.Count) { continue }
    Write-Host ''
    Write-Host "  $($group[1])" -ForegroundColor White
    foreach ($it in $items) {
      Write-Host '    ' -NoNewline
      Write-Host $Script:Sym[$it.Kind] -NoNewline -ForegroundColor $Script:SymColor[$it.Kind]
      Write-Host (' ' + $it.Label.PadRight($Script:LabelWidth) + ' ') -NoNewline
      Write-Host "$($it.Phase)$(if ($it.Detail) { " $($Script:Sym.info) $($it.Detail)" })" -ForegroundColor DarkGray
    }
  }
  if ($Script:SshConfigSnippet -and -not $DryRun) {
    Write-Host ''
    Write-Host '  SSH in' -ForegroundColor White
    Write-Host "    ssh -p $SshPort $LinuxUser@$((Get-LanAddresses | Select-Object -First 1))" -ForegroundColor Cyan
  }
  if ($Script:Notes.Count) {
    Write-Host ''
    Write-Host '  Next steps' -ForegroundColor White
    foreach ($n in $Script:Notes) {
      Write-Host "    $($Script:Sym.bullet) " -NoNewline -ForegroundColor Blue
      Write-Host $n
    }
  }
  Write-Host ''
  Write-Host "  log: $($Script:Log)" -ForegroundColor DarkGray
  Write-Host ''
}

# --- main ---------------------------------------------------------------------

function Invoke-Main {
  New-Item -ItemType Directory -Force -Path $Script:StateDir | Out-Null
  try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

  if (-not (Test-Admin)) {
    Write-Host 'Relaunching elevated (UAC prompt)...' -ForegroundColor Yellow
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList (Join-NativeArgs (Get-RelaunchArgs))
    return
  }

  $started = Get-Date
  Write-Host ''
  Write-Host 'WSL setup for ~/.shell' -ForegroundColor Magenta
  Write-Host ("$env:COMPUTERNAME $($Script:Sym.info) $Distro $($Script:Sym.info) user $LinuxUser $($Script:Sym.info) host $WslHostname $($Script:Sym.info) ssh :$SshPort" + $(if ($DryRun) { " $($Script:Sym.info) DRY RUN" })) -ForegroundColor DarkGray

  $steps = @(
    @{ Title = 'Preflight'; Fn = 'Step-Preflight'; Critical = $true },
    @{ Title = 'WSL platform'; Fn = 'Step-Platform'; Critical = $true },
    @{ Title = 'WSL config'; Fn = 'Step-WslConfig'; Critical = $true },
    @{ Title = 'Distro'; Fn = 'Step-Distro'; Critical = $true },
    @{ Title = 'SSH server'; Fn = 'Step-SshServer'; Critical = $false },
    @{ Title = 'SSH client'; Fn = 'Step-SshClient'; Critical = $false },
    @{ Title = 'Fonts (Windows)'; Fn = 'Step-Fonts'; Critical = $false },
    @{ Title = 'Hand-off'; Fn = 'Step-Handoff'; Critical = $false }
  )
  $Script:StopAfterPhase = $false
  $i = 0
  foreach ($s in $steps) {
    $i++
    Write-Phase $i $steps.Count $s.Title
    $ok = $false
    try { $ok = & $s.Fn }
    catch {
      Write-Log $_.Exception.ToString()
      Add-Result 'failed' $s.Title $_.Exception.Message
    }
    if ($Script:StopAfterPhase) { break }
    if (-not $ok -and $s.Critical) {
      Write-Mark 'failed' 'aborting' "$($s.Title) is required for later steps"
      break
    }
  }
  Write-Summary $started
  if ($Relaunched) { [void](Read-Host 'Press Enter to close') }
}

$Script:BoundParams = $PSBoundParameters
# Dot-sourcing (tests) loads the functions without running anything.
if ($MyInvocation.InvocationName -ne '.') { Invoke-Main }

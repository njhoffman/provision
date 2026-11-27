#!/usr/bin/env bats
# windows/setup-wsl.ps1: parses, stays ASCII (PowerShell 5.1 reads
# BOM-less scripts as Windows-1252), and its pure helpers behave. Windows-only
# cmdlets can't run here; those paths are exercised on a real Windows host.

load helpers

setup() {
  command -v pwsh >/dev/null 2>&1 || skip "pwsh not installed"
  PS1_FILE="$PROVISION_ROOT/windows/setup-wsl.ps1"
}

# Dot-source the script (functions only; main is skipped) and run $1.
_ps() {
  USERNAME=tester COMPUTERNAME=TESTBOX LOCALAPPDATA="$BATS_TEST_TMPDIR" USERPROFILE="$BATS_TEST_TMPDIR" \
    pwsh -NoProfile -NonInteractive -Command ". '$PS1_FILE'; $1"
}

@test "setup-wsl.ps1 parses without errors" {
  run pwsh -NoProfile -Command "\$e = \$null; [void][System.Management.Automation.Language.Parser]::ParseFile('$PS1_FILE', [ref]\$null, [ref]\$e); \$e.Count"
  [ "$status" -eq 0 ]
  [ "$output" = "0" ]
}

@test "setup-wsl.ps1 is pure ASCII" {
  run env LC_ALL=C grep -nP '[^\x00-\x7F]' "$PS1_FILE"
  [ "$status" -eq 1 ]
}

@test "dot-sourcing loads functions without running main" {
  run _ps "Get-Command Invoke-Main, Merge-IniSection | Measure-Object | Select-Object -ExpandProperty Count"
  [ "$status" -eq 0 ]
  [ "$output" = "2" ]
}

@test "ConvertTo-NativeArg follows CommandLineToArgvW quoting" {
  run _ps "@('plain', 'a b', 'a\"b', 'C:\\x y\\', '') | ForEach-Object { ConvertTo-NativeArg \$_ }"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = 'plain' ]
  [ "${lines[1]}" = '"a b"' ]
  [ "${lines[2]}" = '"a\"b"' ]
  [ "${lines[3]}" = '"C:\x y\\"' ]
  [ "${lines[4]}" = '""' ]
}

@test "Merge-IniSection adds a missing section" {
  run _ps "\$r = Merge-IniSection '' 'wsl2' @{ networkingMode = 'mirrored' }; \$r.Changed; \$r.Text.Replace(\"\`r\", '')"
  [ "${lines[0]}" = "True" ]
  [ "${lines[1]}" = "[wsl2]" ]
  [ "${lines[2]}" = "networkingMode=mirrored" ]
}

@test "Merge-IniSection updates in place and preserves other keys and sections" {
  run _ps "\$t = \"[wsl2]\`r\`nmemory=8GB\`r\`nnetworkingMode=nat\`r\`n\`r\`n[experimental]\`r\`nnetworkingMode=keep\`r\`n\"
    \$r = Merge-IniSection \$t 'wsl2' @{ networkingMode = 'mirrored' }; \$r.Changed; \$r.Text.Replace(\"\`r\", '')"
  [ "${lines[0]}" = "True" ]
  [ "${lines[1]}" = "[wsl2]" ]
  [ "${lines[2]}" = "memory=8GB" ]
  [ "${lines[3]}" = "networkingMode=mirrored" ]
  [ "${lines[4]}" = "[experimental]" ]
  [ "${lines[5]}" = "networkingMode=keep" ]
}

@test "Merge-IniSection is idempotent" {
  run _ps "\$a = Merge-IniSection '' 'wsl2' @{ networkingMode = 'mirrored' }; (Merge-IniSection \$a.Text 'wsl2' @{ networkingMode = 'mirrored' }).Changed"
  [ "$output" = "False" ]
}

@test "Read-FontManifest reads the shared manifest/fonts.txt" {
  run _ps "(Read-FontManifest | ForEach-Object { \$_.Asset + '=' + \$_.Family }) -join ';'"
  [ "$status" -eq 0 ]
  [ "$output" = "DejaVuSansMono=DejaVuSansM Nerd Font;FiraCode=FiraCode Nerd Font;FiraMono=FiraMono Nerd Font" ]
}

# The /etc/wsl.conf writer is Python embedded in the script; run it against a
# scratch file instead of /etc/wsl.conf.
_wslconf() {
  awk '/^python3 - "\$1" "\$2" <<.PY.$/ {on=1; next} on && /^PY$/ {exit} on' "$PS1_FILE" |
    sed "s|path = '/etc/wsl.conf'|path = '$1'|" >"$1.py"
  python3 "$1.py" nicholas box-wsl
}

@test "wsl.conf: sets appendWindowsPath=false, keeps other keys, then is idempotent" {
  local f
  f=$(mktemp)
  printf '[interop]\nenabled = true\n\n[automount]\nroot = /mnt/\n' >"$f"
  run _wslconf "$f"
  [[ "$output" =~ "appendWindowsPath=false" ]]
  run python3 -c "import configparser,sys; c=configparser.ConfigParser(); c.optionxform=str; c.read(sys.argv[1]); print(c['interop']['appendWindowsPath'], c['interop']['enabled'], c['automount']['root'], c['boot']['systemd'], c['network']['hostname'])" "$f"
  [ "$output" = "false true /mnt/ true box-wsl" ]
  run _wslconf "$f"
  [[ "$output" =~ "@present" ]]
  rm -f "$f" "$f".py "$f".bak-*
}

<#
  Off-Windows check for the three v2 step scripts: runs each real script on
  pwsh 7 (macOS/Linux) with every Windows-only cmdlet stubbed, a sandboxed
  C: drive and a fake clock. Proves the flow and summaries, not the Windows
  behaviour.
    pwsh -NoProfile -File scripts/v2/tests/Steps.Tests.ps1
#>

$ErrorActionPreference = 'Stop'
$Tmp = [IO.Path]::GetTempPath()
$KioskId = '0b7e5c1a-3f2d-4c8e-9a61-5d2f8e7b4c19'
$ApiKey = 'kcs_abcdefghijklmnopqrstuvwxyz012345'
$Exe = 'C:\Users\SelfBooker\AppData\Local\Programs\Kiosk\Kiosk.exe'
$Installer = 'C:\Users\SelfBooker\Documents\Kiosk Setup 1.2.3.exe'
$FeedUrl = 'https://wkgdevstore.blob.core.windows.net/kiosk/'
$env:COMPUTERNAME = 'WKG-POS-617' # step 3 uses it as the Workstation ID
$Ids = @('-KioskId', $KioskId, '-ApiKey', $ApiKey)
$FccFeed = "${FeedUrl}FCC/"
$FccDir = 'C:\Program Files (x86)\FreedomPay\FreewayCommerceConnect'
$FccLog = 'C:\ProgramData\FreedomPay\Freeway Commerce Connect\log'
$Pkg = @{ UK = 'Lane3600TS_UPP07_96_00_0005_UK_EMV_OfflinePIN_A_20241003'; ES = 'Lane3600TS_UPP07_96_00_0005_ES_EMV_OnlinePIN_NoDebit_A_20250328' }

# --- Stubs. $W holds the fake machine's state. ----------------------------------
function global:Get-Date { $W.Now }
function global:Start-Sleep { $W.Now = $W.Now.AddSeconds($args[0]) }
function global:Get-LocalUser { [pscustomobject]@{ Name = 'SelfBooker'; SID = [pscustomobject]@{ Value = 'S-1-5-21-1001' } } }
function global:Get-Service { # the names the guide uses
  [CmdletBinding()] param($Name)
  if (-not $W.Fcc) { if ($Name) { Write-Error "Cannot find service $Name" }; return }
  $all = @([pscustomobject]@{ Name = 'FCCServerSvc'; DisplayName = 'Freeway Server Service'; Status = 'Running' }
    [pscustomobject]@{ Name = 'FCCClientSvc'; DisplayName = 'Freeway Client Service'; Status = 'Running' }
    [pscustomobject]@{ Name = 'SusannaSvc'; DisplayName = 'Freeway Semi-Integration Service (Susanna)'; Status = 'Stopped' }
    [pscustomobject]@{ Name = 'Spooler'; DisplayName = 'Print Spooler'; Status = 'Running' })
  if ($Name) { $all | Where-Object Name -eq $Name } else { $all }
}
function global:Restart-Service {
  [CmdletBinding()] param($Name, [switch]$Force)
  $W.Calls += "Restart $Name"
  if ($W.RestartFails) { throw "Cannot restart $Name" }
  if ($Name -eq 'FCCClientSvc') { # FCC appends to its day's log; the terminal takes the PAL package only with the PDQ attached
    New-Item -ItemType Directory -Force $FccLog | Out-Null
    Add-Content (Join-Path $FccLog 'fcc.log') $(if ($W.Pdq -and $W.PalRun -and -not $W.PushAtBat) { "Lane Open`nSuccessfully pushed`nPalWriteSucceeded$(if ($W.PalRun -contains 'emv-onlinePIN-au-cs.ram.palpkg') { "`n[PalProfileEngine] Successfully pushed package emv_au_currencyselect`n[PAL Manager] Profile push completed successfully" })" } else { 'Service started' })
  }
}
function global:cmd { # reg.exe against $W.PalKey, and the PAL package's .bat
  $line = $args[-1]
  $W.Calls += "cmd $line"
  if ($line -match '^reg query "HKLM\\SOFTWARE\\WeKnow\\Kiosk" /v PalPackage') { # the package the last good run recorded
    if ($W.PalApplied) { ''; 'HKEY_LOCAL_MACHINE\SOFTWARE\WeKnow\Kiosk'; "    PalPackage    REG_SZ    $($W.PalApplied)"; '' }
    $global:LASTEXITCODE = [int](-not $W.PalApplied); return
  }
  if ($line -match '^reg add "HKLM\\SOFTWARE\\WeKnow\\Kiosk" /v PalPackage /t REG_SZ /d "([^"]+)"') { $W.PalApplied = $Matches[1]; $global:LASTEXITCODE = 0; return }
  $global:LASTEXITCODE = switch -Regex ($line) {
    '^reg query' { if ($W.PalKey) { 0 } else { 1 } }
    '^reg delete' { $W.PalKey = $false; 0 }
    '^updateNewPal\.bat <nul$' {
      $W.PalRun = @(Get-ChildItem -Name (Get-Location))
      if ($W.Pdq -and $W.PushAtBat) { # the package's own client restart: the terminal takes it now
        New-Item -ItemType Directory -Force $FccLog | Out-Null
        Add-Content (Join-Path $FccLog 'fcc.log') "Lane Open`nSuccessfully pushed`nPalWriteSucceeded"
      }
      $W.BatExit
    }
  }
}
function global:Invoke-WebRequest {
  [CmdletBinding()] param($Uri, $OutFile, [switch]$UseBasicParsing)
  $W.Calls += "GET $Uri"
  if ($Uri -like "${FccFeed}*") {
    if ($W.Config -and $Uri -like '*.config') { [IO.File]::WriteAllBytes($OutFile, $W.Config) } else { Set-Content $OutFile $Uri }
  } elseif ($Uri -eq "${FeedUrl}latest.yml") { # electron-builder format; the indented files: entry is a decoy
    $sha = [Convert]::ToBase64String([Security.Cryptography.SHA512]::HashData([byte[]]$W.Feed))
    [pscustomobject]@{ Content = "version: 1.2.3`nfiles:`n  - url: Decoy 9.9.9.exe`n    sha512: x`npath: Kiosk Setup 1.2.3.exe`nsha512: $sha`nreleaseDate: '2026-09-16T18:46:27.546Z'`n" }
  } else { Set-Content $OutFile -Value ([byte[]]$W.Served) -AsByteStream }
}
function global:Start-Process {
  [CmdletBinding()] param($FilePath, $ArgumentList, [switch]$PassThru)
  $W.Calls += "Run $(Split-Path -Leaf $FilePath) $ArgumentList"
  if ($ArgumentList -match '/l\*v "([^"]+)"') { Set-Content $Matches[1] "MSI (s): Product: Freeway Commerce Connect -- Installation $($W.MsiResult)." }
  if ($W.MsiResult -eq 'completed successfully') { $W.Fcc = $true; New-Item -ItemType Directory -Force $FccDir | Out-Null }
  [pscustomobject]@{ ExitCode = 0; Handle = 1 } | Add-Member -PassThru ScriptMethod WaitForExit { $true }
}
function global:New-ScheduledTaskAction { param($Execute, $Argument) $W.TaskExe = $Execute; if ($Argument) { $W.TaskArgs = $Argument } }
function global:New-ScheduledTaskPrincipal { param($UserId, $LogonType, $RunLevel) $W.LogonType = $LogonType }
# In a module, like the real one: the script's $ErrorActionPreference doesn't reach it, so its errors
# don't stop the script unless the call says -ErrorAction Stop
New-Module -Name FakeScheduledTasks -ScriptBlock {
  function Register-ScheduledTask {
    [CmdletBinding()] param($TaskName, $Action, $Principal, $User, $Password, $RunLevel, [switch]$Force)
    if ($User) { # run with the user's password: needs the batch right and the right password
      $W.LogonType = 'Password'
      if (-not [WkgLsa]::Has('S-1-5-21-1001', 'SeBatchLogonRight')) { Write-Error 'Access is denied.'; return }
      if ($Password -cne $W.Password) { Write-Error 'The user name or password is incorrect.'; return }
    }
    $W.Task = 'Ready'; $W.TaskRan = $false; 'task'
  }
} | Import-Module -Global
function global:Unregister-ScheduledTask { $W.Task = $null }
function global:Get-ScheduledTaskInfo { [pscustomobject]@{ LastTaskResult = $(if ($W.TaskRan) { 0 } else { 0x41303 }) } } # 'has not yet run'
function global:Get-ScheduledTask {
  [CmdletBinding()] param($TaskName)
  if (-not $W.Task) { Write-Error 'No task' } else { [pscustomobject]@{ State = $W.Task } }
  if ($W.Task -eq 'Running') { $W.Task = 'Ready' } # finishes after one poll
}
function global:Start-ScheduledTask { # the NSIS installer or Kato, as SelfBooker
  if ($W.TaskWontStart -or ($W.LogonType -eq 'Interactive' -and -not $W.SignedIn)) { return } # runs only in the user's signed-in session
  $W.Task = 'Running'; $W.TaskRan = $true
  if ($W.TaskExe -like '*Kiosk.exe') { $W.Kato = -not $W.KatoExits; return } # a bad config makes Kato close straight away
  # as the real installer does: an unquoted value ends at its first / (https://x became https:)
  $a = @{}; foreach ($m in [regex]::Matches($W.TaskArgs, '/(\w+)=("[^"]*"|\S+)')) {
    $v = $m.Groups[2].Value
    $a[$m.Groups[1].Value] = if ($v -match '^"(.*)"$' -and -not $W.InstallerCutsUrls) { $Matches[1] } else { ($v.Trim('"') -split '/')[0] }
  }
  New-Item -ItemType Directory -Force (Split-Path $Exe), 'C:\Users\SelfBooker\AppData\Roaming\WKG Kiosk' | Out-Null
  Set-Content $Exe $W.InstallsVersion # stands in for the version in Kiosk.exe's file properties
  $id = [ordered]@{ kioskId = $a.KIOSKID; workstationId = $a.WORKSTATIONID; apiKey = $a.APIKEY; printerDestination = 'COM8'; scanner = @{ port = 'COM9'; baud = 9600 } }
  if (-not $W.InstallerNoUrls) { $id.apiBaseUrl = $a.APIURL; $id.fleetSocketUrl = $a.FLEETURL }
  $id | ConvertTo-Json | Set-Content 'C:\Users\SelfBooker\AppData\Roaming\WKG Kiosk\kiosk-identity.json'
}
function global:Get-Process {
  [CmdletBinding()] param($Name, [switch]$IncludeUserName)
  if (-not $Name) { # every process: SelfBooker's explorer when signed in, and system ones with no user
    [pscustomobject]@{ Name = 'svchost'; UserName = $null }
    if ($W.SignedIn) { [pscustomobject]@{ Name = 'explorer'; UserName = 'WKG-POS-617\SelfBooker' } }
  }
  if ($Name -eq 'Kiosk' -and $W.Kato) { 1..3 | ForEach-Object { [pscustomobject]@{ Name = 'Kiosk'; UserName = 'WKG-POS-617\SelfBooker' } } }
}
function global:Stop-Process { [CmdletBinding()] param([Parameter(ValueFromPipeline)]$InputObject, [switch]$Force) process { $W.Kato = $false; $W.Calls += 'Stop Kiosk' } }
function global:Get-ItemProperty { # only the Winlogon key: automatic sign-in
  [CmdletBinding()] param($LiteralPath)
  [pscustomobject]@{ AutoAdminLogon = $(if ($W.AutoSignIn) { '1' } else { '0' }); DefaultUserName = 'SelfBooker'; DefaultPassword = $W.WinlogonPassword }
}
function global:shutdown.exe { $W.Calls += "shutdown $($args -join ' ')"; $global:LASTEXITCODE = 0 }
# Stands in for step 3's WkgLsa (Windows' LSA calls), which it then doesn't compile
Add-Type -TypeDefinition @"
using System.Collections.Generic;
public static class WkgLsa {
  public static HashSet<string> Held = new HashSet<string>();
  public static bool AddFails; // Windows makes no change
  public static int Changes;
  public static bool Has(string sid, string right) { return Held.Contains(sid + "|" + right); }
  public static void Add(string sid, string right) { Changes++; if (!AddFails) Held.Add(sid + "|" + right); }
  public static void Remove(string sid, string right) { Changes++; Held.Remove(sid + "|" + right); }
  public static Dictionary<string, string> Secrets = new Dictionary<string, string>();
  public static string Secret(string name) { string v; return Secrets.TryGetValue(name, out v) ? v : null; }
}
"@
function global:Get-WindowsOptionalFeature { [pscustomobject]@{ State = $W.ShellLauncher } }
function global:Enable-WindowsOptionalFeature {
  [CmdletBinding()] param([switch]$Online, $FeatureName, [switch]$All, [switch]$NoRestart)
  $W.Calls += "Enable $FeatureName"; $W.ShellLauncher = 'Enabled'
  [pscustomobject]@{ RestartNeeded = [bool]$W.FeatureRestart }
}
function global:Invoke-CimMethod {
  [CmdletBinding()] param($Namespace, $ClassName, $MethodName, $Arguments)
  $W.Calls += "Cim $MethodName"
  switch ($MethodName) {
    'RemoveCustomShell' { if (-not $W.Shell) { throw 'not found' }; $W.Shell = $null }
    'SetCustomShell' { $W.Shell = $Arguments.Shell; $W.Action = $Arguments.DefaultAction }
    'SetEnabled' { $W.Enabled = $Arguments.Enabled }
    'IsEnabled' { [pscustomobject]@{ Enabled = $W.Enabled } }
  }
}
function global:Get-CimInstance { if ($W.NoWesl) { throw 'Invalid namespace' }; [pscustomobject]@{ Sid = 'S-1-5-21-1001'; Shell = $W.Shell; DefaultAction = $W.Action } }
function global:Get-Item { # Kiosk.exe's version is its file's text (see the install stub); everything else is real
  [CmdletBinding()] param($LiteralPath)
  if ($LiteralPath -notlike '*\Kiosk.exe') {
    $item = Microsoft.PowerShell.Management\Get-Item -LiteralPath $LiteralPath
    if ($W.SetupVersion -and $LiteralPath -like '*Setup*.exe') { # the installer's file properties
      return [pscustomobject]@{ Length = $item.Length; VersionInfo = [pscustomobject]@{ ProductVersion = $W.SetupVersion } }
    }
    return $item
  }
  [pscustomobject]@{ VersionInfo = [pscustomobject]@{ ProductVersion = "$(Get-Content -LiteralPath $LiteralPath)" } }
}

# --- Runner ----------------------------------------------------------------------
$failures = 0
# A fresh machine. Feed is the build latest.yml describes; Served is what the download returns.
function Reset([hashtable]$machine = @{}) {
  $sandbox = Join-Path $Tmp 'kiosk-v2-sbx'
  Remove-Item $sandbox -Recurse -Force -ErrorAction SilentlyContinue
  Get-ChildItem $Tmp -Filter 'WKG-FCC-*' | Remove-Item -Recurse -Force
  New-Item -ItemType Directory -Force "$sandbox/Users/SelfBooker/Documents" | Out-Null
  Remove-PSDrive C -Force -ErrorAction SilentlyContinue
  New-PSDrive -Name C -PSProvider FileSystem -Root $sandbox -Scope Global | Out-Null
  $global:W = @{ Now = [datetime]'2026-01-01'; Calls = @(); Fcc = $false; Pdq = $true; ShellLauncher = 'Enabled'; AutoSignIn = $true; SignedIn = $true; Password = 'Kiosk#Pass1'; LsaPassword = 'Kiosk#Pass1'; PalKey = $true
    MsiResult = 'completed successfully'; BatExit = 0; InstallsVersion = '1.2.3'; Feed = [byte[]](1..200); Served = [byte[]](1..200) }
  foreach ($k in $machine.Keys) { $W[$k] = $machine[$k] }
  [WkgLsa]::Held.Clear(); [WkgLsa]::Changes = 0; [WkgLsa]::AddFails = [bool]$W.AddFails
  [WkgLsa]::Secrets.Clear(); if ($W.LsaPassword) { [WkgLsa]::Secrets['DefaultPassword'] = $W.LsaPassword } # where Autologon/netplwiz keep it
  if ($W.HasBatch) { $null = [WkgLsa]::Held.Add('S-1-5-21-1001|SeBatchLogonRight') }
  if ($W.Fcc) { New-Item -ItemType Directory -Force $FccDir | Out-Null }
  if ($W.OldLog) { # an earlier successful run today
    New-Item -ItemType Directory -Force $FccLog | Out-Null
    Set-Content (Join-Path $FccLog 'fcc.log') "Lane Open`nSuccessfully pushed`nPalWriteSucceeded"
  }
}
function Run($step, [string[]]$argv = @()) {
  $W.Calls = @()
  $file = Get-ChildItem (Join-Path $PSScriptRoot '..') -Filter "$step*" -File
  $ps1 = Join-Path $Tmp "kiosk-v2-$step.ps1"
  Copy-Item -LiteralPath $file.FullName -Destination $ps1 -Force
  # as in a pasted run, the global preference is Continue; only the step's own scope says Stop
  $global:ErrorActionPreference = 'Continue'
  try { $out = & $ps1 @argv 6>&1 | Out-String } finally { $global:ErrorActionPreference = 'Stop' }
  @{ Code = $LASTEXITCODE; Out = $out }
}
function Check($name, $cond) {
  if ($cond) { Write-Host "  pass  $name" } else { Write-Host "  FAIL  $name" -ForegroundColor Red; $script:failures++ }
}

Write-Host 'Fresh machine, steps 1 to 3 in order (UK)'
Reset
$r = Run 1 @('-Region', 'UK', '-Terminal', 'TS')
$uk = "${FccFeed}UK/TS/"
Check '1: exit 0' ($r.Code -eq 0 -and $r.Out -match '=== SUCCESS')
Check '1: installer from the feed run silently with the Appendix A.1 features' ($W.Calls -contains "GET ${FccFeed}FCC_5.3.2.15/FreewayCommerceConnect.exe" -and
  ($W.Calls -match '^Run FreewayCommerceConnect\.exe /qn /l\*v ".*fcc-install\.log" SKIP_AMA_CHECKS=true ADDLOCAL=FCCClient,USBDriver,FCCServer,WixSwidTag$'))
Check '1: guide order - key, config, PAL, Server then Client' ((($W.Calls -match '^(cmd reg delete|cmd updateNewPal|Restart)') -replace ' ".*', '') -join ',' -eq
  'cmd reg delete,cmd updateNewPal.bat <nul,Restart FCCServerSvc,Restart FCCClientSvc')
Check '1: key deleted from the 64-bit view the guide means' (-not $W.PalKey -and ($W.Calls -contains 'cmd reg delete "HKLM\SOFTWARE\Freedompay\Atlas\PAL" /f /reg:64 >nul 2>&1'))
Check '1: UK configs copied into the FCC folder' ((Get-Content "$FccDir\FreeWayClientService.exe.config") -eq "${uk}config/FreeWayClientService.exe.config" -and
  (Get-Content "$FccDir\FreeWayServerService.exe.config") -eq "${uk}config/FreeWayServerService.exe.config")
Check '1: bat run from a folder holding only the UK package' ((@($W.PalRun) -join ',') -eq 'config-regional.upp-L3600TS.palpkg,profile.dat,updateNewPal.bat' -and
  ($W.Calls -contains "GET ${uk}$($Pkg.UK)/updateNewPal.bat"))
Check '1: summary' ($r.Out -match 'FCC +installed 5.3.2.15' -and $r.Out -match 'Registry +deleted HKEY_LOCAL_MACHINE\\SOFTWARE\\Freedompay\\Atlas\\PAL' -and
  $r.Out -match "PAL +$($Pkg.UK)" -and $r.Out -match 'Services +FreewayServerService, FreewayClientService Running' -and
  $r.Out -match 'Log +Lane Open, Successfully pushed, PalWriteSucceeded')
$r = Run 2 $Ids
Check '2: exit 0, SelfBooker signed in, installs in their session' ($r.Code -eq 0 -and $r.Out -match 'User present and logged on' -and $W.LogonType -eq 'Interactive')
Check '2: feed read once, path escaped onto the feed URL' (@($W.Calls -match 'latest\.yml$').Count -eq 1 -and $W.Calls -contains "GET ${FeedUrl}Kiosk%20Setup%201.2.3.exe")
Check '2: installer saved under its own name, then installed from there' ((Test-Path -LiteralPath $Installer) -and $W.TaskExe -ne $null)
Check '2: install switches carry the IDs' ($W.TaskArgs -eq "/S /KIOSKID=$KioskId /WORKSTATIONID=WKG-POS-617 /APIKEY=$ApiKey /APIURL=`"https://api.weknow.technology/api`" /FLEETURL=`"wss://api.weknow.technology`"")
Check '2: summary' ($r.Out -match 'Installer +C:[\\/]Users[\\/]SelfBooker[\\/]Documents[\\/]Kiosk Setup 1.2.3.exe \(v1.2.3, sha512 verified\)' -and
  $r.Out -match 'App +v1.2.3 installed for SelfBooker, identity matches WKG-POS-617, printer COM8')
Check '2: API key never printed' ($r.Out -notmatch 'kcs_')
Check '2: Kato started as SelfBooker, kept running, then closed' ($W.TaskExe -eq $Exe -and $W.Calls -contains 'Stop Kiosk' -and -not $W.Kato -and
  $r.Out -match 'Launch +Kato ran for 30s as SelfBooker, then was closed')
$r = Run 3
Check '3: exit 0' ($r.Code -eq 0)
Check '3: shell set to Kiosk.exe, action 3, enabled' ($W.Shell -eq $Exe -and $W.Action -eq 3 -and $W.Enabled)
Check '3: summary' ($r.Out -match 'Lockdown +Shell Launcher on; SelfBooker shell is Kiosk.exe')
Check '3: restarts in 15s into Kato, SelfBooker signs in automatically' ($W.Calls -contains 'shutdown /r /t 15 /c Kiosk locked down - restarting into Kato' -and
  $r.Out -match 'Restart +in 15s - SelfBooker signs in automatically and Kato opens')

Write-Host 'Step 1, FCC already installed, ES'
Reset @{ Fcc = $true }
$r = Run 1 @('-Region', 'ES', '-Terminal', 'TS')
Check 'exit 0, no reinstall, ES config and PAL still applied' ($r.Code -eq 0 -and -not ($W.Calls -match '\.exe$|^Run') -and $r.Out -match 'FCC +already installed' -and
  (Get-Content "$FccDir\FreeWayServerService.exe.config") -eq "${FccFeed}ES/TS/config/FreeWayServerService.exe.config" -and
  $r.Out -match "PAL +$($Pkg.ES)")

Write-Host 'Step 1, PAL key already absent'
Reset @{ Fcc = $true; PalKey = $false }
$r = Run 1 @('-Region', 'DE', '-Terminal', 'TS')
Check 'exit 0, says not present, nothing deleted' ($r.Code -eq 0 -and $r.Out -match 'Registry +Atlas\\PAL key was not present' -and -not ($W.Calls -match 'reg delete'))

Write-Host 'Step 1, terminal takes the package during the .bat, before the script restarts the services'
Reset @{ Fcc = $true; PushAtBat = $true }
$r = Run 1 @('-Region', 'UK', '-Terminal', 'TS')
Check 'exit 0, log checks pass' ($r.Code -eq 0 -and $r.Out -match 'Log +Lane Open, Successfully pushed, PalWriteSucceeded')

Write-Host 'Step 1, no PDQ, log already has an earlier run''s success lines'
Reset @{ Pdq = $false; OldLog = $true }
$r = Run 1 @('-Region', 'PT', '-Terminal', 'TS')
Check 'completes but says not to hand on' ($r.Code -eq 0 -and $r.Out -match 'Log +checks INCOMPLETE - do not hand the machine on' -and $r.Out -match 'Warning +FCC log has no Lane Open')

Write-Host 'Step 1 again, same region: the terminal already took this package'
Reset @{ Fcc = $true }
Run 1 @('-Region', 'UK', '-Terminal', 'TS') | Out-Null
$r = Run 1 @('-Region', 'UK', '-Terminal', 'TS')
Check 'exit 0, no registry delete, no PAL package, services restarted, no log check' ($r.Code -eq 0 -and -not ($W.Calls -match 'reg delete|^cmd updateNewPal') -and @($W.Calls -match '^Restart').Count -eq 2 -and
  -not ($W.Calls -match "^GET .*$($Pkg.UK)") -and $r.Out -notmatch 'Downloading the UK PAL package' -and
  $r.Out -match "PAL +$($Pkg.UK), already taken" -and $r.Out -match 'Config +UK .*already in place' -and
  $r.Out -match 'Services +FreewayServerService, FreewayClientService Running' -and $r.Out -match 'Log +not checked - PAL package not run again')

Write-Host 'Step 1 again, region changed from UK to ES'
Reset @{ Fcc = $true }
Run 1 @('-Region', 'UK', '-Terminal', 'TS') | Out-Null
$r = Run 1 @('-Region', 'ES', '-Terminal', 'TS')
Check 'exit 0, ES package run, services restarted, log checked, ES recorded' ($r.Code -eq 0 -and ($W.Calls -match '^cmd updateNewPal') -and ($W.Calls -match '^Restart') -and
  $r.Out -match "(?m)PAL +$($Pkg.ES)\s*$" -and $r.Out -match 'Log +Lane Open, Successfully pushed, PalWriteSucceeded' -and $W.PalApplied -eq $Pkg.ES)

Write-Host 'Step 1 again after the log never showed the push (as on WKG-POS-9001)'
Reset @{ Fcc = $true; Pdq = $false }
Run 1 @('-Region', 'UK', '-Terminal', 'TS') | Out-Null
$r = Run 1 @('-Region', 'UK', '-Terminal', 'TS')
Check 'recorded anyway, so the rerun skips the package and log wait' ($r.Code -eq 0 -and -not ($W.Calls -match '^cmd updateNewPal') -and
  $r.Out -match 'Log +not checked')

Write-Host 'Step 1, PAL package fails: nothing recorded'
Reset @{ Fcc = $true; BatExit = 1 }
Run 1 @('-Region', 'UK', '-Terminal', 'TS') | Out-Null
Check 'no record, so the next run tries again' (-not $W.PalApplied)

Write-Host 'Step 1, same package, config file edited by hand'
Reset @{ Fcc = $true }
Run 1 @('-Region', 'UK', '-Terminal', 'TS') | Out-Null
Set-Content "$FccDir\FreeWayClientService.exe.config" 'edited'
$r = Run 1 @('-Region', 'UK', '-Terminal', 'TS')
Check 'config put back, services restarted, PAL and log check skipped' ($r.Code -eq 0 -and ($W.Calls -match '^Restart') -and -not ($W.Calls -match '^cmd updateNewPal') -and
  (Get-Content "$FccDir\FreeWayClientService.exe.config") -eq "${uk}config/FreeWayClientService.exe.config" -and
  $r.Out -match 'Services +FreewayServerService, FreewayClientService Running' -and $r.Out -match 'Log +not checked')

Write-Host 'Step 1, region not given'
Reset @{ Fcc = $true }
$r = Run 1
Check 'exit 1, nothing done' ($r.Code -eq 1 -and $r.Out -match 'Region and Terminal must be one of UK TS, DE TS, ES TS, PT TS, CZ TS, CZ NonTS, AU NonTS, US TS, US NonTS, not ' -and $W.Calls.Count -eq 0)

Write-Host 'Step 1, silent install reports failure in its log'
Reset @{ MsiResult = 'failed' }
$r = Run 1 @('-Region', 'UK', '-Terminal', 'TS')
Check 'exit 1 before touching the registry' ($r.Code -eq 1 -and $r.Out -match 'FCC install failed' -and $W.PalKey -and -not ($W.Calls -match '^cmd'))

Write-Host 'Step 1, PAL package fails'
Reset @{ Fcc = $true; BatExit = 1 }
$r = Run 1 @('-Region', 'UK', '-Terminal', 'TS')
Check 'exit 1, services not restarted' ($r.Code -eq 1 -and $r.Out -match 'updateNewPal.bat exited with 1' -and -not ($W.Calls -match '^Restart'))

$Au = @{ Pal = 'lane5000_ram_pal_au_2'; Supp = 'AU_supplement'; Feed = "${FccFeed}AU/NonTS/" }
Write-Host 'Step 1, AU non-touch: the RAM PAL package, then the supplement'
Reset @{ Fcc = $true }
$r = Run 1 @('-Region', 'AU', '-Terminal', 'NonTS')
Check 'exit 0, key deleted once, each package then Server, Client' ($r.Code -eq 0 -and ((($W.Calls -match '^(cmd reg delete|cmd updateNewPal|Restart)') -replace ' ".*', '') -join ',') -eq
  'cmd reg delete,cmd updateNewPal.bat <nul,Restart FCCServerSvc,Restart FCCClientSvc,cmd updateNewPal.bat <nul,Restart FCCServerSvc,Restart FCCClientSvc')
Check 'AU config and both packages from AU/NonTS in the feed' ((Get-Content "$FccDir\FreeWayClientService.exe.config") -eq "$($Au.Feed)config/FreeWayClientService.exe.config" -and
  $W.Calls -contains "GET $($Au.Feed)$($Au.Pal)/firmware-2251AUS.ram-LANE5000.palpkg" -and $W.Calls -contains "GET $($Au.Feed)$($Au.Supp)/updateNewPal.bat")
Check 'supplement run from a folder holding only it' ((@($W.PalRun) -join ',') -eq 'emv-onlinePIN-au-cs.ram.palpkg,profile.dat,updateNewPal.bat')
Check 'supplement recorded; summary has both packages and both log checks' ($W.PalApplied -eq $Au.Supp -and $r.Out -match "PAL +$($Au.Pal), then $($Au.Supp)" -and
  $r.Out -match 'Log +Lane Open, Successfully pushed, PalWriteSucceeded; Successfully pushed package emv_au_currencyselect, Profile push completed successfully')
$r = Run 1 @('-Region', 'AU', '-Terminal', 'NonTS')
Check 'rerun: no package run again' ($r.Code -eq 0 -and -not ($W.Calls -match 'reg delete|^cmd updateNewPal') -and $r.Out -match "PAL +$($Au.Supp), already taken")

Write-Host 'Step 1, AU: the log never shows the RAM PAL package, so the supplement waits'
Reset @{ Fcc = $true; Pdq = $false }
$r = Run 1 @('-Region', 'AU', '-Terminal', 'NonTS')
Check 'exit 1 after 2 min, supplement not run, first package recorded' ($r.Code -eq 1 -and @($W.Calls -match '^cmd updateNewPal').Count -eq 1 -and
  $r.Out -match "so $($Au.Supp) was not run" -and $r.Out -match 'max 120s' -and $W.PalApplied -eq $Au.Pal)
$W.Pdq = $true
$r = Run 1 @('-Region', 'AU', '-Terminal', 'NonTS')
Check 'rerun with the PDQ: only the supplement, key left alone' ($r.Code -eq 0 -and @($W.Calls -match '^cmd updateNewPal').Count -eq 1 -and -not ($W.Calls -match 'reg delete') -and
  -not ($W.Calls -match "GET .*$($Au.Pal)/") -and $W.PalApplied -eq $Au.Supp -and $r.Out -match "(?m)PAL +$($Au.Supp)\s*$")

Write-Host 'Step 1, US touchscreen: the PAL package, then the updated profile.dat'
Reset @{ Fcc = $true }
$r = Run 1 @('-Region', 'US', '-Terminal', 'TS')
Check 'exit 0, both run, the second holds only profile.dat and the .bat' ($r.Code -eq 0 -and @($W.Calls -match '^cmd updateNewPal').Count -eq 2 -and
  (@($W.PalRun) -join ',') -eq 'profile.dat,updateNewPal.bat' -and $W.PalApplied -eq 'US_FCC_change' -and
  $r.Out -match 'PAL +Lane3600TS_UPP07_83_70_0002_US_MultiOGZ_EMV_OnlinePIN_Debit, then US_FCC_change')

Write-Host 'Step 1, US non-touch: its own PAL package, then the same updated profile.dat'
Reset @{ Fcc = $true }
$r = Run 1 @('-Region', 'US', '-Terminal', 'NonTS')
Check 'exit 0, both from US/NonTS, US config' ($r.Code -eq 0 -and @($W.Calls -match '^cmd updateNewPal').Count -eq 2 -and $W.PalApplied -eq 'US_FCC_change' -and
  $W.Calls -contains "GET ${FccFeed}US/NonTS/Lane3600_UPP07_84_76_0003_US_MultiOGZ_EMV_OnlinePIN_Debit/firmware.upp-L3600.palpkg" -and
  $W.Calls -contains "GET ${FccFeed}US/NonTS/US_FCC_change/profile.dat" -and
  (Get-Content "$FccDir\FreeWayServerService.exe.config") -eq "${FccFeed}US/NonTS/config/FreeWayServerService.exe.config")

Write-Host 'Step 1, CZ: each terminal gets its own package from CZ/<terminal>, the same config'
foreach ($t in @{ T = 'TS'; Pkg = 'Lane3600TS_UPP07_96_00_0005_CZ_EMV_OnlinePIN_NoDebit_A_20250127'; File = 'config-regional.upp-L3600TS.palpkg' },
  @{ T = 'NonTS'; Pkg = 'Lane3600_UPP07_96_00_0005_CZ_EMV_OnlinePIN_NoDebit_A_20250127'; File = 'config-regional.upp-L3600.palpkg' }) {
  Reset @{ Fcc = $true }
  $r = Run 1 @('-Region', 'CZ', '-Terminal', $t.T)
  Check "CZ $($t.T): exit 0, one package, recorded, log checked" ($r.Code -eq 0 -and @($W.Calls -match '^cmd updateNewPal').Count -eq 1 -and
    (@($W.PalRun) -join ',') -eq "$($t.File),profile.dat,updateNewPal.bat" -and $W.PalApplied -eq $t.Pkg -and
    (Get-Content "$FccDir\FreeWayClientService.exe.config") -eq "${FccFeed}CZ/$($t.T)/config/FreeWayClientService.exe.config" -and
    $r.Out -match 'Log +Lane Open, Successfully pushed, PalWriteSucceeded')
}

Write-Host 'Step 1, a terminal with no package in the feed'
foreach ($kind in @('UK', 'NonTS'), @('AU', 'TS'), @('UK', 'ts')) {
  Reset @{ Fcc = $true }
  $r = Run 1 @('-Region', $kind[0], '-Terminal', $kind[1])
  Check "$($kind -join ' '): exit 1, nothing done" ($r.Code -eq 1 -and $r.Out -match "not '$($kind -join ' ')'" -and $W.Calls.Count -eq 0)
}

Write-Host 'Step 2, a part-download from an earlier run is left behind'
Reset
Set-Content "$Installer.download" 'stale'
$r = Run 2 $Ids
Check 'exit 0, installer saved, no part-downloads left' ($r.Code -eq 0 -and (Test-Path -LiteralPath $Installer) -and
  -not (Get-ChildItem (Split-Path $Installer) -Filter '*.download'))

Write-Host 'Step 2, latest build already downloaded but not installed'
Reset
[IO.File]::WriteAllBytes((Join-Path (Get-PSDrive C).Root 'Users/SelfBooker/Documents/Kiosk Setup 1.2.3.exe'), [byte[]](1..200))
$r = Run 2 $Ids
Check 'exit 0, installed without downloading again' ($r.Code -eq 0 -and -not ($W.Calls -match '\.exe$') -and $W.TaskArgs -and
  $r.Out -match 'Installer +.*Kiosk Setup 1.2.3.exe \(v1.2.3, already present, sha512 verified\)')

Write-Host 'Step 2, a different file under the same name (e.g. a part-download renamed)'
Reset
Set-Content $Installer 'corrupt'
$r = Run 2 $Ids
Check 'exit 0, downloaded and replaced' ($r.Code -eq 0 -and ($W.Calls -match '\.exe$') -and (Get-FileHash $Installer -Algorithm SHA512).Hash -eq
  (Get-FileHash -InputStream ([IO.MemoryStream]::new([byte[]](1..200))) -Algorithm SHA512).Hash)

foreach ($case in @(@('1.2.3-beta.1', $false), @('1.2.3.0', $false), @('1.2.4-beta.1', $true))) {
  Write-Host "Step 2, installer's file properties say $($case[0])"
  Reset @{ SetupVersion = $case[0] }
  $r = Run 2 $Ids
  Check "exit 0, $(if ($case[1]) { 'warns of a different version' } else { 'same version, no warning' })" ($r.Code -eq 0 -and
    ($r.Out -match "latest.yml says v1.2.3 but file metadata says v$([regex]::Escape($case[0]))") -eq $case[1])
}

Write-Host 'Step 2, download does not match latest.yml'
Reset @{ Served = [byte[]](9..99) }
$r = Run 2 $Ids
Check 'exit 1, nothing left in Documents, nothing installed' ($r.Code -eq 1 -and $r.Out -match 'does not match the sha512' -and -not $W.TaskArgs -and
  -not (Get-ChildItem 'C:\Users\SelfBooker\Documents'))

Write-Host 'Step 2, pinned version differs from the feed'
Reset
$r = Run 2 ($Ids + @('-RequireVersion', '1.1.1'))
Check 'exit 1 before downloading' ($r.Code -eq 1 -and $r.Out -match 'Expected v1.1.1, feed has v1.2.3' -and -not ($W.Calls -match '\.exe$'))

Write-Host 'Step 2, SelfBooker not signed in'
Reset @{ SignedIn = $false }
$r = Run 2 $Ids
Check 'batch right held while the task registered, gone afterwards' ([WkgLsa]::Changes -eq 2 -and
  -not [WkgLsa]::Has('S-1-5-21-1001', 'SeBatchLogonRight') -and
  $r.Out -match "Rights +'Log on as a batch job' given to SelfBooker for the install, then taken back")
Check 'exit 0, installs in the background with the stored password, start check skipped' ($r.Code -eq 0 -and
  $r.Out -match 'not signed in - installing as SelfBooker in the background' -and $r.Out -match "Using SelfBooker's stored sign-in password" -and
  $r.Out -notmatch 'Kiosk#Pass1' -and $W.LogonType -eq 'Password' -and (Test-Path -LiteralPath $Exe) -and $W.TaskExe -ne $Exe -and -not $W.Task -and
  $r.Out -match 'Launch +not checked - SelfBooker was not signed in; the restart in step 3 starts Kato')

Write-Host 'Step 2, SelfBooker not signed in, Windows makes no change when asked for the right'
Reset @{ SignedIn = $false; AddFails = $true }
$r = Run 2 $Ids
Check 'exit 1 saying so, no task, no claim the right was given' ($r.Code -eq 1 -and $r.Out -match "Could not give SelfBooker the 'Log on as a batch job' right" -and
  $r.Out -notmatch 'Task registered and started' -and $r.Out -match 'Failed at +Registering scheduled task' -and $r.Out -notmatch 'Rights ')

Write-Host 'Step 2, SelfBooker not signed in, the install task fails to start: the right is still taken back'
Reset @{ SignedIn = $false; TaskWontStart = $true }
$r = Run 2 $Ids
Check 'exit 1, right gone, task gone' ($r.Code -eq 1 -and $r.Out -match 'Task did not start' -and -not [WkgLsa]::Has('S-1-5-21-1001', 'SeBatchLogonRight') -and
  -not $W.Task -and $r.Out -match 'Rights +.*then taken back')

Write-Host 'Step 2, SelfBooker not signed in but already has the batch right'
Reset @{ SignedIn = $false; HasBatch = $true }
$r = Run 2 $Ids
Check 'exit 0, rights left alone' ($r.Code -eq 0 -and [WkgLsa]::Changes -eq 0 -and [WkgLsa]::Has('S-1-5-21-1001', 'SeBatchLogonRight') -and $r.Out -notmatch 'Rights ')

Write-Host 'Step 2, SelfBooker not signed in, password kept in the Winlogon key instead'
Reset @{ SignedIn = $false; LsaPassword = $null; WinlogonPassword = 'Kiosk#Pass1' }
$r = Run 2 $Ids
Check 'exit 0, uses it, never prints it' ($r.Code -eq 0 -and $W.LogonType -eq 'Password' -and (Test-Path -LiteralPath $Exe) -and $r.Out -notmatch 'Kiosk#Pass1')

Write-Host 'Step 2, SelfBooker not signed in and no automatic sign-in'
Reset @{ SignedIn = $false; AutoSignIn = $false }
$r = Run 2 $Ids
Check 'exit 1 asking for a sign-in, rights untouched, no task' ($r.Code -eq 1 -and $r.Out -match 'does not sign in automatically, so there is no stored password - sign in as SelfBooker' -and
  [WkgLsa]::Changes -eq 0 -and -not $W.Task -and $W.LogonType -ne 'Password')

Write-Host 'Step 2, SelfBooker not signed in, stored password is out of date'
Reset @{ SignedIn = $false; LsaPassword = 'old-password' }
$r = Run 2 $Ids
Check 'exit 1 with the reason, right taken back' ($r.Code -eq 1 -and $r.Out -match 'The user name or password is incorrect' -and
  -not [WkgLsa]::Has('S-1-5-21-1001', 'SeBatchLogonRight') -and $r.Out -notmatch 'old-password')

Write-Host "Step 2's LSA code compiles"
$src = Get-Content -Raw (Join-Path $PSScriptRoot '../2-Kiosk-App.txt')
$cs = [regex]::Match($src, '(?s)Add-Type -TypeDefinition @"\r?\n(.*?)\r?\n"@').Groups[1].Value -replace 'class WkgLsa', 'class WkgLsaCompileCheck'
$compiled = try { Add-Type -TypeDefinition $cs; $true } catch { Write-Host $_; $false }
Check 'Add-Type accepts it' ($cs -and $compiled)
$body = $src.Substring($src.IndexOf("`ntry {"))
Check 'compiled before first use (the stub above hides a missing Import-WkgLsa)' ($body -match '(?s)^.*?\bImport-WkgLsa\b.*?\[WkgLsa\]::' -and
  $body.IndexOf('Import-WkgLsa') -lt $body.IndexOf('[WkgLsa]::'))

Write-Host 'Step 2, Kato closes on its own (e.g. wrong API endpoints)'
Reset
$W.KatoExits = $true
$r = Run 2 $Ids
Check 'exit 1, says Kato closed, after the files check' ($r.Code -eq 1 -and $r.Out -match 'Identity file matches' -and $r.Out -match 'Kato closed within 30s')

Write-Host 'Step 2 again on a locked-down machine (Kato is the shell)'
Reset
$W.Kato = $true
$r = Run 2 $Ids
Check 'exit 0, Kato left running (closing it would restart the machine)' ($r.Code -eq 0 -and $W.Kato -and -not ($W.Calls -contains 'Stop Kiosk') -and
  $r.Out -match 'Launch +Kato already running as SelfBooker')

Write-Host 'Step 2 again, latest version already installed with the same identity'
Reset
Run 2 $Ids | Out-Null
Remove-Item -LiteralPath $Installer # not needed for a skip
$W.TaskArgs = $null; $W.SignedIn = $false; $W.AutoSignIn = $false # and no password needed either
$r = Run 2 $Ids
Check 'exit 0, not downloaded or reinstalled, no rights touched' ($r.Code -eq 0 -and -not $W.TaskArgs -and -not ($W.Calls -match '\.exe$') -and [WkgLsa]::Changes -eq 0 -and
  $r.Out -match 'v1.2.3 installed, the latest; identity matches - not reinstalling' -and
  $r.Out -match 'Installer +not needed - the latest version is already installed' -and
  $r.Out -match 'App +v1.2.3 already installed \(not reinstalled\) for SelfBooker, identity matches WKG-POS-617, printer COM8')

Write-Host 'Step 2 again, up to date and locked down (Kato running): no 30s wait'
Reset
Run 2 $Ids | Out-Null
$W.TaskArgs = $null; $W.TaskExe = $null; $W.Kato = $true
$before = $W.Now
$r = Run 2 $Ids
Check 'exit 0, nothing started, no wait' ($r.Code -eq 0 -and -not $W.TaskArgs -and -not $W.TaskExe -and ($W.Now - $before).TotalSeconds -lt 30 -and
  $W.Kato -and $r.Out -match 'Launch +Kato already running as SelfBooker')

Write-Host 'Step 2 again, an older version installed'
Reset
Run 2 $Ids | Out-Null
Set-Content $Exe '1.1.1.0'
$W.TaskArgs = $null
$r = Run 2 $Ids
Check 'exit 0, updated to the latest' ($r.Code -eq 0 -and $W.TaskArgs -and $r.Out -match 'v1.1.1 installed - updating to v1.2.3' -and
  $r.Out -match 'App +v1.2.3 installed for')

Write-Host 'Step 2 again, same version but a different API key'
Reset
Run 2 $Ids | Out-Null
$W.TaskArgs = $null
$newKey = 'kcs_ZYXWVUTSRQPONMLKJIHGFEDCBA987654'
$r = Run 2 @('-KioskId', $KioskId, '-ApiKey', $newKey)
Check 'exit 0, reinstalled with the new key, neither key printed' ($r.Code -eq 0 -and $W.TaskArgs -match "/APIKEY=$newKey " -and
  $r.Out -match 'identity file has a different API key - reinstalling' -and $r.Out -notmatch 'kcs_')

$IdFile = 'C:\Users\SelfBooker\AppData\Roaming\WKG Kiosk\kiosk-identity.json'
function Read-Id { Get-Content -Raw -LiteralPath $IdFile | ConvertFrom-Json }

Write-Host 'Step 2, the installer writes the endpoints it was given'
Reset
$r = Run 2 $Ids
Check 'exit 0, identity file has the api.* endpoints, nothing rewritten' ($r.Code -eq 0 -and (Read-Id).apiBaseUrl -eq 'https://api.weknow.technology/api' -and
  (Read-Id).fleetSocketUrl -eq 'wss://api.weknow.technology' -and $r.Out -notmatch 'Endpoints ')

Write-Host 'Step 2, the installer cuts the endpoints short (https: and wss:, as on hardware)'
Reset @{ InstallerCutsUrls = $true }
$r = Run 2 $Ids
$bytes = [IO.File]::ReadAllBytes((Join-Path (Get-PSDrive C).Root 'Users/SelfBooker/AppData/Roaming/WKG Kiosk/kiosk-identity.json'))
Check 'exit 0, endpoints set in the file, the rest of it kept, no BOM' ($r.Code -eq 0 -and (Read-Id).apiBaseUrl -eq 'https://api.weknow.technology/api' -and
  (Read-Id).fleetSocketUrl -eq 'wss://api.weknow.technology' -and (Read-Id).printerDestination -eq 'COM8' -and (Read-Id).scanner.baud -eq 9600 -and
  (Read-Id).kioskId -eq $KioskId -and $bytes[0] -eq [byte][char]'{' -and
  $r.Out -match "Endpoints +https://api.weknow.technology/api, wss://api.weknow.technology set in the identity file \(it had apiBaseUrl='https:', fleetSocketUrl='wss:'\)")

Write-Host 'Step 2, the installer writes no endpoints (Kato would use dev.*)'
Reset @{ InstallerNoUrls = $true }
$r = Run 2 $Ids
Check 'exit 0, endpoints added' ($r.Code -eq 0 -and (Read-Id).apiBaseUrl -eq 'https://api.weknow.technology/api' -and
  $r.Out -match 'it had apiBaseUrl missing, fleetSocketUrl missing')

Write-Host 'Step 2 again, latest version installed against the dev endpoints'
Reset
Run 2 $Ids | Out-Null
(Get-Content -Raw $IdFile) -replace 'api\.weknow', 'dev.weknow' | Set-Content $IdFile
$W.TaskArgs = $null
$r = Run 2 $Ids
Check 'exit 0, not reinstalled, endpoints set to api.*' ($r.Code -eq 0 -and -not $W.TaskArgs -and (Read-Id).apiBaseUrl -eq 'https://api.weknow.technology/api' -and
  $r.Out -match "it had apiBaseUrl='https://dev\.weknow\.technology/api', fleetSocketUrl='wss://dev\.weknow\.technology'" -and
  $r.Out -match 'App +v1.2.3 already installed')

# a live config's payment lines, as in the feed: BOM, CRLF, and a non-payment URL that UAT leaves alone
function ConfigBytes($pay) {
  [byte[]](0xEF, 0xBB, 0xBF) + [Text.Encoding]::UTF8.GetBytes("<!-- caf`u{e9} -->`r`n<add key=`"freewayUrl`" value=`"${pay}Freeway/Service.asmx`" />`r`n<add key=`"cardStorUrl`" value=`"${pay}CardStor/CardStorService.asmx`" />`r`n<add key=`"binMapURL`" value=`"https://manager.freedompay.us/Map/BinMap2.txt`" />`r`n")
}
$LiveConfig = [byte[]](ConfigBytes 'https://cs.freedompay.us/')
$UatConfig = [byte[]](ConfigBytes 'https://cs.uat.freedompay.com/')
function Test-FccConfig($want) { # both installed files, byte for byte
  $hash = (Get-FileHash -InputStream ([IO.MemoryStream]::new([byte[]]$want))).Hash
  -not ('Client', 'Server' | Where-Object { (Get-FileHash -LiteralPath "$FccDir\FreeWay${_}Service.exe.config").Hash -ne $hash })
}

Write-Host 'Step 1, live, then -Uat, then live again'
Reset @{ Fcc = $true; Config = $LiveConfig }
$r = Run 1 @('-Region', 'US', '-Terminal', 'NonTS')
Check 'live by default, config as in the feed' ($r.Code -eq 0 -and (Test-FccConfig $LiveConfig) -and $r.Out -match 'Payments +live')
$r = Run 1 @('-Uat', '-Region', 'US', '-Terminal', 'NonTS')
Check '-Uat: only the payment URLs change, services restarted, PAL not run again' ($r.Code -eq 0 -and (Test-FccConfig $UatConfig) -and
  @($W.Calls -match '^Restart').Count -eq 2 -and -not ($W.Calls -match '^cmd updateNewPal') -and $r.Out -match 'Payments +UAT \(https://cs\.uat\.freedompay\.com/\)')
$r = Run 1 @('-Region', 'US', '-Terminal', 'NonTS', '-Uat')
Check '-Uat again: config in place, services restarted all the same' ($r.Code -eq 0 -and $r.Out -match 'already in place' -and @($W.Calls -match '^Restart').Count -eq 2)
$r = Run 1 @('-Region', 'US', '-Terminal', 'NonTS')
Check 'without it: live again, services restarted' ($r.Code -eq 0 -and (Test-FccConfig $LiveConfig) -and @($W.Calls -match '^Restart').Count -eq 2)

Write-Host 'Step 1, back to live: the config is copied but the services do not restart, then a rerun'
Run 1 @('-Region', 'US', '-Terminal', 'NonTS', '-Uat') | Out-Null
$W.RestartFails = $true
$r = Run 1 @('-Region', 'US', '-Terminal', 'NonTS')
Check 'exit 1, live config already copied' ($r.Code -eq 1 -and $r.Out -match 'Cannot restart' -and (Test-FccConfig $LiveConfig))
$W.RestartFails = $false
$r = Run 1 @('-Region', 'US', '-Terminal', 'NonTS')
Check 'rerun: config in place, services restarted so they load it' ($r.Code -eq 0 -and $r.Out -match 'already in place' -and @($W.Calls -match '^Restart').Count -eq 2)

Write-Host 'Step 1, -Uat with a config whose payment URLs are not the known ones'
Reset @{ Fcc = $true; Config = [Text.Encoding]::UTF8.GetBytes('<add key="freewayUrl" value="https://other.example/" />') }
$r = Run 1 @('-Region', 'US', '-Terminal', 'NonTS', '-Uat')
Check 'exit 1, nothing applied' ($r.Code -eq 1 -and $r.Out -match 'has 0 live payment URLs, expected 2' -and -not (Test-Path "$FccDir\*.config") -and -not ($W.Calls -match '^Restart|reg delete'))

Write-Host 'Step 1, -Uat given a value'
Reset @{ Fcc = $true }
$r = Run 1 @('-Uat', 'false', '-Region', 'US', '-Terminal', 'NonTS')
Check 'exit 1, nothing done' ($r.Code -eq 1 -and $r.Out -match "Unknown parameter 'false'" -and $W.Calls.Count -eq 0)

Write-Host 'Step 2, -Uat'
Reset
$r = Run 2 ($Ids + '-Uat')
Check 'exit 0, dev.* endpoints given to the installer and in the identity file' ($r.Code -eq 0 -and
  $W.TaskArgs -match '/APIURL="https://dev\.weknow\.technology/api" /FLEETURL="wss://dev\.weknow\.technology"$' -and
  (Read-Id).apiBaseUrl -eq 'https://dev.weknow.technology/api' -and (Read-Id).fleetSocketUrl -eq 'wss://dev.weknow.technology')
$W.Kato = $true
$r = Run 2 $Ids
Check 'live again while Kato runs: api.* set, says to restart' ($r.Code -eq 0 -and (Read-Id).apiBaseUrl -eq 'https://api.weknow.technology/api' -and $r.Out -match 'Warning +Kato is still running with its old endpoints')

Write-Host 'setup_kiosk, the UAT flag reaches steps 1 and 2 (steps 3 and 4 left out)'
$short = (Get-Content -Raw (Join-Path $PSScriptRoot '../setup_kiosk.ps1')).Replace('# returns 0 or 1 instead of exiting', "`$steps['3-Telemetry'] = { 0 }; `$steps['4-Shell-Lock'] = { 0 }`n# returns 0 or 1 instead of exiting")
$given = @('-Region', 'US', '-Terminal', 'NonTS') + $Ids
foreach ($c in @{ How = '-Uat'; Text = $short; Argv = @('-Uat') + $given; Site = 'dev'; Config = $UatConfig },
  @{ How = '$Uat = $true at the top'; Text = ([regex]'(?m)^\$Uat = \$false').Replace($short, '$Uat = $true', 1); Argv = $given; Site = 'dev'; Config = $UatConfig },
  @{ How = 'neither'; Text = $short; Argv = $given; Site = 'api'; Config = $LiveConfig }) {
  Reset @{ Fcc = $true; Config = $LiveConfig }
  $argv = $c.Argv
  $out = & ([scriptblock]::Create($c.Text)) @argv 6>&1 | Out-String
  Check "$($c.How): $($c.Site).* endpoints and the matching payment URLs" ($out -match 'ALL 4 STEPS PASSED' -and
    (Test-FccConfig $c.Config) -and (Read-Id).apiBaseUrl -eq "https://$($c.Site).weknow.technology/api" -and (Read-Id).fleetSocketUrl -eq "wss://$($c.Site).weknow.technology")
}

Write-Host 'Step 2, a malformed fleet URL'
Reset
$r = Run 2 ($Ids + @('-FleetUrl', 'https://api.weknow.technology'))
Check 'exit 1, nothing done' ($r.Code -eq 1 -and $r.Out -match 'FleetUrl is malformed' -and $W.Calls.Count -eq 0)

Write-Host 'Step 2, the installer leaves a different version behind'
Reset @{ InstallsVersion = '1.1.9' }
$r = Run 2 $Ids
Check 'exit 1, says which version it found' ($r.Code -eq 1 -and $r.Out -match 'Kiosk.exe reports v1.1.9 after the install, expected v1.2.3')

Write-Host 'Step 2, malformed Kiosk ID'
Reset
$r = Run 2 (@($Ids[0], 'nope') + $Ids[2..3])
Check 'exit 1, nothing done' ($r.Code -eq 1 -and $r.Out -match 'KioskId is malformed' -and $W.Calls.Count -eq 0)

Write-Host 'Step 3 before the app is installed'
Reset
$r = Run 3
Check 'exit 1, says run step 3, shell untouched, no restart' ($r.Code -eq 1 -and $r.Out -match 'run step 2 first' -and -not $W.Shell -and -not ($W.Calls -match '^shutdown'))

Write-Host 'Step 3, automatic sign-in not set up for SelfBooker'
Reset @{ AutoSignIn = $false }
New-Item -ItemType Directory -Force (Split-Path $Exe) | Out-Null; Set-Content $Exe 'exe'
$r = Run 3
Check 'exit 0, restarts, says to sign in as SelfBooker' ($r.Code -eq 0 -and ($W.Calls -match '^shutdown /r /t 15') -and
  $r.Out -match 'Restart +in 15s - automatic sign-in is not set up for SelfBooker, so sign in as SelfBooker and Kato opens')

Write-Host 'Step 3 again, already locked down and Kato running'
Reset
New-Item -ItemType Directory -Force (Split-Path $Exe) | Out-Null; Set-Content $Exe 'exe'
Run 3 | Out-Null
$W.Kato = $true
$r = Run 3
Check 'exit 0, shell not changed, no restart' ($r.Code -eq 0 -and -not ($W.Calls -match '^Cim (Set|Remove)') -and -not ($W.Calls -match '^shutdown') -and
  $r.Out -match 'Lockdown +Shell Launcher on; SelfBooker shell is Kiosk.exe \(action 3\), already - not changed' -and
  $r.Out -match 'Restart +not needed - already locked down and Kato is running as SelfBooker')

Write-Host 'Step 3 again, locked down but Kato not running'
Reset
New-Item -ItemType Directory -Force (Split-Path $Exe) | Out-Null; Set-Content $Exe 'exe'
Run 3 | Out-Null
$r = Run 3
Check 'exit 0, shell not changed, restarts' ($r.Code -eq 0 -and -not ($W.Calls -match '^Cim (Set|Remove)') -and ($W.Calls -match '^shutdown /r /t 15'))

Write-Host 'Step 3 again, shell set with a different action'
Reset
New-Item -ItemType Directory -Force (Split-Path $Exe) | Out-Null; Set-Content $Exe 'exe'
Run 3 | Out-Null
$W.Action = 0; $W.Kato = $true
$r = Run 3
Check 'exit 0, set back to action 3, restarts' ($r.Code -eq 0 -and $W.Action -eq 3 -and ($W.Calls -contains 'Cim SetCustomShell') -and ($W.Calls -match '^shutdown'))

Write-Host 'Step 3, Shell Launcher feature off'
Reset @{ ShellLauncher = 'Disabled' }
New-Item -ItemType Directory -Force (Split-Path $Exe) | Out-Null; Set-Content $Exe 'exe'
$r = Run 3
Check 'exit 0, turns the feature on, then sets the shell' ($r.Code -eq 0 -and ($W.Calls -contains 'Enable Client-EmbeddedShellLauncher') -and
  $W.Shell -eq $Exe -and $W.Enabled -and $r.Out -match 'Turning on the Shell Launcher feature \(was .Disabled.\)')

Write-Host 'Step 3, Shell Launcher feature off and needs a restart before it works'
Reset @{ ShellLauncher = 'Disabled'; FeatureRestart = $true; NoWesl = $true }
New-Item -ItemType Directory -Force (Split-Path $Exe) | Out-Null; Set-Content $Exe 'exe'
$r = Run 3
Check 'exit 1, says restart then rerun step 3, shell untouched, no restart' ($r.Code -eq 1 -and $r.Out -match 'Restart the machine, then run step 3 again' -and
  $r.Out -match "Failed at +Checking SelfBooker's shell" -and -not $W.Shell -and -not ($W.Calls -match '^shutdown'))

Write-Host 'setup_kiosk, all three steps in one run (UK)'
$all = Get-Content -Raw (Join-Path $PSScriptRoot '../setup_kiosk.ps1')
$sources = Get-ChildItem (Join-Path $PSScriptRoot '..') -File | Where-Object Name -match '^\d-'
Check 'the three steps, in order' (($sources.Name -join ',') -eq '1-FreedomPay.ps1,2-Kiosk-App.txt,3-Shell-Lock.txt')
Check 'embeds the current step scripts (else run Build-Setup-Kiosk.ps1)' (@($sources | Where-Object {
  -not $all.Contains(((Get-Content -Raw $_.FullName).TrimEnd() -replace '(?m)^if \(\$PSCommandPath\) \{ exit \$exitCode \}.*\z', '$exitCode')) }).Count -eq 0)
Check 'writes no script files and starts no other PowerShell' ($all -notmatch 'Set-Content|Out-File|powershell\.exe|-EncodedCommand')
Reset
$r = Run setup_kiosk (@('-Region', 'UK', '-Terminal', 'TS') + $Ids)
Check 'exit 0, all three steps run in order' ($r.Code -eq 0 -and $r.Out -match 'ALL 3 STEPS PASSED' -and
  (([regex]::Matches($r.Out, '=== WKG Kiosk v2 step (\d)') | ForEach-Object { $_.Groups[1].Value }) -join ',') -eq '1,2,3')
Check 'machine ends locked down with the app provisioned' ($W.Shell -eq $Exe -and $W.Enabled -and $W.TaskArgs -eq "/S /KIOSKID=$KioskId /WORKSTATIONID=WKG-POS-617 /APIKEY=$ApiKey /APIURL=`"https://api.weknow.technology/api`" /FLEETURL=`"wss://api.weknow.technology`"")
$log = Get-Content -Raw -LiteralPath 'C:\installation.log'
Check 'saves what it printed to C:\installation.log, never the API key' ($log -match '=== setup_kiosk on WKG-POS-617 at .* - output also saved to C:.installation\.log' -and
  $log -match 'OK Feature enabled' -and $log -match 'Restart +in 15s' -and $log -match 'ALL 3 STEPS PASSED' -and -not $log.Contains($ApiKey))

Write-Host 'setup_kiosk again on the finished kiosk (Kato running)'
$W.Kato = $true; $W.TaskArgs = $null
$r = Run setup_kiosk (@('-Region', 'UK', '-Terminal', 'TS') + $Ids)
Check 'adds this run to the log after the first' ([regex]::Matches((Get-Content -Raw -LiteralPath 'C:\installation.log'), '=== setup_kiosk on ').Count -eq 2)
Check 'exit 0, every step skips its work, machine not restarted' ($r.Code -eq 0 -and $r.Out -match 'ALL 3 STEPS PASSED' -and -not ($W.Calls -match '^(cmd updateNewPal|Cim Set|shutdown)') -and
  -not ($W.Calls -match '\.exe$') -and -not $W.TaskArgs -and $r.Out -match 'Restart +not needed')

Write-Host 'setup_kiosk, a setting changed once at the top reaches every step'
Reset
$alt = 'C:\Users\SelfBooker\Installers'
$global:RequireVersion = '9.9.9' # a step-only option: the runner must not pass it on, even if a variable has that name
try { $r = Run setup_kiosk (@('-Region', 'UK', '-Terminal', 'TS') + $Ids + @('-InstallerDir', $alt)) } finally { Remove-Variable RequireVersion -Scope Global }
Check 'step 2 saves to it and installs from it' ($r.Code -eq 0 -and (Test-Path -LiteralPath "$alt\Kiosk Setup 1.2.3.exe") -and
  -not (Test-Path -LiteralPath $Installer) -and $r.Out -match 'Checking C:.Users.SelfBooker.Installers for the latest build')

Write-Host 'setup_kiosk, step 1 fails'
Reset @{ MsiResult = 'failed' }
$r = Run setup_kiosk (@('-Region', 'UK', '-Terminal', 'TS') + $Ids)
Check 'exit 1, stops at step 1, later steps never run' ($r.Code -eq 1 -and $r.Out -match 'STOPPED at 1-FreedomPay' -and
  $r.Out -match 'Failed at +Installing FCC 5\.3\.2\.15 silently' -and
  (([regex]::Matches($r.Out, '=== WKG Kiosk v2 step (\d)') | ForEach-Object { $_.Groups[1].Value }) -join ',') -eq '1' -and -not $W.Shell)
Check 'the log shows where it stopped' ((Get-Content -Raw -LiteralPath 'C:\installation.log') -match 'Failed at +Installing FCC[\s\S]*STOPPED at 1-FreedomPay')

Write-Host 'setup_kiosk, log file cannot be written'
Reset
$r = Run setup_kiosk (@('-Region', 'UK', '-Terminal', 'TS') + $Ids + @('-LogFile', 'C:\no-such-folder\installation.log'))
Check 'exit 0, the setup still runs' ($r.Code -eq 0 -and $r.Out -match 'ALL 3 STEPS PASSED' -and $W.Shell -eq $Exe)

Write-Host 'setup_kiosk, IDs not set'
Reset
$r = Run setup_kiosk @('-Region', 'UK', '-Terminal', 'TS')
Check 'exit 1 before anything runs' ($r.Code -eq 1 -and $r.Out -match 'Set KioskId, ApiKey at the top of the script before running' -and $W.Calls.Count -eq 0)

Write-Host 'setup_kiosk, terminal not set'
Reset
$r = Run setup_kiosk (@('-Region', 'AU') + $Ids)
Check 'exit 1 before anything runs' ($r.Code -eq 1 -and $r.Out -match 'Set Terminal at the top of the script before running' -and $W.Calls.Count -eq 0)

Write-Host 'setup_kiosk pasted into a PowerShell window, values set at the top'
Reset
$pasted = $all.Replace('{UK|DE|ES|PT|CZ|AU|US}', 'UK').Replace('{TS|NonTS}', 'TS').Replace('{KIOSK_ID_FROM_COMMAND_CENTRE}', $KioskId).Replace('{API_KEY_FROM_COMMAND_CENTRE}', $ApiKey)
$out = & ([scriptblock]::Create($pasted)) 6>&1 | Out-String # an exit here would end this test run: no 'All checks passed'
Check 'runs all three steps and returns without exiting (exit would close the window)' ($out -match 'ALL 3 STEPS PASSED' -and $W.Shell -eq $Exe)

Write-Host 'Each step pasted into a PowerShell window, values set at the top'
$fill = @{ '{UK|DE|ES|PT|CZ|AU|US}' = 'UK'; '{TS|NonTS}' = 'TS'; '{KIOSK_ID_FROM_COMMAND_CENTRE}' = $KioskId; '{API_KEY_FROM_COMMAND_CENTRE}' = $ApiKey }
Reset
$codes = foreach ($f in $sources) {
  $text = Get-Content -Raw $f.FullName
  foreach ($k in $fill.Keys) { $text = $text.Replace($k, $fill[$k]) }
  $exitCode = $null
  $null = . ([scriptblock]::Create($text)) 6>&1 # an exit here would end this test run: no 'All checks passed'
  $exitCode
}
Check 'each runs and returns without exiting (exit would close the window), result in $exitCode' (($codes -join ',') -eq '0,0,0' -and $W.Shell -eq $Exe)

Write-Host 'Every script survives being pasted line by line into PowerShell 5.1 (N-central Take Control)'
# The console runs what has been pasted as soon as it parses. PowerShell 5.1 counts a try with its catch
# still to come (or a do with its while) as complete, so the keyword on the next line is run on its own.
$parts = 'MissingEndCurlyBrace|MissingTerminatorMultiLineComment|TerminatorExpected|MissingEndParenthesis|IncompleteHereString|ExpectedExpression|EmptyPipeElement|MissingExpression|MissingClosingBracket'
$scripts = Get-ChildItem (Join-Path $PSScriptRoot '..') -File | Where-Object Name -match '^(\d-.*|setup_kiosk\.ps1)$'
$early = foreach ($f in $scripts) {
  $buf = @(); $n = 0
  foreach ($line in (Get-Content -LiteralPath $f.FullName)) {
    $n++; $buf += $line, ''; $errs = $null # Take Control doubles every line break
    [void][System.Management.Automation.Language.Parser]::ParseInput(($buf -join "`n"), [ref]$null, [ref]$errs)
    $waiting = @($errs | Where-Object IncompleteInput)
    if ($waiting -and @($waiting | Where-Object ErrorId -match $parts)) { continue } # still inside braces, a comment or a string
    if ($waiting -or $errs) { "$($f.Name):$n" }
    $buf = @()
  }
}
# the extra blank lines must not change the code either (e.g. a line continued with a backtick)
$changed = foreach ($f in $scripts) {
  $text = Get-Content -LiteralPath $f.FullName
  $count = { param($t) $e = $null; ([System.Management.Automation.Language.Parser]::ParseInput($t, [ref]$null, [ref]$e)).FindAll({ $args[0] -is [System.Management.Automation.Language.StatementAst] }, $true).Count }
  if ((& $count ($text -join "`n")) -ne (& $count ($text -join "`n`n"))) { $f.Name }
}
Check "no statement cut short ($(@($scripts).Count) scripts)" (@($scripts).Count -eq 5 -and -not $early)
Check 'doubled line breaks parse to the same statements' (-not $changed)
if ($early) { Write-Host "    cut short at: $($early -join ', ')" }

Remove-PSDrive C -Force
if ($failures) { Write-Host "$failures check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host 'All checks passed' -ForegroundColor Green

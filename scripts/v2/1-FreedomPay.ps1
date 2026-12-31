<#
  v2, step 1 of 4. Guide: Part 2, Option A (by hand: Appendix A.1-A.2).
  Appendix A.1-A.2 (FreedomPay FCC, PAL flashing) for one region and card terminal:
    1. Install FCC - skipped if its services already exist
    2. Apply the WeKnow configuration:
       a. delete HKEY_LOCAL_MACHINE\SOFTWARE\Freedompay\Atlas\PAL
       b. copy the config into the FCC folder, and run the PAL package
       c. restart FreewayServerService, then FreewayClientService
    3. Verify the build: both services Running; the log shows Lane Open,
       Successfully pushed and PalWriteSucceeded
  AU and US have a second package (AU: the supplement, US: the updated profile.dat), run the same
  way once the log shows the first was taken.
  A rerun skips 2a, the packages (and their downloads) and 3's log check that the last run got to,
  and restarts the services only if the config changed.
  With $Uat (or -Uat) the four payment URLs in the config go to FreedomPay's UAT instead of live.
  Rerun with or without it to switch: the config is replaced and the services restarted.
  Run as SYSTEM, with the PDQ plugged in. Next: 2-Kiosk-App.txt
#>

$Region = '{UK|DE|ES|PT|CZ|AU|US}'
$Terminal = '{TS|NonTS}' # the card terminal: TS has a touchscreen (Lane/3600TS), NonTS does not (Lane/3600, Lane/5000)
$Uat = $false # $true: a test kiosk, payments go to FreedomPay UAT. $false: live
$FccFeedUrl = 'https://wkgdevstore.blob.core.windows.net/kiosk/FCC/'

# The PAL packages for each region and terminal, run in this order. In the feed, under <region>/<terminal>/:
# config/ holds the two config files, and each package's folder its Files, profile.dat and updateNewPal.bat.
# Log: what the FCC log must show once the package is taken, if not Lane Open, Successfully pushed, PalWriteSucceeded
$usProfile = @{ Name = 'US_FCC_change'; Files = @(); Log = 'Lane Open' } # only the updated profile.dat, for both US terminals
$packages = [ordered]@{
  'UK TS' = @{ Name = 'Lane3600TS_UPP07_96_00_0005_UK_EMV_OfflinePIN_A_20241003'; Files = 'config-regional.upp-L3600TS.palpkg' }
  'DE TS' = @{ Name = 'Lane3600TS_UPP07_96_00_0005_DE_EMV_OnlinePIN_NoDebit_A_20240814'; Files = 'config-regional.upp-L3600TS.palpkg' }
  'ES TS' = @{ Name = 'Lane3600TS_UPP07_96_00_0005_ES_EMV_OnlinePIN_NoDebit_A_20250328'; Files = 'config-regional.upp-L3600TS.palpkg' }
  'PT TS' = @{ Name = 'Lane3600TS_UPP07_96_00_0005_PT_EMV_OnlinePIN_NoDebit_A_20240814'; Files = 'config-regional.upp-L3600TS.palpkg' }
  'CZ TS' = @{ Name = 'Lane3600TS_UPP07_96_00_0005_CZ_EMV_OnlinePIN_NoDebit_A_20250127'; Files = 'config-regional.upp-L3600TS.palpkg' }
  'CZ NonTS' = @{ Name = 'Lane3600_UPP07_96_00_0005_CZ_EMV_OnlinePIN_NoDebit_A_20250127'; Files = 'config-regional.upp-L3600.palpkg' }
  'AU NonTS' = @{ Name = 'lane5000_ram_pal_au_2'; Files = 'baseconfig.ram-LANE5000.palpkg', 'firmware-2251AUS.ram-LANE5000.palpkg' },
    @{ Name = 'AU_supplement'; Files = 'emv-onlinePIN-au-cs.ram.palpkg'; Log = 'Successfully pushed package emv_au_currencyselect', 'Profile push completed successfully' }
  'US TS' = @{ Name = 'Lane3600TS_UPP07_83_70_0002_US_MultiOGZ_EMV_OnlinePIN_Debit'; Files = 'baseconfig.upp-L3600TS.palpkg', 'firmware.upp-L3600TS.palpkg' },
    $usProfile
  'US NonTS' = @{ Name = 'Lane3600_UPP07_84_76_0003_US_MultiOGZ_EMV_OnlinePIN_Debit'; Files = 'baseconfig.upp-L3600.palpkg', 'firmware.upp-L3600.palpkg' },
    $usProfile
}
$configFiles = 'FreeWayClientService.exe.config', 'FreeWayServerService.exe.config'
$livePay = 'https://cs.freedompay.us/' # twice in each config file. The feed's configs are the live ones
$uatPay = 'https://cs.uat.freedompay.com/'

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue' # the progress bar slows large downloads badly on PowerShell 5.1
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$start = Get-Date
$summary = [ordered]@{}
$script:warnings = @()
$script:current = ''

function Stamp { "[{0,5:n1}s]" -f ((Get-Date)-$start).TotalSeconds }
function Step($m) { $script:current = $m; Write-Host "$(Stamp) $m" }
function Ok($m) { Write-Host "$(Stamp) OK $m" -ForegroundColor Green }
function Warn($m) { $script:warnings += $m; Write-Host "$(Stamp) ! $m" -ForegroundColor Yellow }
function Show-Summary {
  Write-Host 'Summary:'
  foreach ($k in $summary.Keys) { Write-Host ("  {0,-12} {1}" -f $k, $summary[$k]) }
  foreach ($w in $script:warnings) { Write-Host "  Warning      $w" -ForegroundColor Yellow }
}

# Downloads <feed>/<relative path> into $dir; each path segment is URL-escaped
function Get-FccFile($rel, $dir) {
  $url = $FccFeedUrl.TrimEnd('/') + '/' + ((($rel -split '/') | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/')
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $target = Join-Path $dir (Split-Path -Leaf $rel)
  Invoke-WebRequest -Uri $url -OutFile "$target.download" -UseBasicParsing
  Move-Item -LiteralPath "$target.download" -Destination $target -Force
  Ok ("Downloaded {0} ({1:n0} KB)" -f $rel, ((Get-Item -LiteralPath $target).Length / 1KB))
  $target
}

# The service the guide names, e.g. FreewayServerService = display name "Freeway Server Service" (service FCCServerSvc)
function Get-FccService($guideName) {
  Get-Service | Where-Object { ($_.DisplayName -replace ' ') -eq $guideName } | Select-Object -First 1
}

# The text of a log file from byte $from on (from the start if it was rotated), read while FCC still has it open
function Get-LogTextSince($path, [long]$from) {
  $s = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
  try {
    if ($s.Length -lt $from) { $from = 0 }
    $null = $s.Seek($from, 'Begin')
    (New-Object IO.StreamReader($s)).ReadToEnd()
  } finally { $s.Dispose() }
}

# 2c and the first half of 3: restart the services in order, then check both are Running
function Restart-Fcc {
  Step "Restarting $server, then $client"
  Restart-Service -Name $server -Force
  Restart-Service -Name $client -Force
  Ok 'Services restarted'
  Step 'Checking both services are Running'
  $stopped = @($server, $client | Where-Object { (Get-Service -Name $_).Status -ne 'Running' })
  if ($stopped) { throw "Not running: $($stopped -join ', ')" }
  $summary['Services'] = 'FreewayServerService, FreewayClientService Running'
  Ok 'Both Running'
}

try {
  $names = 'Region', 'Terminal', 'FccFeedUrl', 'Uat'
  for ($i = 0; $i -lt $args.Count; $i += 2) {
    $name = "$($args[$i])".TrimStart('-').TrimEnd(':')
    if ($name -notin $names) { throw "Unknown parameter '$($args[$i])'. Use: -$($names -join ', -')" }
    if ($name -eq 'Uat') { $Uat = $true; $i--; continue } # a flag: no value follows it
    Set-Variable -Name $name -Value "$($args[$i + 1])"
  }

  Write-Host ""
  Write-Host "=== WKG Kiosk v2 step 1 - FreedomPay FCC ($Region $Terminal, $(if ($Uat) { 'UAT' } else { 'live' })) on $env:COMPUTERNAME ==="
  Write-Host ""

  Step 'Validating parameters'
  $kind = "$Region $Terminal"
  if ($packages.Keys -cnotcontains $kind) { throw "Region and Terminal must be one of $($packages.Keys -join ', '), not '$kind'" }
  if ($FccFeedUrl -notmatch '^https://\S+$') { throw "FccFeedUrl is not an https:// link: '$FccFeedUrl'" }
  $pkgs = @($packages[$kind])
  $feedDir = "$Region/$Terminal"
  $fccDir = 'C:\Program Files (x86)\FreedomPay\FreewayCommerceConnect'
  $logDir = 'C:\ProgramData\FreedomPay\Freeway Commerce Connect\log'
  $palKey = 'HKLM\SOFTWARE\Freedompay\Atlas\PAL'
  $markKey = 'HKLM\SOFTWARE\WeKnow\Kiosk' # ours: PalPackage = the last package run here, with the services back up
  $work = Join-Path ([IO.Path]::GetTempPath()) "WKG-FCC-$Region-$Terminal"
  Ok "Region $Region, terminal $Terminal"

  # --- 1. Install FCC ----------------------------------------------------------
  Step 'Checking FreedomPay FCC'
  $server = Get-FccService FreewayServerService
  $client = Get-FccService FreewayClientService
  if ($server -and $client) {
    Ok 'FCC already installed - skipping the install'
    $summary['FCC'] = 'already installed (not reinstalled)'
  } else {
    $fccExe = Get-FccFile 'FCC_5.3.2.15/FreewayCommerceConnect.exe' $work
    $msiLog = Join-Path $work 'fcc-install.log'
    Remove-Item -LiteralPath $msiLog -Force -ErrorAction SilentlyContinue

    Step 'Installing FCC 5.3.2.15 silently with the Appendix A.1 choices (max 10 min)'
    # The launcher hands its arguments to Windows Installer. Appendix A.1's choices, as a logged manual install recorded them:
    #   SKIP_AMA_CHECKS=true  skip the RUS activation
    #   ADDLOCAL=...          Custom: Freeway POI Drivers (USBDriver) + Freeway Server Service (FCCServer); FCCClient, WixSwidTag came with them
    $p = Start-Process -FilePath $fccExe -ArgumentList "/qn /l*v `"$msiLog`" SKIP_AMA_CHECKS=true ADDLOCAL=FCCClient,USBDriver,FCCServer,WixSwidTag" -PassThru
    $null = $p.Handle # without it, ExitCode can come back empty on PowerShell 5.1
    if (-not $p.WaitForExit(600000)) { throw 'FCC installer still running after 10 min - did its activation window open?' }
    # the launcher can exit before Windows Installer does, so the log's last line is the result
    $by = (Get-Date).AddMinutes(10)
    do {
      $text = if (Test-Path -LiteralPath $msiLog) { Get-Content -LiteralPath $msiLog -Raw } else { '' }
      if ($text -match '-- Installation (completed successfully|failed)') { break }
      Start-Sleep 5
    } while ((Get-Date) -lt $by)
    if ($text -notmatch '-- Installation completed successfully') { throw "FCC install failed, exit $($p.ExitCode) (log: $msiLog)" }
    $server = Get-FccService FreewayServerService
    $client = Get-FccService FreewayClientService
    if (-not ($server -and $client)) {
      throw 'FCC installer finished but FreewayServerService / FreewayClientService do not exist'
    }
    Ok 'FCC installed'
    $summary['FCC'] = 'installed 5.3.2.15'
  }
  $server = $server.Name
  $client = $client.Name

  Step "Downloading the $Region $Terminal config"
  $configDir = Join-Path $work 'config'
  foreach ($f in $configFiles) { $null = Get-FccFile "$feedDir/config/$f" $configDir }
  if ($Uat) {
    Step 'Pointing the config at FreedomPay UAT'
    $latin1 = [Text.Encoding]::GetEncoding(28591) # one byte per character: the rest of the file stays byte for byte
    foreach ($f in $configFiles) {
      $path = Join-Path $configDir $f
      $text = $latin1.GetString([IO.File]::ReadAllBytes($path))
      $found = [regex]::Matches($text, [regex]::Escape($livePay)).Count
      if ($found -ne 2) { throw "$f has $found live payment URLs, expected 2 - not applied" }
      [IO.File]::WriteAllBytes($path, $latin1.GetBytes($text.Replace($livePay, $uatPay)))
    }
    Ok "Four payment URLs set to $uatPay"
  }

  Step 'Checking which PAL package the terminal last took'
  # /reg:64 is the key Registry Editor shows, whatever the bitness of this shell
  $applied = foreach ($l in @(cmd /c "reg query `"$markKey`" /v PalPackage /reg:64 2>nul")) { if ($l -match '^\s*PalPackage\s+REG_SZ\s+(.+?)\s*$') { $Matches[1] } }
  $taken = [array]::IndexOf(@($pkgs.Name), "$applied") # -1: none of these, so all of them
  $todo = @($pkgs | Select-Object -Skip ($taken + 1))
  if ($todo) { Ok $(if ($applied) { "$applied - running $($todo.Name -join ', then ')" } else { "none recorded - running $($todo.Name -join ', then ')" }) }
  else { Ok "$applied already taken - not running it again" }

  # --- 2a. Delete the PAL registry key -------------------------------------------
  if ($todo) {
    Step "Downloading the $Region $Terminal PAL package$(if ($todo.Count -gt 1) { 's' })"
    foreach ($p in $todo) {
      $p.Dir = Join-Path $work $p.Name # local folder holding only the package
      Remove-Item -LiteralPath $p.Dir -Recurse -Force -ErrorAction SilentlyContinue
      foreach ($f in @($p.Files) + 'profile.dat', 'updateNewPal.bat') { $null = Get-FccFile "$feedDir/$($p.Name)/$f" $p.Dir }
    }
  }
  if ($taken -lt 0) { # only before the first package: deleting it makes the terminal take everything again
    Step "Deleting HKEY_LOCAL_MACHINE\SOFTWARE\Freedompay\Atlas\PAL"
    cmd /c "reg query `"$palKey`" /reg:64 >nul 2>&1"
    if ($LASTEXITCODE -eq 0) {
      cmd /c "reg delete `"$palKey`" /f /reg:64 >nul 2>&1"
      cmd /c "reg query `"$palKey`" /reg:64 >nul 2>&1"
      if ($LASTEXITCODE -eq 0) { throw "Could not delete $palKey" }
      $summary['Registry'] = 'deleted HKEY_LOCAL_MACHINE\SOFTWARE\Freedompay\Atlas\PAL'
    } else {
      $summary['Registry'] = 'Atlas\PAL key was not present'
    }
    Ok $summary['Registry']
  }

  # --- 2b. Copy the config --------------------------------------------------------
  Step "Copying the $Region $Terminal config into $fccDir"
  $changed = @($configFiles | Where-Object {
    $dest = Join-Path $fccDir $_
    -not (Test-Path -LiteralPath $dest) -or (Get-FileHash -LiteralPath $dest).Hash -ne (Get-FileHash -LiteralPath (Join-Path $configDir $_)).Hash
  })
  if ($changed) {
    foreach ($f in $configFiles) { Copy-Item -LiteralPath (Join-Path $configDir $f) -Destination $fccDir -Force }
    Ok "$($configFiles -join ', ') copied"
    $summary['Config'] = "$Region $Terminal ($feedDir/config)"
  } else {
    Ok 'Already in place'
    $summary['Config'] = "$Region $Terminal ($feedDir/config), already in place"
  }
  $summary['Payments'] = if ($Uat) { "UAT ($uatPay) - test cards only" } else { "live ($livePay)" }

  if (-not $todo) {
    $summary['PAL'] = "$applied, already taken (not run again; to force it, delete PalPackage in HKEY_LOCAL_MACHINE\SOFTWARE\WeKnow\Kiosk)"
    # UAT: restart anyway, so FCC cannot still be running on live settings loaded earlier
    if ($changed -or $Uat) { Restart-Fcc } else { $summary['Services'] = 'not restarted - PAL package and config unchanged' }
    $summary['Log'] = 'not checked - PAL package not run again'
  }

  # --- 2b-3, per package: run it, restart the services in order, check the log -----
  $seen = @()
  for ($n = 0; $n -lt $todo.Count; $n++) {
    $p = $todo[$n]
    Step "Running PAL package $($p.Name)"
    # FCC appends to its log all day, so only what is written from here on counts.
    # From here, not from the restart below: the terminal can take the package while the .bat runs
    $logSizes = @{}
    Get-ChildItem -LiteralPath $logDir -File -ErrorAction SilentlyContinue | ForEach-Object { $logSizes[$_.FullName] = $_.Length }
    $palStarted = Get-Date
    Push-Location -LiteralPath $p.Dir
    try { cmd /c "updateNewPal.bat <nul" | Out-Host; $code = $LASTEXITCODE } finally { Pop-Location } # <nul: unattended, nobody to press a key
    if ($code -ne 0) { throw "updateNewPal.bat exited with $code" }
    Ok 'PAL package run'
    $summary['PAL'] = @($todo[0..$n].Name) -join ', then '

    Restart-Fcc

    # recorded now, not after the log check: on a terminal that already has the package FCC may never log the push
    cmd /c "reg add `"$markKey`" /v PalPackage /t REG_SZ /d `"$($p.Name)`" /f /reg:64 >nul"
    if ($LASTEXITCODE -ne 0) { Warn "Could not record $($p.Name) in $markKey - the next run will apply it again" }

    $want = if ($p.Log) { @($p.Log) } else { 'Lane Open', 'Successfully pushed', 'PalWriteSucceeded' }
    Step "Waiting for $($want -join ', ') in the FCC log (max 120s)"
    $by = (Get-Date).AddSeconds(120)
    do {
      $text = (Get-ChildItem -LiteralPath $logDir -File -ErrorAction SilentlyContinue | Where-Object LastWriteTime -ge $palStarted |
        ForEach-Object { Get-LogTextSince $_.FullName ([long]$logSizes[$_.FullName]) }) -join "`n"
      $missing = @($want | Where-Object { $text -notmatch [regex]::Escape($_) })
      if ($missing) { Start-Sleep 3 }
    } while ($missing -and (Get-Date) -lt $by)
    if ($missing -and $n -lt $todo.Count - 1) {
      throw "FCC log has no $($missing -join ', ') for $($p.Name), so $($todo[$n + 1].Name) was not run - check the PDQ, then run this step again"
    }
    if ($missing) {
      Warn "FCC log has no $($missing -join ', ') - check the PDQ, then the guide's 'Card terminal and FCC problems'"
      $summary['Log'] = 'checks INCOMPLETE - do not hand the machine on'
    } else {
      $seen += $want -join ', '
      $summary['Log'] = $seen -join '; '
    }
  }

  Write-Host ""
  Write-Host ("=== SUCCESS in {0:n1}s ===" -f ((Get-Date)-$start).TotalSeconds) -ForegroundColor Green
  Show-Summary
  Write-Host "Next: 2-Kiosk-App.txt"
  Write-Host ""
  $exitCode = 0
} catch { # on the same line as the }: pasted into PowerShell 5.1, a } alone on its line runs the try without it
  Write-Host ""
  Write-Host ("=== FAILED after {0:n1}s ===" -f ((Get-Date)-$start).TotalSeconds) -ForegroundColor Red
  Write-Host $_.Exception.Message -ForegroundColor Red
  $summary['Failed at'] = $script:current
  Show-Summary
  Write-Host ""
  $exitCode = 1
}
if ($PSCommandPath) { exit $exitCode } # run as a file (N-central script repository): report the result. Pasted, exit would close the window

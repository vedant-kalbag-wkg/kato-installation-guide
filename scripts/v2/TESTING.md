# Testing the v2 install scripts

The guide now uses these (Part 2, Option A). Test each step on its own, in order, and only move on once its summary is clean.

| Step | Script | What it does |
|---|---|---|
| 1 | `1-FreedomPay.ps1` | Installs FCC (if missing), applies the config and PAL package(s) for the region and card terminal, restarts the services, checks the log |
| 2 | `2-Kiosk-App.txt` | Downloads the latest Kato build from the feed (checking its sha512), installs it for SelfBooker, checks the version and identity file |
| 3 | `3-Telemetry.txt` | Installs Grafana Alloy, which sends the kiosk's health to Command Centre |
| 4 | `4-Shell-Lock.txt` | Makes Kiosk.exe SelfBooker's shell with Shell Launcher |

Every script ends with `=== SUCCESS ===` or `=== FAILED ===`, a `Summary:` and, on failure, a `Failed at` line naming the step it stopped on. Save the console output of every run.

## Before you start

- A test machine ready for the guide's Part 2: Windows activated, SelfBooker account created. Step 1 does Appendix A.1-A.2 itself.
- The PDQ plugged in (step 1 checks the terminal takes the PAL package).
- A test kiosk in Command Centre: its Kiosk ID and an API key (step 2). The machine must already be renamed to its label, e.g. `WKG-POS-XXX`: step 2 uses the computer name as the Workstation ID.
- For a UAT run, a test kiosk in the **dev** Command Centre instead: the live Kiosk ID and API key don't work with `-Uat`.
- Outbound HTTPS to `github.com`, `objects.githubusercontent.com` and the telemetry host (step 3).
- The four scripts copied onto the machine, each saved with a `.ps1` ending instead of `.txt`.

Run every script from an **admin PowerShell**:

```
powershell -ExecutionPolicy Bypass -File C:\<script>.ps1 [-Name value ...]
```

The final check (see the end) is running them as SYSTEM from N-central. Each script can also be pasted whole into N-central Take Control after setting the values at its top: it runs to its SUCCESS or FAILED summary without closing the window (it only exits with a code when run as a file). The step tests check every script still parses the same when pasted line by line into PowerShell 5.1, with Take Control's doubled line breaks.

## Step 1 - FreedomPay

**Setup:** uninstall Freeway Commerce Connect in Settings > Apps, so the script does the install itself.

```
powershell -ExecutionPolicy Bypass -File C:\1-FreedomPay.ps1 -Region UK -Terminal TS
```

Use your region and card terminal. `TS` has a touchscreen (Lane/3600TS), `NonTS` does not (Lane/3600, Lane/5000):

| Region | Terminal |
|---|---|
| `UK`, `DE`, `ES`, `PT` | `TS` |
| `CZ`, `US` | `TS` or `NonTS` |
| `AU` | `NonTS` |

**Pass if:**

- Exit is `=== SUCCESS ===` and no installer or activation window appears.
- The summary reads:
  - `FCC        installed 5.3.2.15`
  - `Registry   deleted HKEY_LOCAL_MACHINE\SOFTWARE\Freedompay\Atlas\PAL` (or `Atlas\PAL key was not present`)
  - `Config     <region> <terminal> (...)`
  - `Payments   live (https://cs.freedompay.us/)`
  - `PAL        <package>`, e.g. `Lane3600TS_..._UK_...`
  - `Services   FreewayServerService, FreewayClientService Running`
  - `Log        Lane Open, Successfully pushed, PalWriteSucceeded`
- The "Waiting for Lane Open..." step only counts log lines written since the PAL package started, so old lines can't pass it. It usually takes a while, but can pass at once if the terminal took the package while the .bat ran.

**AU and US run a second package** once the log shows the first was taken. Pass if the summary has both:

- `PAL        <first package>, then AU_supplement` (AU) or `<first package>, then US_FCC_change` (US)
- `Log        Lane Open, Successfully pushed, PalWriteSucceeded; ...`, ending in `Successfully pushed package emv_au_currencyselect, Profile push completed successfully` (AU) or `Lane Open` (US)

If the log never shows the first package, step 1 fails and doesn't run the second. Check the PDQ, then run step 1 again.

**Check by hand:**

- Services: Freeway Server Service and Freeway Client Service are Running.
- `C:\Program Files (x86)\FreedomPay\FreewayCommerceConnect\FreeWayClientService.exe.config` has the region's settings, e.g. `en-GB` and `GBP` for UK.
- Registry Editor: `HKEY_LOCAL_MACHINE\SOFTWARE\Freedompay\Atlas\PAL` is gone, or was recreated by FCC after the restart.
- The PDQ shows the lane open.

**Then run it again** without uninstalling, same region. Pass if the summary says:

- `FCC        already installed (not reinstalled)`
- `Config     <region> <terminal> (...), already in place`
- `Payments   live (https://cs.freedompay.us/)`
- `PAL        <package>, already taken (not run again; ...)`
- `Services   FreewayServerService, FreewayClientService Running` (a rerun always restarts them, which stops card payments for a moment)
- `Log        not checked - PAL package not run again`

Step 1 records the package in `HKEY_LOCAL_MACHINE\SOFTWARE\WeKnow\Kiosk` (`PalPackage`) once the package has run without errors and both services are Running, even if the log never shows the push. A run where the package fails records nothing. For AU and US it is the last package that ran, so a rerun carries on from there. A different region or terminal runs its package(s), restarts the services and checks the log as normal. If the PDQ is swapped for another device, delete `PalPackage` so the package is applied to it.

**UAT (test kiosks only):** run it again with `-Uat` added (no value after it). Pass if:

- The first line says `UAT` and the summary says `Payments   UAT (https://cs.uat.freedompay.com/) - test cards only`.
- In `C:\Program Files (x86)\FreedomPay\FreewayCommerceConnect`, `freewayUrl` and `cardStorUrl` in `FreeWayClientService.exe.config`, and `freewayServer` and `cardStorUrl` in `FreeWayServerService.exe.config`, start with `https://cs.uat.freedompay.com/`.
- Run once more without `-Uat`, the summary says `Payments   live (...)` and those four start with `https://cs.freedompay.us/`.

**If it fails:**

- `FCC install failed`: send `%TEMP%\WKG-FCC-<Region>-<Terminal>\fcc-install.log`. When run as SYSTEM, the folder is `C:\Windows\SystemTemp\WKG-FCC-<Region>-<Terminal>` on newer Windows, or `C:\Windows\Temp\WKG-FCC-<Region>-<Terminal>`.
- `... live payment URLs, expected 2 - not applied` (`-Uat` only): the feed's config has changed, and nothing was applied. Report it.
- `Log checks INCOMPLETE`: check the PDQ is connected, then follow the guide's "Card terminal and FCC problems".

## Step 2 - Kiosk App

Run from an admin PowerShell. SelfBooker can be signed in (the app installs in its session and the 30s start check runs) or not (the app installs in the background and the start check is skipped):

```
powershell -ExecutionPolicy Bypass -File C:\2-Kiosk-App.ps1 -KioskId <uuid> -ApiKey <kcs_...>
```

**Pass if:**

- `=== SUCCESS ===`, with the summary lines:
  - `Installer  C:\Users\SelfBooker\Documents\Kiosk Setup <version>.exe (v<version>, sha512 verified)`, where `<version>` matches the `version:` line in https://wkgdevstore.blob.core.windows.net/kiosk/latest.yml. If that build is already in Documents it isn't downloaded again: `(v<version>, already present, sha512 verified)`.
  - `App        v<version> installed for SelfBooker, identity matches <WKG-POS-XXX>, printer ...`
  - `Launch     Kato ran for 30s as SelfBooker, then was closed`
- With SelfBooker signed in: `OK User present and logged on - installing in their session`.
- With SelfBooker **not** signed in (new, test this on hardware): `OK User present, not signed in - installing as SelfBooker in the background`. The install runs as SelfBooker without a session: a scheduled task registered with SelfBooker's password. Step 2 reads the password the machine already keeps for SelfBooker's automatic sign-in (`OK Using SelfBooker's stored sign-in password`), never prints or saves it, and fails with `sign in as SelfBooker` if automatic sign-in isn't set up. (Windows refuses a no-password task on these kiosks, even to SYSTEM.) Windows also needs the **Log on as a batch job** right for this, which SelfBooker (a standard user) lacks, so step 2 gives it to SelfBooker for the install and takes it back straight after, even if the install fails. It adds and removes only SelfBooker's entry, the way Local Security Policy does, and leaves the other accounts alone. The summary says `Rights       'Log on as a batch job' given to SelfBooker for the install, then taken back` and `Launch     not checked - SelfBooker was not signed in; the restart in step 4 starts Kato`. Check by hand as below, and that Local Security Policy > User Rights Assignment > Log on as a batch job lists only Administrators, Backup Operators and Performance Log Users afterwards.

Step 2 ends by starting Kato as SelfBooker for 30s, then closing it. If Kato closes on its own, e.g. because of a wrong API endpoint, step 2 fails with `Kato closed within 30s of starting`. You'll see Kato appear briefly on SelfBooker's screen.

After installing, step 2 checks the version Kiosk.exe reports (its file properties) is the one in latest.yml, and fails with `Kiosk.exe reports v<x> after the install, expected v<version>` if not.

**Then run it again (new, test this on hardware):** it doesn't download or reinstall: `OK v<version> installed, the latest; identity matches - not reinstalling`, with `Installer  not needed - the latest version is already installed` and `App        v<version> already installed (not reinstalled) ...`. It needs neither the installer in Documents nor SelfBooker's password, so no batch right is given. It reinstalls if Kiosk.exe reports an older version (`v<old> installed - updating to v<version>`), or if the identity file has a different Kiosk ID, Workstation ID or API key (`... the identity file has a different API key - reinstalling`; the key itself is never shown). If Kato is already running as SelfBooker (locked down), the start check just confirms that, with no 30s wait.

**Check by hand:**

- `C:\Users\SelfBooker\AppData\Local\Programs\Kiosk\Kiosk.exe` exists, and its Properties > Details > Product version matches latest.yml.
- `C:\Users\SelfBooker\AppData\Roaming\WKG Kiosk\kiosk-identity.json` has your Kiosk ID and Workstation ID, and (new) `apiBaseUrl` `https://api.weknow.technology/api` and `fleetSocketUrl` `wss://api.weknow.technology`. Step 2 passes these to the installer, quoted, as `/APIURL` and `/FLEETURL` for now (unquoted, the installer cut them to `https:` and `wss:`). If the identity file still has different or missing ones (e.g. `dev.*`), step 2 sets them in the file itself and leaves the rest of it alone; the summary's `Endpoints` line shows what the file had. Wrong endpoints alone don't cause a reinstall.
- As SelfBooker, launch Kato from the Start menu: it connects and the kiosk shows online in Command Centre.

**UAT (test kiosks only):** add `-Uat` to the command, with a Kiosk ID and API key from the dev Command Centre. Pass if the first line says `(UAT)` and the identity file has `apiBaseUrl` `https://dev.weknow.technology/api` and `fleetSocketUrl` `wss://dev.weknow.technology`. The kiosk then shows online in the dev Command Centre. If Kato was already running when the endpoints changed, live or UAT, the summary warns `Kato is still running with its old endpoints - restart the machine`.

**Negative checks (optional):**

- A wrong-format ID, e.g. `-KioskId nope`, fails with `KioskId is malformed` before installing anything.
- `-RequireVersion 0.0.1` fails with `Expected v0.0.1, feed has v<version>` and downloads nothing.

## Step 3 - Telemetry

Run after step 2: it reads the Kiosk ID, API key and API address from the identity file step 2 wrote. There are no values to set, and no `-Uat`: it follows the API address.

```
powershell -ExecutionPolicy Bypass -File C:\3-Telemetry.ps1
```

**Pass if** it ends in `=== SUCCESS ===`, with the summary lines:

- `Endpoint   https://telemetry.weknow.technology`, or `https://telemetry-dev.weknow.technology` after a UAT step 2
- `Alloy      1.22.0 installed, installer SHA-256 verified`
- `Identity   Kiosk ID <uuid> and API key copied to C:\ProgramData\GrafanaLabs\Alloy\secrets by KatoTelemetryIdentitySync (every 5 min)`
- `Ready      Alloy is running; its UI is http://localhost:12345 on this kiosk`

**Then run it again:** the summary says `Alloy      1.22.0, already installed (not reinstalled)`. The rest is written again and Alloy restarts.

**Check by hand:**

```
Get-Service Alloy
(Invoke-WebRequest http://localhost:12345/-/ready -UseBasicParsing).StatusCode
(Get-ScheduledTaskInfo KatoTelemetryIdentitySync).LastTaskResult
```

- These show `Running`, `200` and `0`.
- The kiosk's card in Command Centre (dev for UAT) shows its health.

**If it fails:**

- `No identity file ... run step 2 first`: step 2 hasn't passed on this machine.
- `No telemetry link is known for apiBaseUrl ...`: the API address is neither `api.` nor `dev.weknow.technology`. Pass `-TelemetryUrl <https link>`.
- The download fails because GitHub is blocked: pass `-AlloyInstallerUrl` with a link to a copy of the same zip.
- `Alloy was not ready within 120s`: look at http://localhost:12345 on the kiosk, and Event Viewer (source Alloy).

## Step 4 - Shell lock

**Setup:** turn on the Shell Launcher feature (Control Panel > Turn Windows features on or off > Device Lockdown > Shell Launcher), as the guide says, and reboot if asked.

```
powershell -ExecutionPolicy Bypass -File C:\4-Shell-Lock.ps1
```

**Pass if:**

- `=== SUCCESS ===`, with `Lockdown   Shell Launcher on; SelfBooker shell is Kiosk.exe (action 3)`.
- The summary also has `Restart    in 15s - SelfBooker signs in automatically and Kato opens`, and the machine restarts 15s later. If automatic sign-in isn't set up for SelfBooker, it says so: sign in as SelfBooker after the restart. To stop the restart, run `shutdown /a` within the 15s.

**Then run it again (new, test this on hardware):** with Kato running as SelfBooker it changes nothing and doesn't restart: `OK Already Kiosk.exe (action 3) with Shell Launcher on - not changed`, `Lockdown   ... (action 3), already - not changed` and `Restart    not needed - already locked down and Kato is running as SelfBooker`. If the shell is set but Kato isn't running, it still restarts. If the shell or action differs, it sets them again and restarts.

**Check by hand:**

- After the restart, Kato opens full screen as SelfBooker, with no desktop, taskbar or Start menu.
- Close or kill Kato (Task Manager from Ctrl+Alt+Del): the machine restarts (action 3).
- Sign in as the admin account: the normal desktop appears.
- Test print, scan and payment on the PDQ.

**Undo lockdown** if you need SelfBooker's desktop back: sign in as admin and run SLUtility's Disable Shell Launcher, or from an admin PowerShell:

```
Invoke-CimMethod -Namespace root\standardcimv2\embedded -ClassName WESL_UserSetting -MethodName SetEnabled -Arguments @{ Enabled = $false }
```

**Shell Launcher feature off**: step 4 prints `Turning on the Shell Launcher feature (was 'Disabled')` and carries on. If Windows needs a restart before Shell Launcher works, it stops with `Restart the machine, then run step 4 again` and leaves the shell unchanged.

## All four steps in one run - `setup_kiosk.ps1`

`setup_kiosk.ps1` contains steps 1-4 and runs them in order, inside the one script. It writes no script files of its own (step 3 writes the telemetry files it installs) and stops at the first step that fails. The only change to the steps is that each one's final `exit` line becomes `$exitCode`, which hands the result back. Every setting is at the top, once: `$Region`, `$Terminal`, `$KioskId` and `$ApiKey` to fill in, `$Uat` to set to `$true` on a test kiosk only, then the rest, which normally stay as they are. Each step is given the ones it takes (the build reads each step's parameter list), whatever its own copy inside the file says. Paste it into a PowerShell window (e.g. N-central Take Control) after setting the first four (and `$Uat` on a test kiosk), or run it as a file (see below). It's generated: after editing a step, run `pwsh -File scripts/v2/Build-Setup-Kiosk.ps1`. The step tests fail if it's out of date.

Set up as for step 1 (PDQ plugged in). SelfBooker doesn't need to be signed in. To run it as a file:

```
powershell -ExecutionPolicy Bypass -File setup_kiosk.ps1 -Region UK -Terminal TS -KioskId <uuid> -ApiKey <kcs_...>
```

For a test kiosk, add `-Uat` and use the dev Kiosk ID and API key. It reaches steps 1 and 2, and step 3 follows step 2's API address.

**Pass if:** each step prints its own SUCCESS and summary, and the run ends with `=== ALL 4 STEPS PASSED ... ===`. The machine then restarts into Kato, unless it was already locked down with Kato running. Do each step's checks by hand.

**Log:** everything the run prints is also added to `C:\installation.log`, so the output can still be read after step 4's 15-second restart. Each run starts with `=== setup_kiosk on <computer> at <time> ===` and is added after the earlier runs. **Pass if:** after the restart, `Get-Content C:\installation.log -Tail 40` shows the same lines as the screen did, and `Select-String -Path C:\installation.log -Pattern 'kcs_'` finds nothing (the API key is never logged).

**If a step fails:** the run ends with `=== STOPPED at <step> ===`, under that step's own FAILED message. Fix the problem, then run that step on its own or run the whole thing again. Rerunning is safe and quick: each step skips what's already done. Step 1 skips the FCC install and the PAL package (and its download), but always restarts the FreedomPay services, so don't rerun it while a customer is paying; step 2 the download and install, if the latest version is installed with the same IDs (and the download alone if the installer is already there); step 3 the Alloy install, if that version is installed (the rest is written again and Alloy restarts); step 4 the shell lock and the restart, if already locked down with Kato running. A rerun on a finished kiosk doesn't restart the machine.

## Final check - N-central

Once all four pass locally, wipe or reset the machine and repeat steps 1-4 as SYSTEM from N-central:

- Either paste each script into the System Shell, after setting the values at the top: `$Region` and `$Terminal` (step 1), `$KioskId` and `$ApiKey` (step 2), and `$Uat` in both on a test kiosk (the Workstation ID is the computer name).
- Or run them from the Script Repository with the same `-Name value` arguments.

The same pass criteria apply. Anything that worked from admin PowerShell but fails as SYSTEM is worth reporting on its own.

## What to send back

For each step: the full console output (summary included), and for a failure the `Failed at` line plus any log it points to.

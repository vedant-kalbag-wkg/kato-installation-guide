# Kato Kiosk Guide

One internal step-by-step guide, `Kato_Kiosk_Guide.tex`, split by who does
the work:

| Section | Audience | Covers |
|---|---|---|
| Part 1 | Account Managers | Command Centre: location, kiosk, configuration, prep checks, installation record; send IT the kiosk's link. |
| Part 2 | IT | Copy the Kiosk ID and generate the API key from that link (used at once, never saved). Option A: one N-central setup script builds the machine, installs the app and kiosk telemetry, and locks it down. Option B: the same by hand, using Appendix A. |
| Appendix A | IT | The whole install by hand, step by step: A.1 FreedomPay FCC, A.2 PAL flashing and verification, A.3 the Kato app, A.4 kiosk telemetry (Grafana Alloy), A.5 the shell lock. The setup script does all of it. |
| Appendix B | Both | One-page quick reference. |

## Build

Authored for **Overleaf** (or any full TeX Live install).

- **Compiler:** pdfLaTeX
- **Format:** A4
- **Shared styling:** `wkg-preamble.tex`, kept separate so branding
  changes are made in one place.

`Kato_Kiosk_Guide.tex` is the main document. On Overleaf, set the compiler to
*pdfLaTeX* in *Menu → Settings*.

All packages used (`inter`, `tcolorbox`, `tikz`, `listings`, `tabularx`,
`lastpage`, `upquote`, …) ship with the standard Overleaf TeX Live distribution, so
nothing needs installing by hand.

## Sources

The internal Obsidian notes **Installation Guide** and **Configuration Guide**
are the sole sources of truth for this guide. Do not reintroduce content
from the FreedomPay certification guide, because it is outdated.

## Assets

- `images/wkg-logo-horizontal.png`, `images/wkg-logo-stacked.png`: official
  We Know Group logo assets (cover, page headers). Never redraw or regenerate
  these.
- `images/cc-*.png`: Command Centre screenshots (locations, kiosks, prep
  checks, API keys, installations).
- `images/fcc-*.png`: FreedomPay FCC installer and log screenshots.
- `images/ncentral-powershell.png`: N-central System Shell in PowerShell
  mode, where the setup scripts are pasted.
- `scripts/v2/`: the setup scripts the guide's Part 2 Option A uses. They are
  pasted into the N-central remote connection's PowerShell (running as
  SYSTEM), or run from the N-central repository with parameters. The guide
  links to them on `main` (raw.githubusercontent.com), so a push to `main`
  updates what IT get.
  - `1-FreedomPay.ps1`: Appendix A.1 and A.2 for one region and card
    terminal (`UK`, `DE`, `ES`, `PT` with `TS`; `AU` with `NonTS`; `CZ`,
    `US` with either).
    AU and US run a second package once the log confirms the first. The
    feed holds `FCC/<region>/<TS|NonTS>/config/` and a folder per package.
  - `2-Kiosk-App.txt`: downloads, installs and checks the Kato app as
    SelfBooker.
  - `3-Telemetry.txt`: kiosk telemetry. Installs Grafana Alloy (pinned
    version, installer SHA-256 checked) to send host metrics and Warning+
    Event Logs to the Kato monitoring stack, with the kiosk's Kiosk ID and
    API key from the identity file. The telemetry link comes from the
    identity file's `apiBaseUrl` (`-TelemetryUrl` overrides it). Runs any
    time after step 2, also on a locked-down kiosk. It is the scripted form
    of `install.ps1` in wkg-electron-app `scripts/kiosk-telemetry/`, and
    holds copies of that folder's `config.alloy` and `sync-identity.ps1`:
    change them there first, then copy them here unchanged.
  - `4-Shell-Lock.txt`: Shell Launcher lockdown, then a restart into Kato.
  - `setup_kiosk.ps1`: all four steps in one script, run in order 1 to 4
    (telemetry before the shell lock, which restarts the machine), with
    every setting at the top. It holds the full code of each step, so
    rebuild it after editing a step. Its output is also saved to
    `C:\installation.log`.

  **Test kiosks (UAT):** set `$Uat = $true` at the top, or add `-Uat` (no
  value) on the command line, in `setup_kiosk.ps1`, `1-FreedomPay.ps1` or
  `2-Kiosk-App.txt`. The default is live. Rerun with or without it to switch.
  - Step 1 changes `freewayServer`, `freewayUrl` and both `cardStorUrl`
    settings from `cs.freedompay.us` to `cs.uat.freedompay.com`. It stops if
    the feed's config does not hold the four live URLs.
  - Step 2 uses `dev.weknow.technology` for the API and fleet endpoints, and
    step 3 follows them to `telemetry-dev`. The Kiosk ID and API key must
    come from the dev Command Centre.
  - Unchanged: the BIN map and currency rate downloads, the PAL packages, and
    the store and terminal IDs.

  Every script must survive being pasted line by line into PowerShell 5.1:
  `} catch {` / `} else {` on the same line as the closing brace, and no bare
  `exit`. The guide's command boxes follow the same rule: every line is a
  complete command, short enough not to wrap in the PDF.
- `scripts/Install-Kiosk.txt`: the earlier N-central install script (app
  install only), superseded by `scripts/v2/` and no longer in the guide.
  `.github/workflows/publish-install-script.yml` still re-uploads it to the
  `install-script` GitHub release when it changes on `main`, so old links keep
  working. The PDF does not include any script, so Overleaf does not need the
  `scripts/` folder.
- `scripts/Get-KioskFile.ps1`: N-central repository script that downloads a
  file from an HTTPS link into a folder on one or many kiosks, replacing any
  older copy (`-Url … -Destination … [-FileName …]`). Guide: *Push a file to
  kiosks from N-central*, option 2.

## Branding

Follows the *We Know Group Brand Guidelines V2 2023*: Azure `#00A6D3` hero
colour, Graphite `#121212`, Night Blue `#0C2752`, and the Inter typeface as the
licensed stand-in for Circular Pro.

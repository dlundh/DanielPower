# DanielPower

My own battery charge limiter for macOS, with everything AlDente Pro does that I use.
Menu bar app + root helper + `dpctl` CLI. See `ANALYSIS.md` for how AlDente works and how this differs.

## Features

- **Charge limit** 50–100 % (20 % with "allow limits below 50%")
- **Discharge** while plugged in, manual or automatic down to the limit
- **Top Up** to 100 % and hold until turned off
- **Pause** charging on demand
- **Sailing mode** — let the battery drift down N % before charging again
- **Heat protection** — stop charging above a battery temperature (2 °C hysteresis)
- **Calibration** — 100 % → hold 1 h → 10 % → 100 % → hold 1 h → back to limit, plus automatic bi-weekly/monthly
- **Schedule** — top-up, discharge, calibrate, set limit, pause/resume, Low Power Mode, with weekly/bi-weekly/monthly/once recurrence and presets
- **MagSafe LED** — macOS default, show charge state, green, orange, off; blink orange while discharging
- **Sleep handling** — stay awake until the limit is reached, stay awake (incl. lid closed) while discharging/calibrating, stop charging right before sleep
- **Power flow** — adapter → Mac → battery wattage live
- **Battery details** — temperature, health, cycles, hardware (raw) percentage
- **Low Power Mode** toggle
- **History** — 14-day charge % and temperature chart
- **Automation** — `danielpower://` URLs (Shortcuts "Open URL") and `dpctl`

## How it controls charging

DanielPower probes the Mac at launch and picks the best method:

| Mac / macOS | Limit | Discharge |
|---|---|---|
| macOS 26+ (this M3 Pro) | PowerUI Manual Charge Limit, 80–100 %, enforced by firmware even asleep; `CHLT` direct for < 80 % (experimental) | `CHIE` |
| Apple Silicon, older firmware | `CHTE` or `CH0B`/`CH0C` inhibit | `CHIE` / `CH0J` |
| Intel | `CH0B`/`CH0C` | `CH0I` |

`dpctl keys` shows what your Mac has.

## Build & install

```bash
cd ~/Documents/DanielPower
./build.sh --install
```

Then click **Install** in the menu (admin prompt) to install the helper. The helper is a LaunchDaemon:
`/Library/PrivilegedHelperTools/com.daniel.DanielPower.helper`.

If an "Apple Development" or "Developer ID" certificate is in your keychain, `build.sh` signs with it
and pins the helper to that Team ID. Otherwise it ad-hoc signs and the helper checks only the bundle ID.

**Don't run AlDente at the same time** — both would fight over the same SMC keys. Quit AlDente and
uninstall its helper first (AlDente → Settings → uninstall helper).

## CLI

```bash
dpctl status            # or --json
dpctl keys              # which SMC keys this Mac supports
dpctl limit 80
dpctl topup on
dpctl discharge 50      # dpctl discharge stop
dpctl calibrate start
dpctl magsafe charge
dpctl lpm on
```

`~/.local/bin` must be on your PATH for `dpctl` (the installer symlinks it there).

## Layout

```
Sources/
  SMCKit/              C bridge to the AppleSMC user client
  DPShared/            constants, XPC protocol, SMC key map, status model
  DanielPowerHelper/   root helper (allow-listed SMC writes, pmset)
  DanielPower/         SwiftUI menu bar app (ChargeController is the brain)
  dpctl/               CLI
Scripts/               helper install/uninstall (bundled into the app)
```

## Uninstall

Settings → Helper → Uninstall (restores stock charging), then delete `/Applications/DanielPower.app`.

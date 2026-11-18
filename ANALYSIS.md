# AlDente — REA analysis notes

Analysed the installed `/Applications/AlDente.app` (arm64 slice of the universal binaries) with REA
(Hopper provider) on 2026-11-17. These notes cover architecture and behaviour only; DanielPower is a
clean reimplementation and contains no AlDente code or assets.

## Bundle layout

| Path | What it is |
|---|---|
| `Contents/MacOS/AlDente` (13.9 MB, universal) | SwiftUI menu bar app |
| `Contents/Library/LaunchServices/com.apphousekitchen.aldente-pro.helper` | Root privileged helper (SMJobBless-style), XPC Mach service |
| `Contents/Library/LoginItems/LaunchAtLoginHelper.app` | Legacy login item |
| `Frameworks/Paddle.framework` | Licensing / checkout (Pro unlock) |
| `Frameworks/Sparkle.framework` | Auto-update |
| `Frameworks/SQLite.framework`, `SQLCipher.framework` | Encrypted local DB (stats / history) |
| `Resources/CryptoSwift…bundle` | Crypto (debug-file encryption, licensing) |
| `Resources/en.lproj/Default.strings` | ~114 KB of UI strings |

## Privileged helper (`HelperProtocol` over `NSXPCListener`)

Classes: `HelperDelegate`, `PrivilegedHelper`, `SMCKit`, `SMCKey`, `SMCParamStruct`,
`AppleHPMTransport`, `HPMDriverConnection`. XPC selectors observed:

- `readSMCByteWithKey:withReply:`, `readSMCByte16…`, `readSMCByte32…`, `readSMCDataWithKey…`, `readSMCsp78…`
- `setSMCByteWithKey:value:`, `setSMCByte32WithKey:value:` — **generic writes to any SMC key**
- `setSystemSleepEnabledWithIsEnabled:` (`IOPMSetSystemPowerSetting`), `disableSleepWhenClosedWithDisabled:withReply:`, `sleepNow`
- `setLowPowerModeOldWithIsEnabled:`, `setEnergyModeOnBatteryWithMode:`
- `writeHPMRegisterWithPort:register:data:withReply:` — USB-C/MagSafe 3 port controller (HPM) register writes (used for MagSafe firmware / LED features)
- `writeDefaultsWithDomain:key:value:user:host:withReply:` — writes root-owned preferences
- `getVersionWithReply:`, `removeHelper`
- Traps SIGTERM ("AlDente Helper: Trapped SIGTERM!") to clean up.

SMC access uses the standard `AppleSMC` user client, `kSMCHandleYPCEvent` with
`kSMCReadKey` / `kSMCWriteKey` / `kSMCGetKeyInfo`. SMC key names in the main app are Swift
small-string immediates, so they don't appear in the string table; DanielPower probes the known
public key set at runtime instead (see below).

## Main app — feature model

Recovered from type names, property names, log strings and localisation keys:

| Feature | Evidence |
|---|---|
| Charge limit (incl. below 80 %) | `ChargeLimitBackend`, `systemChargeLimit`, `allowChargeLimitsBelow80`, `isMCLCurrentlyEnabledSelector` (macOS native limit interop) |
| Discharge (manual + automatic) | `DischargeButton`, `dischargeTo`, `_automaticDischarge`, `dischargeAssertionID`, `supportsDischarge`, `dischargeKeysAvailable` |
| Top Up | `Topup`, `topupPercentage`, "App is terminating, Topup will be disabled" |
| Sailing mode | `_sailingMode`, `_sailingLevel`, `lastSailingCheckpoint`, `supportsNativeSailing`, "SAILING STOPPED BECAUSE OF TOO LOW VALUE" |
| Heat protection | `HeatProtect`, `_heatProtectMode`, `txtChargeStopDueToHeatProtect` |
| Calibration | `CalibrationPhase`, "Now Charging to 100%", "Now Discharging to 10%", "Now Charging to 100% again", "returning to initial percentage", `continueCalibrationBehaviour`, monthly / bi-weekly auto calibration, Apple battery-gauging interop |
| Schedule | `ScheduleManager`, `ScheduleObject`, `ScheduleAction`, `ScheduleRecurrence`, presets "Monday morning top-up", "Monthly / Biweekly calibration"; actions: charge, discharge, calibrate, pause, LPM on/off |
| MagSafe LED | `SetMagsafeLEDIntent`, `_magsafeControl`, `_magsafeBlinkDischarge`, `_magsafeOff`, `MagSafeFirmwareProvider` |
| Sleep handling | `stopChargingWhenSleeping`, `disableSleepUntilChargeLimit`, `clamshellSleepDisabled`, `LidStateController`, `IdleController` (display off / mute while sleep disabled), `PreventUserIdleDisplaySleep` |
| Power flow | `PowerFlowView`, `PowerFlowState`, adapter → system → battery wattage |
| Hardware battery % | `HardwareBatteryPercentage`, `supportsHardwareBatteryPercentage` |
| Low Power Mode | `SetLowPowerModeIntent`, `LowPowerModeWidget`, high power mode intent |
| Shortcuts / automation | Intents: Calibrate, Discharge, StopCharging, GetChargeLimit, SetLowPowerMode, SetMagsafeLED; URL scheme ("ALDENTE CALLED FROM URL!") |
| Widgets / dashboard | `DashboardCalibrationWidget`, `LowPowerModeWidget` |
| Pro gating | Paddle framework; log string "… because pro version is not enabled" |

## macOS 26+ path: PowerUI "MCL" backend (what AlDente actually uses on this Mac)

On this M3 Pro (macOS 27.0.1) the classic inhibit keys `CHTE`, `CH0B`, `CH0C` **do not exist**.
Enumerating all 2,422 SMC keys shows only `CHIE` (adapter) and `ACLC` (LED) from the old set, plus
a new **`CHLT` = `50 05 05`** — byte 0 is the limit (0x50 = 80 %), the other two look like hysteresis.

AlDente handles this with `PowerUIBackend` (strings: "PowerUI requires macOS 26 or newer",
"PowerUI supports MCL limits only within 80...100", "apply hold/charge/discharge/off: writing MCL
limit …"). It `dlopen`s `/System/Library/PrivateFrameworks/PowerUI.framework` and drives
`PowerUISmartChargeClient`:

- `isMCLSupported`, `isMCLCurrentlyEnabled:`, `enableMCL:`, `getMCLLimitWithError:`
- `setMCLLimit:error:` (UInt8 80…100) — "Manual Charge Limit", the same mechanism as macOS's own
  charge-limit setting; powerd mirrors it into SMC `CHLT`
- also present: `temporarilyOverrideMCLTargetSoC:error:`, `availableChargeLimitsWithError:`
  (returns 80, 85, 90, 95, 100), `disableMCL:`, `temporarilyDisableMCL:`

Verified live on this Mac from an unentitled process: supported, enabled, limit 80 (set by
AlDente), `CHLT` reads 0x50. For limits below 80, AlDente has a separate "ChargeLimit264" path that
writes root defaults via its helper's `writeDefaultsWithDomain:` and posts
`com.apple.smartcharging.defaultschanged` (related keys: `com.apple.smartcharging.topoffprotection`,
`MCLTempDisabledUntilDate`).

DanielPower uses PowerUI MCL for 80–100 % and a direct, allow-listed `CHLT` write through its own
helper for holds below 80 % (experimental, re-asserted each tick). Because the firmware enforces MCL,
the Mac no longer has to stay awake to stop at the limit.

## Charge-control mechanism (public SMC keys, pre-macOS 26 firmware)

| Purpose | Apple Silicon | Intel |
|---|---|---|
| Inhibit charging | `CHTE` (ui32, 1 = inhibit) on current firmware; `CH0B`+`CH0C` (0x02) on older | `CH0B`+`CH0C` |
| Disable adapter (discharge while plugged) | `CHIE` (0x08) current; `CH0J` (0x20) older | `CH0I` (0x01) |
| MagSafe LED | `ACLC` (0 auto, 1 off, 3 green, 4 orange) | — |
| Hardware limit | — (`CHWA` fixed 80 % on old firmware) | `BCLM` |

Battery telemetry comes from the `AppleSmartBattery` IORegistry entry (`CurrentCapacity`,
`AppleRawCurrentCapacity`, `AppleRawMaxCapacity`, `DesignCapacity`, `CycleCount`, `Temperature`,
`Voltage`, `Amperage`, `AdapterDetails`, `PowerTelemetryData`).

## Design differences in DanielPower

- Helper writes are **allow-listed** to the ten battery/LED keys above instead of AlDente's generic
  `setSMCByte` — a compromised client can't poke arbitrary SMC keys as root.
- Helper verifies the client's code signature (`setCodeSigningRequirement`), pinned to the bundle ID
  and, when built with a developer certificate, the Team ID.
- If the app disconnects (quit/crash), the helper re-enables the adapter, resets the LED and
  re-enables sleep after 5 s, so the Mac can never be left draining on a disabled adapter.
- No licensing, telemetry, Sparkle or encrypted DB; history is a plain CSV in Application Support.
- Shortcuts integration is through the `danielpower://` URL scheme and the `dpctl` CLI rather than
  SiriKit intents (no Xcode project needed).
- Not implemented: HPM register writes / MagSafe firmware reading, display-off & audio-mute while
  sleep is disabled, desktop widgets.

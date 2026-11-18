import SwiftUI
import AppKit

struct MenuBarLabel: View {
    @EnvironmentObject var controller: ChargeController
    @EnvironmentObject var prefs: Prefs

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
            if prefs.showPercentInMenuBar, controller.battery != nil {
                Text("\(controller.percent)%")
            }
        }
    }

    private var icon: String {
        switch controller.state {
        case .charging, .toppingUp: return "bolt.batteryblock.fill"
        case .discharging: return "minus.plus.batteryblock.fill"
        case .helperMissing, .unsupported: return "exclamationmark.triangle"
        default:
            let p = controller.percent
            if p >= 88 { return "battery.100percent" }
            if p >= 63 { return "battery.75percent" }
            if p >= 38 { return "battery.50percent" }
            if p >= 13 { return "battery.25percent" }
            return "battery.0percent"
        }
    }
}

struct MenuView: View {
    @EnvironmentObject var controller: ChargeController
    @EnvironmentObject var prefs: Prefs
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if controller.state == .helperMissing || controller.helperOutdated {
                helperBanner
            }
            if let b = controller.battery {
                PowerFlowView(battery: b)
            }
            Divider()
            limitSection
            actionsRow
            dischargeSection
            Divider()
            togglesSection
            if controller.backend.hasMagSafeLED {
                Picker("MagSafe LED", selection: Binding(get: { prefs.magsafeMode }, set: { controller.setMagSafe($0) })) {
                    ForEach(MagSafeMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
            }
            if let err = controller.lastError {
                Text(err).font(.caption).foregroundStyle(.red)
            }
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 330)
    }

    // MARK: Sections

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(controller.percent)%").font(.system(size: 30, weight: .semibold, design: .rounded))
                    Image(systemName: controller.state.symbol).foregroundStyle(stateColor)
                }
                Text(controller.state.rawValue).font(.headline)
                if !controller.detail.isEmpty {
                    Text(controller.detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let b = controller.battery {
                VStack(alignment: .trailing, spacing: 3) {
                    Label(String(format: "%.1f °C", b.temperatureC), systemImage: "thermometer.medium")
                    Label(String(format: "%.0f%% health", b.healthPercent), systemImage: "heart")
                    Label("\(b.cycleCount) cycles", systemImage: "arrow.clockwise")
                    if prefs.useHardwarePercentage == false {
                        Label(String(format: "HW %.1f%%", b.hardwarePercent), systemImage: "cpu")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
            }
        }
    }

    private var helperBanner: some View {
        HStack {
            Image(systemName: "lock.shield")
            Text(controller.helperOutdated ? "Helper update available" : "Install the helper to control charging")
                .font(.callout)
            Spacer()
            Button(controller.helperOutdated ? "Update" : "Install") { controller.installHelper() }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.15)))
    }

    private var limitSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Charge limit").font(.subheadline.weight(.medium))
                Spacer()
                Text("\(prefs.chargeLimit)%").monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: Binding(
                get: { Double(prefs.chargeLimit) },
                set: { prefs.chargeLimit = Int($0.rounded()) }),
                   in: Double(prefs.minimumLimit)...100, step: 1,
                   onEditingChanged: { editing in if !editing { controller.setLimit(prefs.chargeLimit) } })
            .disabled(!prefs.enabled)
        }
    }

    private var actionsRow: some View {
        HStack(spacing: 8) {
            ActionButton(title: "Top Up", symbol: "bolt.fill", active: controller.topUpActive) {
                controller.setTopUp(!controller.topUpActive)
            }
            ActionButton(title: "Pause", symbol: "pause.fill", active: controller.manualPause) {
                controller.setPaused(!controller.manualPause)
            }
            ActionButton(title: "Calibrate", symbol: "arrow.triangle.2.circlepath", active: controller.calibration != nil) {
                controller.calibration == nil ? controller.startCalibration() : controller.stopCalibration()
            }
        }
        .disabled(!prefs.enabled || !controller.helperInstalled)
    }

    private var dischargeSection: some View {
        HStack {
            Text("Discharge to").font(.subheadline)
            Stepper("\(prefs.dischargeTo)%", value: $prefs.dischargeTo, in: 5...95, step: 5)
                .monospacedDigit()
            Spacer()
            if controller.dischargeTarget != nil {
                Button("Stop") { controller.stopDischarge() }
            } else {
                Button("Start") { controller.startDischarge(to: prefs.dischargeTo) }
                    .disabled(!controller.backend.supportsDischarge)
            }
        }
        .disabled(!prefs.enabled || !controller.helperInstalled)
    }

    private var togglesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Charge control", isOn: Binding(get: { prefs.enabled }, set: { prefs.enabled = $0; controller.tick() }))
            Toggle("Sailing mode (±\(prefs.sailingLevel)%)", isOn: Binding(get: { prefs.sailingEnabled }, set: { prefs.sailingEnabled = $0; controller.tick() }))
            Toggle(String(format: "Heat protection (%.0f °C)", prefs.heatMaxTemp), isOn: Binding(get: { prefs.heatProtectEnabled }, set: { prefs.heatProtectEnabled = $0; controller.tick() }))
            Toggle("Automatic discharge to limit", isOn: Binding(get: { prefs.automaticDischarge }, set: { prefs.automaticDischarge = $0; controller.tick() }))
                .disabled(!controller.backend.supportsDischarge)
            Toggle("Low Power Mode", isOn: Binding(get: { controller.lowPowerMode }, set: { controller.setLowPowerMode($0) }))
                .disabled(!controller.helperInstalled)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    private var footer: some View {
        HStack {
            Button("Settings…") {
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            }
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
        }
    }

    private var stateColor: Color {
        switch controller.state {
        case .charging, .toppingUp: return .green
        case .discharging, .heatProtect: return .orange
        case .helperMissing, .unsupported: return .red
        case .sailing: return .teal
        default: return .secondary
        }
    }
}

struct ActionButton: View {
    let title: String
    let symbol: String
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 15))
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).fill(active ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.07)))
            .foregroundStyle(active ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

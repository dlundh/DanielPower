import SwiftUI
import Charts
import ServiceManagement
import DPShared

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralTab().tabItem { Label("General", systemImage: "gearshape") }
            ChargingTab().tabItem { Label("Charging", systemImage: "bolt") }
            SleepTab().tabItem { Label("Sleep", systemImage: "moon") }
            ScheduleTab().tabItem { Label("Schedule", systemImage: "calendar") }
            CalibrationTab().tabItem { Label("Calibration", systemImage: "arrow.triangle.2.circlepath") }
            HistoryTab().tabItem { Label("History", systemImage: "chart.xyaxis.line") }
            HelperTab().tabItem { Label("Helper", systemImage: "lock.shield") }
        }
        .frame(width: 560, height: 440)
    }
}

// MARK: General

private struct GeneralTab: View {
    @EnvironmentObject var prefs: Prefs
    @EnvironmentObject var controller: ChargeController
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Toggle("Charge control enabled", isOn: $prefs.enabled)
            Toggle("Launch at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, on in
                    do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
                    catch { controller.lastError = error.localizedDescription }
                }
            Toggle("Show percentage in menu bar", isOn: $prefs.showPercentInMenuBar)
            Toggle("Use hardware battery percentage", isOn: $prefs.useHardwarePercentage)
            Text("Uses the raw capacity reading instead of macOS's smoothed percentage for all limits.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Notifications", isOn: $prefs.notifications)
            Toggle("Restore stock charging when DanielPower quits", isOn: $prefs.restoreOnQuit)
            Text("When off, the charge limit keeps holding after you quit (the helper still re-enables the adapter and sleep).")
                .font(.caption).foregroundStyle(.secondary)
            Section("MagSafe LED") {
                if controller.backend.hasMagSafeLED {
                    Picker("LED", selection: $prefs.magsafeMode) {
                        ForEach(MagSafeMode.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("Blink orange while discharging", isOn: $prefs.magsafeBlinkDischarge)
                } else {
                    Text("This Mac has no controllable MagSafe LED.").foregroundStyle(.secondary)
                }
            }
            Section("Shortcuts & automation") {
                Text("Use “Open URL” in Shortcuts, `open -g` in Terminal, or the bundled `dpctl` tool:")
                    .font(.caption)
                Text("danielpower://limit/80 · topup/on · discharge/50 · pause · resume · calibrate/start · magsafe/green · lpm/on")
                    .font(.caption.monospaced()).textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .onChange(of: prefs.enabled) { _, _ in controller.tick() }
        .onChange(of: prefs.magsafeMode) { _, _ in controller.tick() }
    }
}

// MARK: Charging

private struct ChargingTab: View {
    @EnvironmentObject var prefs: Prefs
    @EnvironmentObject var controller: ChargeController

    var body: some View {
        Form {
            Section("Limit") {
                Stepper("Charge limit: \(prefs.chargeLimit)%", value: $prefs.chargeLimit, in: prefs.minimumLimit...100)
                Toggle("Allow limits below 50%", isOn: $prefs.allowBelow80)
                if controller.backend.chargeMethod == .mcl {
                    Text("This Mac uses macOS's built-in charge limit (80–100%), which the firmware enforces even during sleep. Limits and holds below 80% use a direct CHLT write, which is experimental: DanielPower re-applies it every 15 s if macOS resets it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Sailing mode") {
                Toggle("Enabled", isOn: $prefs.sailingEnabled)
                Stepper("Let battery drop \(prefs.sailingLevel)% before charging again", value: $prefs.sailingLevel, in: 1...20)
                Text("Instead of topping up every time the battery dips, the Mac runs on adapter power and only charges once the battery falls below limit − \(prefs.sailingLevel)%. Fewer micro-cycles.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Heat protection") {
                Toggle("Stop charging when the battery is hot", isOn: $prefs.heatProtectEnabled)
                HStack {
                    Text("Max temperature")
                    Slider(value: $prefs.heatMaxTemp, in: 25...45, step: 1)
                    Text(String(format: "%.0f °C", prefs.heatMaxTemp)).monospacedDigit().frame(width: 50)
                }
            }
            Section("Discharge") {
                Toggle("Automatically discharge to the limit when plugged in above it", isOn: $prefs.automaticDischarge)
                    .disabled(!controller.backend.supportsDischarge)
                Stepper("Manual discharge target: \(prefs.dischargeTo)%", value: $prefs.dischargeTo, in: 5...95, step: 5)
                if !controller.backend.supportsDischarge {
                    Text("No adapter-disable key found on this Mac.").font(.caption).foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: prefs.chargeLimit) { _, _ in controller.tick() }
        .onChange(of: prefs.sailingEnabled) { _, _ in controller.tick() }
        .onChange(of: prefs.heatProtectEnabled) { _, _ in controller.tick() }
        .onChange(of: prefs.automaticDischarge) { _, _ in controller.tick() }
    }
}

// MARK: Sleep

private struct SleepTab: View {
    @EnvironmentObject var prefs: Prefs

    var body: some View {
        Form {
            Toggle("Keep the Mac awake until the charge limit is reached", isOn: $prefs.disableSleepUntilLimit)
            Text("A sleeping Mac can't stop charging, so without this it may charge to 100% overnight. Display sleep is unaffected.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Keep the Mac awake while discharging or calibrating (incl. lid closed)", isOn: $prefs.disableSleepWhileDischarging)
            Toggle("Stop charging when the Mac goes to sleep", isOn: $prefs.stopChargingWhenSleeping)
            Text("Pauses charging right before sleep so the battery stays where it is; resumes normal control on wake.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

// MARK: Schedule

private struct ScheduleTab: View {
    @EnvironmentObject var prefs: Prefs
    @State private var editing: ScheduleItem?

    var body: some View {
        VStack(alignment: .leading) {
            List {
                ForEach(prefs.schedule) { item in
                    HStack {
                        Toggle("", isOn: binding(for: item).enabled).labelsHidden()
                        VStack(alignment: .leading) {
                            Text(item.actionString)
                            Text("\(item.timeString) · \(item.daysString) · \(item.recurrence.label)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Edit") { editing = item }
                    }
                }
                .onDelete { prefs.schedule.remove(atOffsets: $0) }
            }
            HStack {
                Button("Add task") { editing = ScheduleItem() }
                Menu("Add preset") {
                    ForEach(ScheduleItem.presets, id: \.0) { name, item in
                        Button(name) { var i = item; i.id = UUID(); prefs.schedule.append(i) }
                    }
                }
                .fixedSize()
                Spacer()
                Button("Clear all", role: .destructive) { prefs.schedule.removeAll() }
                    .disabled(prefs.schedule.isEmpty)
            }
            .padding([.horizontal, .bottom])
        }
        .sheet(item: $editing) { item in
            ScheduleEditor(item: item) { saved in
                if let i = prefs.schedule.firstIndex(where: { $0.id == saved.id }) { prefs.schedule[i] = saved }
                else { prefs.schedule.append(saved) }
                editing = nil
            } onCancel: { editing = nil }
        }
    }

    private func binding(for item: ScheduleItem) -> Binding<ScheduleItem> {
        Binding(
            get: { prefs.schedule.first { $0.id == item.id } ?? item },
            set: { new in if let i = prefs.schedule.firstIndex(where: { $0.id == item.id }) { prefs.schedule[i] = new } })
    }
}

private struct ScheduleEditor: View {
    @State var item: ScheduleItem
    let onSave: (ScheduleItem) -> Void
    let onCancel: () -> Void

    var body: some View {
        Form {
            Picker("Action", selection: $item.action) {
                ForEach(ScheduleAction.allCases) { Text($0.label).tag($0) }
            }
            if item.action.takesValue {
                Stepper("Value: \(item.value)%", value: $item.value, in: 5...100, step: 5)
            }
            DatePicker("Time", selection: timeBinding, displayedComponents: .hourAndMinute)
            HStack {
                ForEach(1...7, id: \.self) { d in
                    let sym = Calendar.current.veryShortWeekdaySymbols[d - 1]
                    Toggle(sym, isOn: Binding(
                        get: { item.weekdays.contains(d) },
                        set: { on in if on { item.weekdays.insert(d) } else { item.weekdays.remove(d) } }))
                    .toggleStyle(.button)
                }
            }
            Picker("Repeat", selection: $item.recurrence) {
                ForEach(Recurrence.allCases) { Text($0.label).tag($0) }
            }
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                Button("Save") { onSave(item) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(item.weekdays.isEmpty)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .padding()
    }

    private var timeBinding: Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: item.hour, minute: item.minute, second: 0, of: Date()) ?? Date() },
            set: {
                let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
                item.hour = c.hour ?? 0
                item.minute = c.minute ?? 0
            })
    }
}

// MARK: Calibration

private struct CalibrationTab: View {
    @EnvironmentObject var prefs: Prefs
    @EnvironmentObject var controller: ChargeController

    var body: some View {
        Form {
            Text("Calibration charges to 100%, holds for an hour, discharges to 10%, charges to 100% again, holds, then discharges back to your limit. It recalibrates the battery's charge estimate. Keep the Mac plugged in; it takes several hours.")
                .font(.callout)
            if let phase = controller.calibration {
                LabeledContent("Status", value: "Running — step \(phase.step) of 5")
                Text(controller.detail).foregroundStyle(.secondary)
                Button("Stop calibration", role: .destructive) { controller.stopCalibration() }
            } else {
                Button("Start calibration now") { controller.startCalibration() }
                    .disabled(!controller.helperInstalled || !controller.backend.supportsDischarge)
            }
            LabeledContent("Last calibration",
                           value: prefs.lastCalibrationDate.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Never")
            Picker("Automatic calibration", selection: $prefs.autoCalibration) {
                ForEach(AutoCalibration.allCases) { Text($0.label).tag($0) }
            }
            Text("Automatic calibration starts the next time the Mac is plugged in after the interval has passed. For a fixed time, use a schedule instead.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

// MARK: History

private struct HistoryTab: View {
    @EnvironmentObject var history: History
    @State private var showTemp = false

    var body: some View {
        VStack(alignment: .leading) {
            Picker("", selection: $showTemp) {
                Text("Charge %").tag(false)
                Text("Temperature").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)

            if history.samples.count < 2 {
                Spacer()
                Text("History fills in every 5 minutes while DanielPower runs.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                Chart(history.samples) { s in
                    if showTemp {
                        LineMark(x: .value("Time", s.date), y: .value("°C", s.temperature))
                            .foregroundStyle(.orange)
                    } else {
                        AreaMark(x: .value("Time", s.date), y: .value("%", s.percent))
                            .foregroundStyle(.linearGradient(colors: [.green.opacity(0.35), .green.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                        LineMark(x: .value("Time", s.date), y: .value("%", s.percent))
                            .foregroundStyle(.green)
                    }
                }
                .chartYScale(domain: showTemp ? 15...50 : 0...100)
            }
        }
        .padding()
    }
}

// MARK: Helper

private struct HelperTab: View {
    @EnvironmentObject var controller: ChargeController

    var body: some View {
        Form {
            LabeledContent("Status") {
                if let v = controller.helperVersion {
                    Text(controller.helperOutdated ? "Installed (v\(v), update to v\(DP.helperVersion))" : "Installed (v\(v))")
                        .foregroundStyle(controller.helperOutdated ? .orange : .green)
                } else {
                    Text("Not installed").foregroundStyle(.red)
                }
            }
            LabeledContent("SMC control", value: controller.backend.summary)
            HStack {
                Button(controller.helperInstalled ? "Reinstall helper" : "Install helper") { controller.installHelper() }
                Button("Uninstall helper", role: .destructive) { controller.uninstallHelper() }
                    .disabled(!controller.helperInstalled)
                Button("Re-check") { Task { await controller.refreshHelper(); controller.backend.detect(); controller.tick() } }
            }
            Text("The helper runs as root (LaunchDaemon \(DP.helperLabel)) and is the only part that writes to the SMC. It accepts connections only from this app's code signature and only writes battery, charging and MagSafe LED keys. Uninstalling restores stock charging.")
                .font(.caption).foregroundStyle(.secondary)
            if let err = controller.lastError {
                Text(err).foregroundStyle(.red).font(.caption)
            }
        }
        .formStyle(.grouped)
    }
}

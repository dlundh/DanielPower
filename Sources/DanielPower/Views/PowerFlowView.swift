import SwiftUI

/// Adapter → Mac ⇄ Battery power flow, from AppleSmartBattery telemetry.
struct PowerFlowView: View {
    let battery: BatterySnapshot

    var body: some View {
        HStack(spacing: 6) {
            node("powerplug.fill", "Adapter", adapterText, active: battery.externalConnected)
            arrow(active: battery.externalConnected)
            node("laptopcomputer", "Mac", watts(battery.systemLoadWatts), active: true)
            arrow(active: abs(battery.batteryWatts) > 0.3, reversed: battery.batteryWatts < 0)
            node(batterySymbol, "Battery", String(format: "%+.1f W", battery.batteryWatts), active: abs(battery.batteryWatts) > 0.3)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
    }

    private var adapterText: String {
        guard battery.externalConnected else { return "—" }
        if let inW = battery.systemInWatts, inW > 0 {
            if let rated = battery.adapterWatts { return String(format: "%.1f / %.0f W", inW, rated) }
            return String(format: "%.1f W", inW)
        }
        return battery.adapterWatts.map { String(format: "%.0f W", $0) } ?? "On"
    }

    private var batterySymbol: String {
        battery.batteryWatts > 0.3 ? "battery.100percent.bolt" : "battery.75percent"
    }

    private func watts(_ w: Double?) -> String { w.map { String(format: "%.1f W", $0) } ?? "—" }

    private func node(_ symbol: String, _ title: String, _ value: String, active: Bool) -> some View {
        VStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(active ? Color.accentColor : .secondary)
            Text(title).font(.system(size: 9)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 10, weight: .medium)).monospacedDigit().lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private func arrow(active: Bool, reversed: Bool = false) -> some View {
        Image(systemName: reversed ? "arrow.left" : "arrow.right")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(active ? Color.accentColor : Color.secondary.opacity(0.4))
    }
}

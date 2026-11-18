import Foundation
import DPShared

struct HistorySample: Identifiable {
    var id: Date { date }
    let date: Date
    let percent: Int
    let temperature: Double
    let batteryWatts: Double
    let pluggedIn: Bool
}

/// Rolling 14-day battery log, stored as CSV in Application Support.
@MainActor
final class History: ObservableObject {
    @Published private(set) var samples: [HistorySample] = []
    private let keepDays: Double = 14
    private var lastSample = Date.distantPast
    private let interval: TimeInterval = 300

    init() { load() }

    func record(_ b: BatterySnapshot, percent: Int) {
        let now = Date()
        guard now.timeIntervalSince(lastSample) >= interval else { return }
        lastSample = now
        let s = HistorySample(date: now, percent: percent, temperature: b.temperatureC,
                              batteryWatts: b.batteryWatts, pluggedIn: b.externalConnected)
        samples.append(s)
        append(s)
    }

    private func line(_ s: HistorySample) -> String {
        String(format: "%.0f,%d,%.2f,%.2f,%d\n", s.date.timeIntervalSince1970, s.percent, s.temperature, s.batteryWatts, s.pluggedIn ? 1 : 0)
    }

    private func append(_ s: HistorySample) {
        let url = DP.historyFile
        let data = Data(line(s).utf8)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); try? h.close()
        } else {
            try? data.write(to: url)
        }
    }

    private func load() {
        guard let text = try? String(contentsOf: DP.historyFile, encoding: .utf8) else { return }
        let cutoff = Date().addingTimeInterval(-keepDays * 86400)
        samples = text.split(separator: "\n").compactMap { row in
            let f = row.split(separator: ",")
            guard f.count >= 5, let t = Double(f[0]), let p = Int(f[1]), let temp = Double(f[2]), let w = Double(f[3]) else { return nil }
            let d = Date(timeIntervalSince1970: t)
            guard d >= cutoff else { return nil }
            return HistorySample(date: d, percent: p, temperature: temp, batteryWatts: w, pluggedIn: f[4] == "1")
        }
        // Compact the file to the retained window.
        try? samples.map(line).joined().data(using: .utf8)?.write(to: DP.historyFile)
        lastSample = samples.last?.date ?? .distantPast
    }
}

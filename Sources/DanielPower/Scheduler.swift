import Foundation

enum ScheduleAction: String, Codable, CaseIterable, Identifiable {
    case topUp, discharge, calibrate, setLimit, pause, resume, lowPowerOn, lowPowerOff
    var id: String { rawValue }
    var label: String {
        switch self {
        case .topUp: return "Top up to 100%"
        case .discharge: return "Discharge to…"
        case .calibrate: return "Calibrate"
        case .setLimit: return "Set charge limit to…"
        case .pause: return "Pause charging"
        case .resume: return "Resume (normal limit)"
        case .lowPowerOn: return "Low Power Mode on"
        case .lowPowerOff: return "Low Power Mode off"
        }
    }
    var takesValue: Bool { self == .discharge || self == .setLimit }
}

enum Recurrence: String, Codable, CaseIterable, Identifiable {
    case once, weekly, biweekly, monthly
    var id: String { rawValue }
    var label: String {
        switch self {
        case .once: return "Once"
        case .weekly: return "Every week"
        case .biweekly: return "Every 2 weeks"
        case .monthly: return "Monthly (first matching day)"
        }
    }
}

struct ScheduleItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var enabled = true
    var action: ScheduleAction = .topUp
    var value = 80
    var hour = 8
    var minute = 0
    /// Calendar weekdays, 1 = Sunday … 7 = Saturday.
    var weekdays: Set<Int> = [2]
    var recurrence: Recurrence = .weekly
    var lastRun: Date?

    var timeString: String { String(format: "%02d:%02d", hour, minute) }
    var daysString: String {
        let syms = Calendar.current.shortWeekdaySymbols
        if weekdays.count == 7 { return "Every day" }
        return weekdays.sorted().map { syms[$0 - 1] }.joined(separator: ", ")
    }
    var actionString: String { action.takesValue ? "\(action.label.replacingOccurrences(of: "…", with: "")) \(value)%" : action.label }

    static let presets: [(String, ScheduleItem)] = [
        ("Monday morning top-up", ScheduleItem(action: .topUp, hour: 7, minute: 0, weekdays: [2], recurrence: .weekly)),
        ("Monthly calibration", ScheduleItem(action: .calibrate, hour: 10, minute: 0, weekdays: [7], recurrence: .monthly)),
        ("Bi-weekly calibration", ScheduleItem(action: .calibrate, hour: 10, minute: 0, weekdays: [7], recurrence: .biweekly)),
        ("Back to limit Monday evening", ScheduleItem(action: .resume, hour: 18, minute: 0, weekdays: [2], recurrence: .weekly)),
    ]
}

/// Fires schedule items at their time. Checked every 20 s so a minute is never missed.
@MainActor
final class Scheduler {
    private var timer: Timer?
    private var fire: ((ScheduleItem) -> Void)?

    func start(_ fire: @escaping (ScheduleItem) -> Void) {
        self.fire = fire
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        check()
    }

    func check(now: Date = Date()) {
        let cal = Calendar.current
        let c = cal.dateComponents([.weekday, .hour, .minute, .day], from: now)
        guard let wd = c.weekday, let h = c.hour, let m = c.minute, let day = c.day else { return }

        var items = Prefs.shared.schedule
        var changed = false
        for i in items.indices where items[i].enabled {
            let it = items[i]
            guard it.hour == h, it.minute == m, it.weekdays.contains(wd) else { continue }
            if let last = it.lastRun, now.timeIntervalSince(last) < 120 { continue }
            switch it.recurrence {
            case .once, .weekly: break
            case .biweekly:
                if let last = it.lastRun, now.timeIntervalSince(last) < 13 * 86400 { continue }
            case .monthly:
                if day > 7 { continue }
                if let last = it.lastRun, now.timeIntervalSince(last) < 20 * 86400 { continue }
            }
            items[i].lastRun = now
            if it.recurrence == .once { items[i].enabled = false }
            changed = true
            fire?(it)
        }
        if changed { Prefs.shared.schedule = items }
    }
}

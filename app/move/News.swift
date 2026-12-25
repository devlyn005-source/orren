import AppKit
import EventKit
import IOKit.ps

struct Notice: Equatable { let id: String; let symbol: String; let text: String }

/// What the ledge has to say. Everything is read on this Mac and stays on it; none of it goes to Claude.
final class News {
    struct Item { let id: String; let title: String; let at: Date; let reminder: Bool }

    private let events = EKEventStore()
    private let store = UserDefaults.standard
    private(set) var items: [Item] = []
    private var told = Set<String>()
    private var timer: Timer?
    var onNotice: ((Notice) -> Void)?

    static let clock: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("jmm"); return f }()
    static let day: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEE d MMM"; return f }()

    func start() {
        let t = Timer(timeInterval: 20, repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = 4
        RunLoop.main.add(t, forMode: .common)
        timer = t
        refresh()
    }

    func on(_ k: String) -> Bool { store.bool(forKey: k) }
    private func allowed(_ t: EKEntityType) -> Bool { EKEventStore.authorizationStatus(for: t) == .fullAccess }

    /// macOS asks the person once; nothing is read until they say yes.
    func turnOn(_ key: String, _ done: @escaping (Bool) -> Void) {
        let answer: (Bool, Error?) -> Void = { ok, _ in DispatchQueue.main.async { self.store.set(ok, forKey: key); done(ok); self.refresh() } }
        if key == "calendar" { events.requestFullAccessToEvents(completion: answer) } else { events.requestFullAccessToReminders(completion: answer) }
    }

    func refresh() {
        let now = Date(), end = now.addingTimeInterval(86400)
        var found: [Item] = []
        if on("calendar"), allowed(.event) {
            for e in events.events(matching: events.predicateForEvents(withStart: now.addingTimeInterval(-120), end: end, calendars: nil)) where !e.isAllDay && e.status != .canceled && e.startDate > now.addingTimeInterval(-120) {
                found.append(Item(id: "\(e.eventIdentifier ?? e.title ?? "")\(e.startDate.timeIntervalSince1970)", title: e.title ?? "Event", at: e.startDate, reminder: false))
            }
        }
        if on("reminders"), allowed(.reminder) {
            events.fetchReminders(matching: events.predicateForIncompleteReminders(withDueDateStarting: now.addingTimeInterval(-120), ending: end, calendars: nil)) { list in
                let more = (list ?? []).compactMap { r -> Item? in
                    guard let c = r.dueDateComponents, c.hour != nil, let d = Calendar.current.date(from: c) else { return nil }
                    return Item(id: r.calendarItemIdentifier + "\(d.timeIntervalSince1970)", title: r.title ?? "Reminder", at: d, reminder: true)
                }
                DispatchQueue.main.async { self.take(found + more) }
            }
        } else { take(found) }
    }

    private func take(_ found: [Item]) {
        items = found.sorted { $0.at < $1.at }
        var out = Self.due(items, now: Date(), told: &told)
        if on("battery"), let b = Self.battery(), let n = Self.warn(b.level, charging: b.charging, told: &told) { out.append(n) }
        out.forEach { onNotice?($0) }
    }

    /// Events speak up 15 minutes ahead and again when they start; reminders only when they are due.
    static func due(_ items: [Item], now: Date, told: inout Set<String>) -> [Notice] {
        var out: [Notice] = []
        for i in items {
            let lead = i.at.timeIntervalSince(now), symbol = i.reminder ? "bell.fill" : "calendar"
            if lead <= 20, lead > -120 {
                if told.insert(i.id + "now").inserted { told.insert(i.id + "soon"); out.append(Notice(id: i.id, symbol: symbol, text: i.reminder ? i.title : i.title + ", now")) }
            } else if !i.reminder, lead > 0, lead <= 15 * 60 + 10, told.insert(i.id + "soon").inserted {
                out.append(Notice(id: i.id, symbol: symbol, text: "\(i.title) in \(max(1, Int((lead / 60).rounded()))) min"))
            }
        }
        return out
    }

    static func warn(_ level: Int, charging: Bool, told: inout Set<String>) -> Notice? {
        if charging || level > 25 { told.remove("b20"); told.remove("b10"); return nil }
        let key = level <= 10 ? "b10" : level <= 20 ? "b20" : nil
        guard let key, told.insert(key).inserted else { return nil }
        if key == "b10" { told.insert("b20") }
        return Notice(id: key, symbol: "battery.25", text: "Battery at \(level)%")
    }

    static func battery() -> (level: Int, charging: Bool)? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for s in list {
            guard let d = IOPSGetPowerSourceDescription(blob, s)?.takeUnretainedValue() as? [String: Any], d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = d[kIOPSCurrentCapacityKey] as? Int, let top = d[kIOPSMaxCapacityKey] as? Int, top > 0 else { continue }
            return (now * 100 / top, d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }

    /// Up to five things, for when you ask.
    func next() -> [Notice] {
        var out = items.filter { $0.at > Date() }.prefix(4).map { i -> Notice in
            let day = Calendar.current.isDateInToday(i.at) ? "" : "Tomorrow "
            return Notice(id: i.id, symbol: i.reminder ? "bell.fill" : "calendar", text: "\(day)\(Self.clock.string(from: i.at))  \(i.title)")
        }
        if out.isEmpty { out.append(Notice(id: "quiet", symbol: "leaf.fill", text: on("calendar") || on("reminders") ? "All quiet on the road" : "No tidings yet")) }
        if on("battery"), let b = Self.battery() { out.append(Notice(id: "level", symbol: b.charging ? "bolt.fill" : "battery.50", text: "Battery at \(b.level)%")) }
        return out
    }
}

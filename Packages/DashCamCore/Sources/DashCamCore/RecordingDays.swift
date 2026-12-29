import Foundation

/// The items recorded on one calendar day; `day` is nil for items without a known time.
public struct RecordingDay<Item> {
    public let day: Date?
    public let items: [Item]
}

extension RecordingDay: Sendable where Item: Sendable {}

extension RecordingDay: Identifiable {
    public var id: Date { day ?? .distantPast }
}

public enum RecordingDays {
    /// Splits `items` into days, keeping the order they came in; items without a time form the last group.
    public static func group<Item>(_ items: [Item], calendar: Calendar, date: (Item) -> Date?) -> [RecordingDay<Item>] {
        var order: [Date] = []
        var byDay: [Date: [Item]] = [:]
        var undated: [Item] = []
        for item in items {
            guard let moment = date(item) else {
                undated.append(item)
                continue
            }
            let day = calendar.startOfDay(for: moment)
            if byDay[day] == nil {
                order.append(day)
            }
            byDay[day, default: []].append(item)
        }
        var days = order.map { RecordingDay(day: $0, items: byDay[$0] ?? []) }
        if !undated.isEmpty {
            days.append(RecordingDay(day: nil, items: undated))
        }
        return days
    }
}

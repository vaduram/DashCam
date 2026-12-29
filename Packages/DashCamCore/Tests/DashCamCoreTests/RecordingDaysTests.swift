@testable import DashCamCore
import Foundation
import Testing

struct RecordingDaysTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 3600)!
        return calendar
    }

    private func moment(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    @Test func groupsByDayAndKeepsTheOrder() {
        let items: [(String, Date?)] = [
            ("d", moment(28, 23)), ("c", moment(28, 0)), ("x", nil), ("b", moment(27, 23)), ("a", moment(27, 8)),
        ]
        let days = RecordingDays.group(items, calendar: calendar) { $0.1 }
        #expect(days.map(\.day) == [moment(28, 0), moment(27, 0), nil])
        #expect(days.map { $0.items.map(\.0) } == [["d", "c"], ["b", "a"], ["x"]])
    }

    @Test func nothingGivesNoDays() {
        #expect(RecordingDays.group([Date](), calendar: calendar) { $0 }.isEmpty)
    }
}

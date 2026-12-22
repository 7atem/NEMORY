import EventKit
import XCTest
@testable import iosApp

/// EventKit delivers reminders on a background queue. Mapping them there used to abort the app
/// about two seconds after launch for anyone who had granted Reminders access.
final class RemindersConnectorTests: XCTestCase {
    func testMapsRemindersOffTheMainThread() {
        let done = expectation(description: "mapped on a background queue")
        DispatchQueue.global().async {
            XCTAssertFalse(Thread.isMainThread)
            let store = EKEventStore()
            let titles = ["Buy milk", "Renew passport", "دفع فاتورة الكهرباء"]
            let reminders = titles.map { title in
                let reminder = EKReminder(eventStore: store)
                reminder.title = title
                return reminder
            }
            let mapped = RemindersConnector.lifeAdminReminders(from: reminders)
            XCTAssertEqual(mapped.map(\.title), ["Renew passport", "دفع فاتورة الكهرباء"])
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    func testFallsBackToFirstSixWhenNothingMatches() {
        let store = EKEventStore()
        let reminders = (1...8).map { index in
            let reminder = EKReminder(eventStore: store)
            reminder.title = "Task \(index)"
            return reminder
        }
        XCTAssertEqual(RemindersConnector.lifeAdminReminders(from: reminders).count, 6)
        XCTAssertTrue(RemindersConnector.lifeAdminReminders(from: []).isEmpty)
    }
}

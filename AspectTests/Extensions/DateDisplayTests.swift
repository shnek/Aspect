import XCTest
@testable import Aspect

final class DateDisplayTests: XCTestCase {

    // MARK: - localizedDisplay

    func testLocalizedDisplayTimeOnly() {
        let result = Date().localizedDisplay(dateStyle: .none, timeStyle: .short)
        XCTAssertFalse(result.isEmpty)
    }

    func testLocalizedDisplayDateOnly() {
        let result = Date().localizedDisplay(dateStyle: .medium, timeStyle: .none)
        XCTAssertFalse(result.isEmpty)
    }

    func testLocalizedDisplayBothDateAndTime() {
        let result = Date().localizedDisplay(dateStyle: .medium, timeStyle: .short)
        XCTAssertFalse(result.isEmpty)
    }

    // MARK: - localDateTimeString

    func testLocalDateTimeStringIsNonEmpty() {
        XCTAssertFalse(Date().localDateTimeString.isEmpty)
    }

    func testLocalDateTimeStringContainsCurrentYear() {
        let yearString = String(Calendar.current.component(.year, from: Date()))
        XCTAssertTrue(
            Date().localDateTimeString.contains(yearString),
            "localDateTimeString should contain the current year '\(yearString)'"
        )
    }

    func testLocalDateTimeStringConsistency() {
        // Two calls on the same Date value should produce the same string.
        let date = Date(timeIntervalSinceReferenceDate: 800000000)
        XCTAssertEqual(date.localDateTimeString, date.localDateTimeString)
    }

    func testDistinctDatesProduceDifferentStrings() {
        let date1 = Date(timeIntervalSinceReferenceDate: 800000000)
        let date2 = date1.addingTimeInterval(86400 * 365) // ~one year later
        XCTAssertNotEqual(date1.localDateTimeString, date2.localDateTimeString)
    }
}

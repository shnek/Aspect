import XCTest
@testable import Aspect

final class EventFingerprinterTests: XCTestCase {

    // MARK: - Output format

    func testFingerprintIs64HexChars() {
        let event = SampleData.calendarEvent()
        let fp = EventFingerprinter.fingerprint(event)
        XCTAssertEqual(fp.count, 64)
        XCTAssertTrue(fp.allSatisfy { $0.isHexDigit }, "All characters must be hex digits")
    }

    // MARK: - Stability

    func testSameFingerprintForIdenticalEvents() {
        let event = SampleData.calendarEvent(summary: "Standup", attendees: ["a@b.com"])
        let fp1 = EventFingerprinter.fingerprint(event)
        let fp2 = EventFingerprinter.fingerprint(event)
        XCTAssertEqual(fp1, fp2)
    }

    // MARK: - Change detection

    func testDifferentFingerprintWhenSummaryChanges() {
        let e1 = SampleData.calendarEvent(summary: "Meeting A")
        let e2 = SampleData.calendarEvent(summary: "Meeting B")
        XCTAssertNotEqual(EventFingerprinter.fingerprint(e1), EventFingerprinter.fingerprint(e2))
    }

    func testDifferentFingerprintWhenDatesChange() {
        let start1 = Date(timeIntervalSinceReferenceDate: 0)
        let start2 = Date(timeIntervalSinceReferenceDate: 3600)
        let e1 = SampleData.calendarEvent(startDate: start1, endDate: start1.addingTimeInterval(3600))
        let e2 = SampleData.calendarEvent(startDate: start2, endDate: start2.addingTimeInterval(3600))
        XCTAssertNotEqual(EventFingerprinter.fingerprint(e1), EventFingerprinter.fingerprint(e2))
    }

    func testDifferentFingerprintWhenDescriptionChanges() {
        let e1 = SampleData.calendarEvent(description: "Original notes")
        let e2 = SampleData.calendarEvent(description: "Updated notes")
        XCTAssertNotEqual(EventFingerprinter.fingerprint(e1), EventFingerprinter.fingerprint(e2))
    }

    // MARK: - Attendee ordering

    func testAttendeesOrderDoesNotMatter() {
        let e1 = SampleData.calendarEvent(attendees: ["alice@x.com", "bob@x.com"])
        let e2 = SampleData.calendarEvent(attendees: ["bob@x.com", "alice@x.com"])
        XCTAssertEqual(EventFingerprinter.fingerprint(e1), EventFingerprinter.fingerprint(e2))
    }

    func testDifferentFingerprintWhenAttendeeAdded() {
        let e1 = SampleData.calendarEvent(attendees: ["alice@x.com"])
        let e2 = SampleData.calendarEvent(attendees: ["alice@x.com", "carol@x.com"])
        XCTAssertNotEqual(EventFingerprinter.fingerprint(e1), EventFingerprinter.fingerprint(e2))
    }

    // MARK: - Edge cases

    func testEmptyAttendeesList() {
        let e1 = SampleData.calendarEvent(attendees: [])
        // Just verify it does not crash and produces a valid fingerprint.
        let fp = EventFingerprinter.fingerprint(e1)
        XCTAssertEqual(fp.count, 64)
    }
}

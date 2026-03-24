import Foundation

// MARK: - Date + Local Display

extension Date {

    /// Formats the date/time in the device's current time zone for display in the UI.
    ///
    /// All dates are stored internally as UTC. Use this helper—rather than raw
    /// `Date` formatters—when presenting timestamps to the user, so that times
    /// are shown in the local time zone regardless of the calendar provider.
    func localizedDisplay(
        dateStyle: DateFormatter.Style = .none,
        timeStyle: DateFormatter.Style = .short
    ) -> String {
        let formatter = Date.cachedFormatter(dateStyle: dateStyle, timeStyle: timeStyle)
        return formatter.string(from: self)
    }

    /// Returns a cached `DateFormatter` for the given style combination.
    ///
    /// `DateFormatter` creation is expensive. Caching per style pair avoids
    /// reallocating on every call while still supporting the full style matrix.
    private static nonisolated(unsafe) var formatterStore: [String: DateFormatter] = [:]

    private static func cachedFormatter(
        dateStyle: DateFormatter.Style,
        timeStyle: DateFormatter.Style
    ) -> DateFormatter {
        let key = "\(dateStyle.rawValue)-\(timeStyle.rawValue)"
        if let existing = formatterStore[key] {
            return existing
        }
        let formatter = DateFormatter()
        formatter.dateStyle = dateStyle
        formatter.timeStyle = timeStyle
        formatter.timeZone = .current
        formatter.locale = .current
        formatterStore[key] = formatter
        return formatter
    }

    /// A medium date + short time string in the local time zone.
    ///
    /// Example output: "Mar 16, 2026, 9:30 AM"
    var localDateTimeString: String {
        localizedDisplay(dateStyle: .medium, timeStyle: .short)
    }
}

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
        let formatter = DateFormatter()
        formatter.dateStyle = dateStyle
        formatter.timeStyle = timeStyle
        formatter.timeZone = .current
        formatter.locale = .current
        return formatter.string(from: self)
    }

    /// A medium date + short time string in the local time zone.
    ///
    /// Example output: "Mar 16, 2026, 9:30 AM"
    var localDateTimeString: String {
        localizedDisplay(dateStyle: .medium, timeStyle: .short)
    }
}

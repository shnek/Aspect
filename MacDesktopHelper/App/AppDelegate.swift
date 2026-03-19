import AppKit
import os.log

// MARK: - AppDelegate

/// Manages application lifecycle concerns that SwiftUI's App protocol cannot express:
/// - Keeps the process alive when the last window closes (menu bar app pattern)
/// - Disables App Nap so calendar sync and activity tracking timers fire reliably
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let logger = Logger(subsystem: "com.aspect.app", category: "AppDelegate")

    // Token held for the lifetime of the app to prevent App Nap.
    private var activityToken: NSObjectProtocol?

    // MARK: - NSApplicationDelegate

    func applicationDidFinishLaunching(_ notification: Notification) {
        disableAppNap()
    }

    func applicationWillTerminate(_ notification: Notification) {
        endActivityToken()
    }

    /// Return `false` so the app keeps running as a menu bar item after the
    /// dashboard window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    // MARK: - App Nap

    private func disableAppNap() {
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "Calendar sync and activity tracking"
        )
        logger.info("App Nap disabled — background activity token acquired.")
    }

    private func endActivityToken() {
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
            logger.info("App Nap activity token released.")
        }
    }
}

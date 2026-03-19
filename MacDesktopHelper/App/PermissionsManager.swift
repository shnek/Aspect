import AppKit
import ApplicationServices
import CoreGraphics
import Observation
import OSLog

// MARK: - PermissionsManager

/// Tracks and requests Accessibility API and Screen Recording permission state.
///
/// Conforms to `@Observable` so SwiftUI views automatically re-render when
/// permission state changes. Polling is used to detect the moment the user
/// grants access in System Settings without requiring any callback API.
@Observable
@MainActor
final class PermissionsManager {

    // MARK: - Observable State

    /// `true` when `AXIsProcessTrusted()` confirms Accessibility access.
    private(set) var accessibilityGranted: Bool

    /// `true` when Screen Recording access is confirmed via `CGWindowListCopyWindowInfo`.
    private(set) var screenRecordingGranted: Bool

    // MARK: - Convenience

    /// `true` when both Accessibility and Screen Recording permissions are granted.
    var allPermissionsGranted: Bool {
        accessibilityGranted && screenRecordingGranted
    }

    // MARK: - Private State

    private let logger = Logger(subsystem: "com.aspect.app", category: "Permissions")
    private static let debugLogging = false
    private var pollingTask: Task<Void, Never>?

    /// How frequently (in seconds) the permission status is re-checked
    /// while monitoring is active.
    private let pollingInterval: TimeInterval = 2

    // MARK: - Init

    init() {
        // Trigger the system accessibility prompt dialog on first launch.
        let promptKey = "AXTrustedCheckOptionPrompt" as CFString
        let options = [promptKey: true] as CFDictionary
        self.accessibilityGranted = AXIsProcessTrustedWithOptions(options)
        // Trigger the Screen Recording prompt so the app appears in System Settings
        // before performing the window-list check.
        PermissionsManager.triggerScreenRecordingPrompt()
        self.screenRecordingGranted = PermissionsManager.performScreenRecordingCheck()
        logger.info("PermissionsManager init — accessibility: \(self.accessibilityGranted), screenRecording: \(self.screenRecordingGranted)")
    }

    // MARK: - Public API

    /// Synchronously re-checks whether Accessibility access has been granted.
    ///
    /// Updates `accessibilityGranted` and returns the current state.
    @discardableResult
    func checkAccessibility() -> Bool {
        let granted = AXIsProcessTrusted()
        accessibilityGranted = granted
        return granted
    }

    /// Synchronously re-checks whether Screen Recording access has been granted.
    ///
    /// Updates `screenRecordingGranted` and returns the current state.
    @discardableResult
    func checkScreenRecording() -> Bool {
        let granted = PermissionsManager.performScreenRecordingCheck()
        screenRecordingGranted = granted
        return granted
    }

    /// Opens System Settings to the Accessibility privacy pane so the user
    /// can grant access to this application.
    func requestAccessibility() {
        // The structured URL scheme for macOS 13+ (Ventura and later).
        // On macOS 14 (Sonoma) this URL correctly deep-links into the
        // Privacy & Security > Accessibility section.
        let settingsURLString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"

        guard let url = URL(string: settingsURLString) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Opens System Settings to the Screen Recording privacy pane so the user
    /// can grant access to this application.
    func requestScreenRecording() {
        PermissionsManager.triggerScreenRecordingPrompt()
        let urlString = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Starts a background polling loop that fires every `pollingInterval`
    /// seconds. Runs continuously so the UI reflects permission changes in
    /// either direction (grant or revoke) without requiring a restart.
    ///
    /// Calling this method while monitoring is already active is a no-op.
    func startMonitoring() {
        guard pollingTask == nil else { return }

        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self else { break }
                self.checkAccessibility()
                self.checkScreenRecording()
                if Self.debugLogging { logger.info("Permission poll — accessibility: \(self.accessibilityGranted), screenRecording: \(self.screenRecordingGranted)") }
            }
        }
    }

    /// Cancels the background polling loop.
    func stopMonitoring() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    // MARK: - Private Helpers

    /// Triggers the macOS Screen Recording permission prompt by attempting
    /// a minimal screen capture. This causes the app to appear in
    /// System Settings > Privacy & Security > Screen & System Audio Recording.
    private static func triggerScreenRecordingPrompt() {
        // A 1x1 capture is enough to trigger the permission prompt.
        // The result is discarded — we only care about the side effect.
        let _ = CGWindowListCreateImage(
            CGRect(x: 0, y: 0, width: 1, height: 1),
            .optionOnScreenOnly,
            kCGNullWindowID,
            .nominalResolution
        )
    }

    /// Checks Screen Recording permission by attempting to read `kCGWindowName`
    /// for a window not owned by this process. If any such window exposes its
    /// name, the permission has been granted.
    private static func performScreenRecordingCheck() -> Bool {
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return false }

        let myPID = ProcessInfo.processInfo.processIdentifier
        for window in windowList {
            guard let ownerPID = window[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID != myPID else { continue }
            if window[kCGWindowName as String] != nil {
                return true
            }
        }
        return false
    }
}

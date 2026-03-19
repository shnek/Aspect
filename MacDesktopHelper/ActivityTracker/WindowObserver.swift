import AppKit
import ApplicationServices
import Observation
import OSLog

// MARK: - WindowObserver

/// Tracks the frontmost application and its focused window title.
///
/// Combines workspace activation notifications with a periodic poll so that
/// within-app context changes (e.g. browser tab switches) are also captured.
/// Requires Accessibility permission; degrades gracefully when it is absent.
@Observable
@MainActor
final class WindowObserver {

    // MARK: - Nested Types

    /// A snapshot of the currently active application and window.
    struct AppInfo: Sendable, Equatable {
        let bundleID: String
        let appName: String
        let windowTitle: String
    }

    // MARK: - Logging

    private let logger = Logger(subsystem: "com.aspect.app", category: "WindowObserver")
    private static let debugLogging = false

    // MARK: - Observable State

    /// The frontmost application and window title. `nil` until the first
    /// activation event fires after `start()` is called.
    private(set) var currentApp: AppInfo?

    // MARK: - Private State

    @ObservationIgnored
    nonisolated(unsafe) private var activationObserver: (any NSObjectProtocol)?
    @ObservationIgnored
    nonisolated(unsafe) private var pollTask: Task<Void, Never>?

    /// How often (in seconds) the window title is re-read within the same app.
    private let pollInterval: TimeInterval = 2

    // MARK: - Lifecycle

    deinit {
        // `Task.cancel()` is safe to call from any context — Task is Sendable.
        // We do NOT touch `activationObserver` here: accessing @MainActor-isolated
        // stored properties from deinit is undefined in Swift 6. Callers must
        // invoke `stop()` before releasing this object to ensure the workspace
        // observer is deregistered. Any leaked observer is harmless because the
        // closure captures [weak self] and will become a no-op after deallocation.
        pollTask?.cancel()
    }

    // MARK: - Public API

    /// Begins observing application activations and starts the title-poll loop.
    ///
    /// Calling this while already started is a no-op.
    func start() {
        guard activationObserver == nil else { return }

        // Capture the currently frontmost app immediately so `currentApp` is
        // populated before the first notification arrives.
        if let frontmost = NSWorkspace.shared.frontmostApplication {
            refreshCurrentApp(from: frontmost)
        }

        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self else { return }
            guard
                let userInfo = notification.userInfo,
                let app = userInfo[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication
            else { return }
            Task { @MainActor in
                self.refreshCurrentApp(from: app)
            }
        }

        startPollTask()
    }

    /// Stops observing and cancels the poll loop.
    func stop() {
        if let token = activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
            activationObserver = nil
        }
        pollTask?.cancel()
        pollTask = nil
    }

    // MARK: - Private Helpers

    /// Updates `currentApp` from a running application reference.
    private func refreshCurrentApp(from app: NSRunningApplication) {
        let bundleID  = app.bundleIdentifier ?? ""
        let appName   = app.localizedName ?? bundleID
        let title     = windowTitle(for: app.processIdentifier)

        logger.info("WindowObserver resolved — bundleID: \(bundleID, privacy: .public), appName: \(appName, privacy: .public), windowTitle: \"\(title, privacy: .public)\"")

        let info      = AppInfo(bundleID: bundleID, appName: appName, windowTitle: title)

        // Avoid publishing a redundant change.
        guard info != currentApp else { return }
        currentApp = info
    }

    /// Queries the Accessibility API for the title of the focused window
    /// belonging to `pid`. Falls back to `CGWindowListCopyWindowInfo` when
    /// the AX API returns an empty title (e.g. Firefox). Returns an empty
    /// string when neither source provides a title.
    private func windowTitle(for pid: pid_t) -> String {
        let trusted = AXIsProcessTrusted()
        if Self.debugLogging { logger.debug("windowTitle(for:) — pid: \(pid, privacy: .public), AXIsProcessTrusted: \(trusted, privacy: .public)") }

        // Primary: Accessibility API
        if trusted {
            let appElement = AXUIElementCreateApplication(pid)

            var windowRef: CFTypeRef?
            let focusedWindowError = AXUIElementCopyAttributeValue(
                appElement,
                kAXFocusedWindowAttribute as CFString,
                &windowRef
            )

            if focusedWindowError == .success, let windowElement = windowRef {
                if Self.debugLogging { logger.debug("windowTitle(for:) pid \(pid, privacy: .public) — kAXFocusedWindowAttribute succeeded") }

                var titleRef: CFTypeRef?
                // AXUIElementCopyAttributeValue always stores an AXUIElement into
                // windowRef when querying kAXFocusedWindowAttribute; the force-cast
                // from CFTypeRef is safe here because the AX API guarantees the
                // concrete type.
                let titleError = AXUIElementCopyAttributeValue(
                    windowElement as! AXUIElement,
                    kAXTitleAttribute as CFString,
                    &titleRef
                )

                if titleError == .success {
                    if let title = titleRef as? String, !title.isEmpty {
                        if Self.debugLogging { logger.debug("windowTitle(for:) pid \(pid, privacy: .public) — kAXTitleAttribute succeeded, title: \"\(title, privacy: .public)\"") }
                        return title
                    } else {
                        if Self.debugLogging { logger.debug("windowTitle(for:) pid \(pid, privacy: .public) — kAXTitleAttribute succeeded but title is empty or non-String") }
                    }
                } else {
                    if Self.debugLogging { logger.debug("windowTitle(for:) pid \(pid, privacy: .public) — kAXTitleAttribute failed, AXError: \(titleError.rawValue, privacy: .public)") }
                }
            } else {
                if Self.debugLogging { logger.debug("windowTitle(for:) pid \(pid, privacy: .public) — kAXFocusedWindowAttribute failed, AXError: \(focusedWindowError.rawValue, privacy: .public)") }
            }
        }

        // Fallback: CGWindowList API (more reliable for apps like Firefox that
        // don't expose titles via Accessibility).
        if Self.debugLogging { logger.debug("windowTitle(for:) pid \(pid, privacy: .public) — falling through to CGWindowList fallback") }
        return windowTitleFromCGWindowList(for: pid)
    }

    /// Reads the window title for `pid` directly from the window server via
    /// `CGWindowListCopyWindowInfo`. Only considers on-screen, layer-0 windows
    /// (normal application windows, not menu bar extras or overlays).
    private func windowTitleFromCGWindowList(for pid: pid_t) -> String {
        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            if Self.debugLogging { logger.debug("CGWindowList pid \(pid, privacy: .public) — CGWindowListCopyWindowInfo returned nil") }
            return ""
        }

        if Self.debugLogging { logger.debug("CGWindowList pid \(pid, privacy: .public) — total windows returned: \(windowList.count, privacy: .public)") }

        let matchingWindows = windowList.filter {
            ($0[kCGWindowOwnerPID as String] as? pid_t) == pid
        }
        if Self.debugLogging { logger.debug("CGWindowList pid \(pid, privacy: .public) — windows matching pid: \(matchingWindows.count, privacy: .public)") }

        for window in matchingWindows {
            let layer = window[kCGWindowLayer as String] as? Int
            let ownerName = window[kCGWindowOwnerName as String] as? String ?? "<nil>"
            let rawName = window[kCGWindowName as String]
            let nameDescription: String
            if rawName == nil {
                nameDescription = "<nil>"
            } else if let s = rawName as? String, s.isEmpty {
                nameDescription = "<empty>"
            } else if let s = rawName as? String {
                nameDescription = "\"\(s)\""
            } else {
                nameDescription = "<non-String>"
            }
            if Self.debugLogging { logger.debug("CGWindowList pid \(pid, privacy: .public) — layer: \(layer.map { String($0) } ?? "<nil>", privacy: .public), ownerName: \(ownerName, privacy: .public), kCGWindowName: \(nameDescription, privacy: .public)") }

            guard layer == 0,
                  let name = rawName as? String,
                  !name.isEmpty
            else { continue }
            if Self.debugLogging { logger.debug("CGWindowList pid \(pid, privacy: .public) — result: \"\(name, privacy: .public)\"") }
            return name
        }

        if Self.debugLogging { logger.debug("CGWindowList pid \(pid, privacy: .public) — result: <empty, no matching layer-0 window with a title>") }
        return ""
    }

    /// Starts (or restarts) the background poll loop.
    private func startPollTask() {
        pollTask?.cancel()

        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(self?.pollInterval ?? 2))
                guard !Task.isCancelled, let self else { break }

                // Re-read the title for the currently frontmost app so
                // within-app context changes (tabs, documents) are captured.
                if let app = NSWorkspace.shared.frontmostApplication {
                    self.refreshCurrentApp(from: app)
                }
            }
        }
    }
}

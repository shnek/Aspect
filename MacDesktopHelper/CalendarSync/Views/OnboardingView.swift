import SwiftUI
import AppKit

// MARK: - OnboardingStep

private enum OnboardingStep: Int, CaseIterable {
    case welcome
    case accessibility
    case accounts
    case syncRules
    case done

    var title: String {
        switch self {
        case .welcome:       return "Welcome to Aspect"
        case .accessibility: return "Grant Accessibility Permission"
        case .accounts:      return "Connect Calendar Accounts"
        case .syncRules:     return "Configure Sync Rules"
        case .done:          return "You're All Set"
        }
    }

    var subtitle: String {
        switch self {
        case .welcome:
            return "Aspect tracks your activity and keeps your calendars in sync automatically."
        case .accessibility:
            return "Activity tracking requires Accessibility permission to observe which app is in focus. Your data stays on this Mac."
        case .accounts:
            return "Connect a Google or Microsoft account to start syncing events between calendars."
        case .syncRules:
            return "Define which calendars share events and how much detail to copy."
        case .done:
            return "Aspect is ready. You can revisit these settings any time from the main window."
        }
    }

    var systemImage: String {
        switch self {
        case .welcome:       return "rectangle.3.group.fill"
        case .accessibility: return "accessibility"
        case .accounts:      return "person.crop.circle.badge.plus"
        case .syncRules:     return "arrow.triangle.2.circlepath.circle.fill"
        case .done:          return "checkmark.seal.fill"
        }
    }
}

// MARK: - OnboardingView

/// First-launch onboarding flow. Shown when the `hasCompletedOnboarding`
/// UserDefaults key is absent or `false`. Each step has a clear call-to-action.
/// The user may skip the entire flow at any step by pressing "Skip".
struct OnboardingView: View {

    // MARK: - UserDefaults Key

    static let hasCompletedOnboardingKey = "hasCompletedOnboarding"

    // MARK: - State

    @State private var currentStep: OnboardingStep = .welcome
    @State private var accessibilityGranted: Bool = AXIsProcessTrusted()

    let onDismiss: () -> Void

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            stepIndicator
                .padding(.top, 32)
                .padding(.horizontal, 40)

            Spacer()

            stepContent
                .padding(.horizontal, 48)
                .multilineTextAlignment(.center)

            Spacer()

            navigationButtons
                .padding(.horizontal, 40)
                .padding(.bottom, 32)
        }
        .frame(width: 540, height: 460)
        .background(.windowBackground)
    }

    // MARK: - Step Indicator

    private var stepIndicator: some View {
        HStack(spacing: 8) {
            ForEach(OnboardingStep.allCases, id: \.rawValue) { step in
                Capsule()
                    .fill(
                        step.rawValue <= currentStep.rawValue
                            ? Color.accentColor
                            : Color.secondary.opacity(0.25)
                    )
                    .frame(height: 4)
                    .animation(.easeInOut(duration: 0.25), value: currentStep)
            }
        }
    }

    // MARK: - Step Content

    @ViewBuilder
    private var stepContent: some View {
        VStack(spacing: 20) {
            Image(systemName: currentStep.systemImage)
                .font(.system(size: 64))
                .foregroundStyle(.tint)
                .symbolRenderingMode(.hierarchical)

            Text(currentStep.title)
                .font(.title2)
                .fontWeight(.semibold)

            Text(currentStep.subtitle)
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            stepActionView
        }
    }

    @ViewBuilder
    private var stepActionView: some View {
        switch currentStep {
        case .welcome:
            EmptyView()

        case .accessibility:
            VStack(spacing: 12) {
                if accessibilityGranted {
                    Label("Permission granted", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.callout)
                } else {
                    Button("Open System Settings") {
                        openAccessibilitySettings()
                    }
                    .buttonStyle(.bordered)

                    Button("Check Permission Status") {
                        accessibilityGranted = AXIsProcessTrusted()
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

        case .accounts:
            Text("Use the Calendar Accounts screen to add accounts after setup.")
                .font(.caption)
                .foregroundStyle(.secondary)

        case .syncRules:
            Text("Use the Sync Rules screen to define propagation rules after setup.")
                .font(.caption)
                .foregroundStyle(.secondary)

        case .done:
            EmptyView()
        }
    }

    // MARK: - Navigation Buttons

    private var navigationButtons: some View {
        HStack {
            if currentStep != .done {
                Button("Skip") {
                    completeOnboarding()
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .font(.callout)
            }

            Spacer()

            HStack(spacing: 12) {
                if currentStep.rawValue > 0 {
                    Button("Back") {
                        withAnimation { advance(by: -1) }
                    }
                    .buttonStyle(.bordered)
                }

                Button(currentStep == .done ? "Get Started" : "Next") {
                    if currentStep == .done {
                        completeOnboarding()
                    } else {
                        withAnimation { advance(by: 1) }
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: [])
            }
        }
    }

    // MARK: - Helpers

    private func advance(by delta: Int) {
        let newRaw = currentStep.rawValue + delta
        if let next = OnboardingStep(rawValue: newRaw) {
            currentStep = next
        }
    }

    private func completeOnboarding() {
        UserDefaults.standard.set(true, forKey: Self.hasCompletedOnboardingKey)
        onDismiss()
    }

    private func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }
}

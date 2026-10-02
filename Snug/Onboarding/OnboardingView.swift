import SwiftUI

struct OnboardingView: View {
    @State private var step = 0
    @State private var accessibilityGranted = AccessibilityMenuBarHelper.isGranted
    @State private var pollTimer: Timer?

    var onComplete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Content area
            Group {
                switch step {
                case 0: welcomeStep
                case 1: howItWorksStep
                case 2: accessibilityStep
                default: EmptyView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.asymmetric(
                insertion: .move(edge: .trailing).combined(with: .opacity),
                removal: .move(edge: .leading).combined(with: .opacity)
            ))
            .id(step)

            // Step indicator dots
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(i == step ? Color.primary : Color.secondary.opacity(0.3))
                        .frame(width: 7, height: 7)
                }
            }
            .padding(.bottom, 20)
        }
        .frame(width: 480, height: 360)
        .onDisappear {
            pollTimer?.invalidate()
            pollTimer = nil
        }
    }

    // MARK: - Step 1: Welcome

    private var welcomeStep: some View {
        VStack(spacing: 16) {
            Spacer()

            if let appIcon = NSImage(named: "AppIcon") {
                Image(nsImage: appIcon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 80, height: 80)
            }

            Text("Welcome to Snug")
                .font(.largeTitle.bold())

            Text("A tiny utility that keeps your menu bar tidy.")
                .font(.body)
                .foregroundStyle(.secondary)

            Spacer()

            Button("Get Started") {
                withAnimation(.easeInOut(duration: 0.3)) {
                    step = 1
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            Spacer()
                .frame(height: 24)
        }
        .padding(.horizontal, 40)
    }

    // MARK: - Step 2: How It Works

    private var howItWorksStep: some View {
        VStack(spacing: 16) {
            Spacer()

            Text("How It Works")
                .font(.title.bold())

            VStack(alignment: .leading, spacing: 14) {
                Label {
                    Text(UsageText.dragToHide)
                } icon: {
                    Image(systemName: "arrow.left.arrow.right")
                        .foregroundStyle(.blue)
                        .frame(width: 20)
                }

                Label {
                    Text(UsageText.toggle)
                } icon: {
                    Image(systemName: "circle.lefthalf.filled")
                        .foregroundStyle(.blue)
                        .frame(width: 20)
                }

                Label {
                    Text(UsageText.count)
                } icon: {
                    Image(systemName: "number")
                        .foregroundStyle(.blue)
                        .frame(width: 20)
                }

                Label {
                    Text(UsageText.rightClick)
                } icon: {
                    Image(systemName: "cursorarrow.click.2")
                        .foregroundStyle(.blue)
                        .frame(width: 20)
                }
            }
            .font(.callout)
            .padding(.horizontal, 8)

            Spacer()

            Button("Continue") {
                withAnimation(.easeInOut(duration: 0.3)) {
                    step = 2
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            Spacer()
                .frame(height: 24)
        }
        .padding(.horizontal, 40)
    }

    // MARK: - Step 3: Accessibility

    private var accessibilityStep: some View {
        VStack(spacing: 16) {
            Spacer()

            if accessibilityGranted {
                Image(systemName: "checkmark.shield.fill")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 48, height: 48)
                    .foregroundStyle(.green)
                    .transition(.scale.combined(with: .opacity))
            } else {
                Image(systemName: "lock.shield")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 48, height: 48)
                    .foregroundStyle(.secondary)
            }

            Text("Accessibility Access")
                .font(.title.bold())

            if accessibilityGranted {
                Text(UsageText.accessibilityGrantedNote)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Text(UsageText.accessibilityExplanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Spacer()

            if accessibilityGranted {
                Button("Done") {
                    finishOnboarding()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else {
                Button("Grant Access") {
                    AccessibilityMenuBarHelper.promptForAccess()
                    startPolling()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button("Skip for now") {
                    finishOnboarding()
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .font(.callout)
            }

            Spacer()
                .frame(height: 24)
        }
        .padding(.horizontal, 40)
        .onAppear {
            // Check once on appear in case it was already granted
            accessibilityGranted = AccessibilityMenuBarHelper.isGranted
            if !accessibilityGranted {
                startPolling()
            }
        }
    }

    // MARK: - Helpers

    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            Task { @MainActor in
                let granted = AccessibilityMenuBarHelper.isGranted
                if granted != accessibilityGranted {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        accessibilityGranted = granted
                    }
                }
            }
        }
    }

    private func finishOnboarding() {
        pollTimer?.invalidate()
        pollTimer = nil
        AppPreferences.shared.hasCompletedOnboarding = true
        onComplete()
    }
}

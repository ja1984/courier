import CourierCore
import SwiftUI

/// Slim bar above the tabs when a newer Courier is on GitHub.
struct UpdateBanner: View {
    let update: AvailableUpdate
    let currentVersion: AppVersion?
    let onDownload: () -> Void
    let onReleaseNotes: () -> Void
    let onSkip: () -> Void
    let onDismiss: () -> Void

    private var message: String {
        let current = currentVersion.map { " You have \($0)." } ?? ""
        return "Courier \(update.version) is available.\(current)"
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text(message)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Button("Release Notes", action: onReleaseNotes)
                .buttonStyle(.link)
                .font(.system(size: 12))
            Button("Skip This Version", action: onSkip)
                .controlSize(.small)
            Button("Download", action: onDownload)
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .tooltip("Hide until the next check")
            .accessibilityLabel("Hide update notice")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.08))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(message)
    }
}

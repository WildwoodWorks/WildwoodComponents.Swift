#if os(iOS)
// Shown while the signed-in user's account is scheduled for deletion, with a "Keep my account"
// button. Signing in does not cancel a deletion, so without this the user has no reminder. Parity
// with .NET PendingDeletionBanner and the React / React Native one.

import SwiftUI
import WildwoodCore
import WildwoodTestIDs

public struct PendingDeletionBanner: View {
    @Environment(\.wildwoodClient) private var client

    private let pending: PendingDeletion?
    private let onCancelled: (() -> Void)?

    @State private var isBusy = false
    @State private var dismissedRequestId: String?
    @State private var errorMessage: String?

    /// - Parameters:
    ///   - pending: defaults to the signed-in user's `pendingDeletion`. Nothing renders without one.
    ///   - onCancelled: the user kept their account.
    public init(pending: PendingDeletion? = nil, onCancelled: (() -> Void)? = nil) {
        self.pending = pending
        self.onCancelled = onCancelled
    }

    public var body: some View {
        if let shown {
            VStack(alignment: .leading, spacing: 8) {
                Text("Your account is scheduled for deletion on \(shown.scheduledFor.formatted(date: .long, time: .omitted)).")
                    .font(.callout)
                Button("Keep my account") { Task { await keep(shown) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBusy)
                    .accessibilityIdentifier(AccountDeletionTestID.bannerCancel)
                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier(AccountDeletionTestID.bannerError)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.yellow.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AccountDeletionTestID.banner)
        }
    }

    private var shown: PendingDeletion? {
        guard let value = pending ?? client?.session.user?.pendingDeletion,
              !value.requestId.isEmpty, value.requestId != dismissedRequestId else { return nil }
        return value
    }

    private func keep(_ deletion: PendingDeletion) async {
        guard let client = requireClient(client, component: "PendingDeletionBanner") else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            try await client.account.cancelDeletion()
            dismissedRequestId = deletion.requestId
            client.session.clearPendingDeletion()
            onCancelled?()
        } catch is CancellationError {
            // The view went away: nothing to report.
        } catch {
            errorMessage = WildwoodAccountDeletionModel.message(
                for: error,
                fallback: "The deletion could not be cancelled. Try again."
            )
        }
    }
}
#endif

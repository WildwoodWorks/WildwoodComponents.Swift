// Delete my account and download my data (GDPR Art. 15, 17, 20) for the signed-in user. Port of
// @wildwood/react-shared useAccountDeletion and .NET AccountDeletionComponent.

import Foundation
import Observation
import WildwoodCore
import WildwoodTestIDs

@MainActor
@Observable
public final class WildwoodAccountDeletionModel {
    /// The word the user types to turn the delete button on. Same in every stack.
    public static let confirmWord = "DELETE"

    /// The first status load has finished.
    public private(set) var loaded = false
    public private(set) var status: AccountDeletionStatus?
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?
    public private(set) var successMessage: String?
    /// A confirmation code was emailed.
    public private(set) var codeSent = false
    /// The last deletion result, kept so the erasure reference can be shown.
    public private(set) var result: AccountDeletionResult?

    /// The deletion was scheduled. The API has already signed the user out everywhere; unless
    /// `signOutOnDeletion` is false the local session is cleared right after this runs.
    @ObservationIgnored public var onDeletionScheduled: ((AccountDeletionResult) -> Void)?
    /// The account was erased at once (grace period 0). `erasureReference` is set.
    @ObservationIgnored public var onDeletionCompleted: ((AccountDeletionResult) -> Void)?
    /// The user kept their account.
    @ObservationIgnored public var onDeletionCancelled: (() -> Void)?

    @ObservationIgnored private let client: WildwoodClient
    @ObservationIgnored private let signOutOnDeletion: Bool

    public init(client: WildwoodClient, signOutOnDeletion: Bool = true) {
        self.client = client
        self.signOutOnDeletion = signOutOnDeletion
    }

    /// What to show; nil until the status is loaded, and when it could not be loaded.
    public var state: AccountDeletionTestID.State? {
        guard loaded else { return nil }
        if result?.isCompleted == true { return .erased }
        if result?.isScheduled == true { return .scheduled }
        guard let status else { return nil }
        if status.pending != nil { return .pending }
        return status.enabled ? .ready : .disabled
    }

    /// The confirmation the app asks for has been given and the guard word typed.
    public func canSubmit(password: String, emailCode: String, typedWord: String) -> Bool {
        guard !isLoading, let status,
              typedWord.trimmingCharacters(in: .whitespacesAndNewlines) == Self.confirmWord else { return false }
        switch status.confirmation {
        case .password: return !password.isEmpty
        case .emailCode: return !emailCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .none: return true
        }
    }

    /// Safe to call again to refresh.
    public func load() async {
        errorMessage = nil
        // Cancelled when the view went away: not loaded, so the next appearance loads again.
        if await reload() { loaded = true }
    }

    @discardableResult
    public func sendCode() async -> Bool {
        await run(fallback: "The confirmation code could not be sent. Try again shortly.") {
            try await self.client.account.sendDeletionCode()
            self.codeSent = true
            self.successMessage = "We emailed you a confirmation code."
            return true
        } ?? false
    }

    /// Asks for the deletion. Nil when it was refused; ``errorMessage`` then says why.
    @discardableResult
    public func requestDeletion(password: String? = nil, emailCode: String? = nil) async -> AccountDeletionResult? {
        await run(fallback: "Your account could not be deleted.") {
            let answer = try await self.client.account.requestDeletion(password: password, emailCode: emailCode)
            self.result = answer
            if answer.isCompleted {
                self.onDeletionCompleted?(answer)
            } else if answer.isProcessing {
                // An immediate erasure hit a temporary problem; the platform retries it and the session is intact.
                self.successMessage = "Your account is being deleted. This can take a few minutes, and we'll email you when it's done."
                await self.reload()
            } else {
                self.successMessage = "Your account is scheduled for deletion. We've emailed you the details."
                self.onDeletionScheduled?(answer)
            }
            if answer.endedSessions, self.signOutOnDeletion {
                // The same full sign-out a host does: AuthService drops the stored user and tokens (its
                // server call is best-effort, and the API has already revoked them), then the session.
                await self.client.auth.logout()
                self.client.session.logout()
            }
            return answer
        }
    }

    @discardableResult
    public func cancelDeletion() async -> Bool {
        await run(fallback: "The deletion could not be cancelled.") {
            try await self.client.account.cancelDeletion()
            self.client.session.clearPendingDeletion()
            self.status?.pending = nil
            await self.reload()
            self.successMessage = "Your account will not be deleted."
            self.onDeletionCancelled?()
            return true
        } ?? false
    }

    /// Downloads the export; the caller saves or shares it. Nil on failure.
    public func exportData() async -> AccountDataExport? {
        let limitMessage = "You can download your data once every 10 minutes. Try again shortly."
        // The 429 is the export's own limit. The other calls share the API's sign-in rate limiter,
        // whose message is about that.
        return await run(fallback: "Your data could not be downloaded.", rateLimitMessage: limitMessage) {
            try await self.client.account.exportData()
        }
    }

    /// The export was downloaded but this device could not save or share it.
    func reportShareFailure() {
        errorMessage = "Your data was downloaded but could not be shared from this device."
    }

    public func clearMessages() {
        errorMessage = nil
        successMessage = nil
    }

    // MARK: - Private

    /// False when the load was cancelled.
    @discardableResult
    private func reload() async -> Bool {
        do {
            status = try await client.account.getDeletionStatus()
        } catch is CancellationError {
            return false
        } catch {
            errorMessage = Self.message(for: error, fallback: "Could not load your account settings.")
        }
        return true
    }

    /// One action with the shared loading / error / success bookkeeping. Nil when it threw.
    private func run<Value: Sendable>(
        fallback: String,
        rateLimitMessage: String? = nil,
        _ action: @MainActor () async throws -> Value
    ) async -> Value? {
        guard !isLoading else { return nil }
        isLoading = true
        clearMessages()
        defer { isLoading = false }
        do {
            return try await action()
        } catch is CancellationError {
            return nil
        } catch {
            if let rateLimitMessage, (error as? WildwoodError)?.status == 429 {
                errorMessage = rateLimitMessage
            } else {
                errorMessage = Self.message(for: error, fallback: fallback)
            }
            return nil
        }
    }

    /// The API's own message when it sent one, else the fallback.
    static func message(for error: any Error, fallback: String) -> String {
        guard let error = error as? WildwoodError, let details = error.details,
              let body = (try? JSONSerialization.jsonObject(with: details)) as? [String: Any],
              ["message", "errorMessage", "error"].contains(where: { body[$0] is String }),
              !error.message.isEmpty else { return fallback }
        return error.message
    }
}

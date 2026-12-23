// Account deletion and data export (GDPR Art. 15, 17, 20). Ported from
// @wildwood/core/src/account/types.ts and .NET Shared/Models/AccountDeletionModels.cs.

import Foundation

/// How the user confirms a deletion request.
public enum AccountDeletionConfirmation: String, Codable, Sendable, Equatable {
    /// Type the account's password.
    case password
    /// The user has no password: request a code with ``AccountService/sendDeletionCode()`` and type it.
    case emailCode
    /// The app asks for no confirmation.
    case none

    /// A value this SDK does not know asks for the password, and the API has the final say.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AccountDeletionConfirmation(rawValue: raw) ?? .password
    }
}

/// A scheduled deletion of the signed-in user's account that can still be cancelled.
public struct PendingDeletion: Codable, Sendable, Equatable {
    public var requestId: String
    /// When the account will be erased.
    public var scheduledFor: Date

    public init(requestId: String, scheduledFor: Date) {
        self.requestId = requestId
        self.scheduledFor = scheduledFor
    }
}

/// `GET api/account/deletion`: what the deletion UI needs for the signed-in user and their app.
public struct AccountDeletionStatus: Codable, Sendable, Equatable {
    /// The app lets users delete their own account.
    public var enabled: Bool
    /// Days between the request and the erasure; 0 erases immediately.
    public var gracePeriodDays: Int
    /// The app lets users download a copy of their data.
    public var exportEnabled: Bool
    public var confirmation: AccountDeletionConfirmation
    public var pending: PendingDeletion?

    public init(
        enabled: Bool = false,
        gracePeriodDays: Int = 0,
        exportEnabled: Bool = false,
        confirmation: AccountDeletionConfirmation = .password,
        pending: PendingDeletion? = nil
    ) {
        self.enabled = enabled
        self.gracePeriodDays = gracePeriodDays
        self.exportEnabled = exportEnabled
        self.confirmation = confirmation
        self.pending = pending
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        gracePeriodDays = try container.decodeIfPresent(Int.self, forKey: .gracePeriodDays) ?? 0
        exportEnabled = try container.decodeIfPresent(Bool.self, forKey: .exportEnabled) ?? false
        confirmation = try container.decodeIfPresent(AccountDeletionConfirmation.self, forKey: .confirmation) ?? .password
        pending = try container.decodeIfPresent(PendingDeletion.self, forKey: .pending)
    }
}

/// `POST api/account/deletion`: the result of a deletion request.
public struct AccountDeletionResult: Codable, Sendable, Equatable {
    public var requestId: String
    /// `Scheduled` (erased after the grace period; every session has been signed out), `Completed`
    /// (erased now; ``erasureReference`` is set), or `Processing` (an immediate erasure hit a
    /// temporary problem and will be retried; sessions are intact).
    public var status: String
    public var scheduledFor: Date?
    /// Set when the account was erased immediately. Show it to the user.
    public var erasureReference: String?

    public init(requestId: String = "", status: String, scheduledFor: Date? = nil, erasureReference: String? = nil) {
        self.requestId = requestId
        self.status = status
        self.scheduledFor = scheduledFor
        self.erasureReference = erasureReference
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        requestId = try container.decodeIfPresent(String.self, forKey: .requestId) ?? ""
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? ""
        scheduledFor = try container.decodeIfPresent(Date.self, forKey: .scheduledFor)
        erasureReference = try container.decodeIfPresent(String.self, forKey: .erasureReference)
    }

    public var isScheduled: Bool { status.lowercased() == "scheduled" }
    public var isCompleted: Bool { status.lowercased() == "completed" }
    public var isProcessing: Bool { status.lowercased() == "processing" }

    /// The API ended every session of this user, so the app must sign out locally too.
    public var endedSessions: Bool { isScheduled || isCompleted }
}

/// A downloaded copy of the user's data (`GET api/account/export`).
public struct AccountDataExport: Sendable, Equatable {
    /// The export document, JSON as the API sent it.
    public var content: Data
    public var fileName: String
    public var contentType: String

    public init(content: Data, fileName: String, contentType: String) {
        self.content = content
        self.fileName = fileName
        self.contentType = contentType
    }
}

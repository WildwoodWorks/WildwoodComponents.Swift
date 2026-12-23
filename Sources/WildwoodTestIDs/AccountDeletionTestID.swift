// The account deletion UI's test hooks, spelled the way SwiftUI can carry them.
//
// The web hangs `data-ww-account-deletion-*` attributes off these controls, and
// `data-ww-account-deletion-state="ready"` names what the component shows. A SwiftUI element carries
// ONE `accessibilityIdentifier`, so the names here are the web's without `data-ww-`, and the state is
// `account-deletion-state:ready`. React Native uses the same strings.
//
// Like the other vocabularies, deliberately NOT inside `#if os(iOS)`: there is nothing
// platform-specific about a string.

import Foundation

/// The accessibility identifiers of ``AccountDeletionComponent`` and ``PendingDeletionBanner``.
public enum AccountDeletionTestID {
    /// What ``AccountDeletionComponent`` is showing.
    public enum State: String, CaseIterable, Sendable {
        /// The user can ask for deletion.
        case ready
        /// A deletion is scheduled and the user can still keep the account.
        case pending
        /// The user just asked for deletion and is signed out, so there is nothing to cancel with.
        case scheduled
        /// The account was deleted at once.
        case erased
        /// The app does not let users delete their own account.
        case disabled
    }

    public static let root: String = "account-deletion"
    public static let error: String = "account-deletion-error"
    public static let success: String = "account-deletion-success"
    public static let password: String = "account-deletion-password"
    public static let sendCode: String = "account-deletion-send-code"
    public static let code: String = "account-deletion-code"
    /// The field for the typed word.
    public static let confirm: String = "account-deletion-confirm"
    public static let submit: String = "account-deletion-submit"
    /// "Keep my account" inside the component.
    public static let cancel: String = "account-deletion-cancel"
    public static let erasureReference: String = "erasure-reference"
    public static let exportButton: String = "account-export-button"

    public static let banner: String = "pending-deletion"
    public static let bannerCancel: String = "pending-deletion-cancel"
    public static let bannerError: String = "pending-deletion-error"

    public static func state(_ state: State) -> String {
        "account-deletion-state:\(state.rawValue)"
    }
}

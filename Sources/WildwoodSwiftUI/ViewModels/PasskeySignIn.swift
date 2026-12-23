// "Sign in with Passkey" on the login view: the rule for showing the button, the injected assertion
// ceremony, and the Passkey provider filter. Port of JS `shouldShowPasskeySignIn` /
// `isPasskeyProvider` (@wildwood/react-shared), the counterpart of .NET Blazor's HandlePasskeyLogin.
//
// The assertion ceremony is INJECTED, as passkey creation is: an `ASAuthorizationController`
// assertion needs the app's associated-domains entitlement and its own presentation anchor, so the
// host supplies it and this package takes no AuthenticationServices dependency for it.

import Foundation
import WildwoodCore

/// Runs the platform's passkey assertion ceremony over the server's authentication options (the raw
/// JSON `getPasskeyAuthenticationOptions` returns) and answers the assertion to verify. Throw
/// `CancellationError` when the user cancels or has no passkey: the login view then shows
/// ``PasskeySignIn/unfinishedNote`` instead of an error.
public typealias PasskeyCredentialAuthenticator = @MainActor (Data) async throws -> PasskeyAssertionCredential

public enum PasskeySignIn {
    /// Shown when a passkey sign-in ends without one. Same text in every stack.
    public static let unfinishedNote = "Passkey sign-in did not finish. If this device has no passkey yet, sign in another way, then add one from your account settings."

    /// The button shows only when every condition holds.
    /// - Parameters:
    ///   - showParameter: The component's `showPasskeySignIn` parameter.
    ///   - canAuthenticateWithPasskey: The host injected an assertion ceremony
    ///     (`PasskeyCredentialAuthenticator`).
    ///   - appPasskeyEnabled: The server reports passkeys enabled for the app.
    public static func shouldShow(
        showParameter: Bool,
        canAuthenticateWithPasskey: Bool,
        appPasskeyEnabled: Bool
    ) -> Bool {
        showParameter && canAuthenticateWithPasskey && appPasskeyEnabled
    }

    /// The server lists passkeys as a provider named `Passkey`. It is not an OAuth provider, so it
    /// never renders as a social button: the login view's passkey button covers it.
    public static func isPasskeyProvider(_ provider: AuthProvider) -> Bool {
        provider.name.lowercased() == "passkey"
    }
}

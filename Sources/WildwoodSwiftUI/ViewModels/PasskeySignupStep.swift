// Whether AuthenticationComponent offers the optional "add a passkey" step after a new account signs
// in for the first time. Port of .NET `PasskeySignupStep.ShouldOffer` and JS
// `shouldOfferPasskeySetup`; kept pure so the rule can be pinned without a view.

import Foundation

public enum PasskeySignupStep {
    /// The step is offered only when every condition holds.
    /// - Parameters:
    ///   - isNewSignup: The completing sign-in came from this component's registration path.
    ///   - offerParameter: The component's `offerPasskeySetupOnSignup` parameter.
    ///   - canCreatePasskey: The host injected a passkey creation ceremony (`PasskeyCredentialCreator`).
    ///     Without one the embedded manager could not add a passkey, so the step is never offered.
    ///   - appPasskeyEnabled: The server reports passkeys enabled for the app.
    public static func shouldOffer(
        isNewSignup: Bool,
        offerParameter: Bool,
        canCreatePasskey: Bool,
        appPasskeyEnabled: Bool
    ) -> Bool {
        isNewSignup && offerParameter && canCreatePasskey && appPasskeyEnabled
    }
}

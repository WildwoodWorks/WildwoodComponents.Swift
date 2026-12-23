// Authentication flow state machine — port of react-shared's
// useAuthenticationLogic. No SwiftUI import: views observe this model.

import Foundation
import Observation
import WildwoodCore

public enum AuthView: Sendable, Equatable {
    case login, register, twoFactor, passwordReset, forgotPassword, disclaimers
    /// The app requires two-factor authentication and the user has not set it up: the session is
    /// signed in with restricted tokens until they enroll.
    case twoFactorEnrollment
    /// A newly registered user is offered an optional passkey before sign-in completes. Added
    /// November 2026: source-breaking only for a host that switches over `AuthView` exhaustively,
    /// the same policy `.twoFactorEnrollment` followed.
    case passkeySetup
}

@MainActor
@Observable
public final class WildwoodAuthModel {
    @ObservationIgnored private let client: WildwoodClient
    @ObservationIgnored public let appId: String?
    @ObservationIgnored private let title: String?
    @ObservationIgnored private let showDetailedErrors: Bool
    @ObservationIgnored private let platform: String
    @ObservationIgnored private let deviceInfo: String
    @ObservationIgnored private let deviceName: String
    @ObservationIgnored private let onAuthenticationSuccess: ((AuthenticationResponse) -> Void)?
    @ObservationIgnored private let onAuthenticationError: ((String) -> Void)?
    /// The app requires two-factor and this user has none. When set, the host takes over (e.g.
    /// routes to its own security screen) and the built-in enrollment view is NOT shown; the
    /// restricted session is still signed in, because enrollment calls need its tokens. Same
    /// contract as .NET's OnTwoFactorEnrollmentRequired and JS's onTwoFactorEnrollmentRequired.
    @ObservationIgnored private let onTwoFactorEnrollmentRequired: ((AuthenticationResponse) -> Void)?
    /// Offer a newly registered user a passkey before sign-in completes (.NET
    /// `OfferPasskeySetupOnSignup`, JS `offerPasskeySetupOnSignup`).
    @ObservationIgnored private let offerPasskeySetupOnSignup: Bool
    /// The host injected a passkey creation ceremony; without one the step is never offered.
    @ObservationIgnored private let canCreatePasskey: Bool
    /// Show "Sign in with Passkey" on the login view (JS `showPasskeySignIn`).
    @ObservationIgnored private let showPasskeySignIn: Bool
    /// The host's passkey assertion ceremony; without one passkey sign-in is never offered.
    @ObservationIgnored private let authenticatePasskeyCredential: PasskeyCredentialAuthenticator?
    /// The login view shows "Sign in with Passkey": the host allows it, a ceremony was injected, and
    /// the server reports passkeys enabled for the app. Set by ``loadConfiguration()``; false on any
    /// failure.
    public private(set) var passkeySignInAvailable = false

    // Passkey setup after sign-up. The mark is set by the registration path and consumed (one-shot)
    // when sign-in completes; `userId` is the account the registration signed in as, so a completing
    // sign-in for a different user is not treated as a signup.
    private struct NewSignupMark { let userId: String? }
    @ObservationIgnored private var newSignupMark: NewSignupMark?
    @ObservationIgnored private var passkeySetupResponse: AuthenticationResponse?
    /// The in-flight "is the step offered?" check; async entry points await it so they return
    /// only once the outcome (step shown or success reported) is settled.
    @ObservationIgnored private(set) var passkeyDecision: Task<Void, Never>?
    /// A passkey changed on the `.passkeySetup` view: show "Continue" rather than "Skip for now".
    public private(set) var passkeyAdded = false

    // View state
    public private(set) var view: AuthView = .login
    public var isLoading = false
    public var errorMessage = ""
    public var successMessage = ""
    /// The last passkey sign-in was dismissed or found no passkey (the platform does not say which).
    /// The login view then shows ``PasskeySignIn/unfinishedNote``, not an error.
    public private(set) var passkeySignInUnfinished = false

    // Config
    public private(set) var authConfig: AuthenticationConfiguration?
    public private(set) var captchaConfig: CaptchaConfiguration?
    public private(set) var providers: [AuthProvider] = []

    // Login form
    public var username = ""
    public var password = ""
    public var rememberMe = false

    // Registration form
    public var regFirstName = ""
    public var regLastName = ""
    public var regUsername = ""
    public var regEmail = ""
    public var regPassword = ""
    public var regConfirmPassword = ""

    // 2FA
    public private(set) var twoFactorSessionId = ""
    public private(set) var twoFactorMethods: [TwoFactorMethodInfo] = []
    public var selectedTwoFactorMethod = ""
    public var twoFactorCode = ""
    public var showRecoveryInput = false
    public var recoveryCode = ""
    public var rememberDevice = false

    // Password reset
    public var newPassword = ""
    public var confirmPassword = ""

    // Forgot password
    public var forgotEmail = ""

    // CAPTCHA: solved token (single-use) and a counter the widget uses as its
    // identity, so a fresh challenge renders after every consumed token.
    public var captchaToken: String?
    public private(set) var captchaAttempt = 0

    // Auth response held between views (2FA / reset / disclaimers)
    public private(set) var pendingAuth: AuthenticationResponse?

    public init(
        client: WildwoodClient,
        appId: String? = nil,
        title: String? = nil,
        showDetailedErrors: Bool = true,
        onAuthenticationSuccess: ((AuthenticationResponse) -> Void)? = nil,
        onAuthenticationError: ((String) -> Void)? = nil,
        onTwoFactorEnrollmentRequired: ((AuthenticationResponse) -> Void)? = nil,
        offerPasskeySetupOnSignup: Bool = true,
        canCreatePasskey: Bool = false,
        showPasskeySignIn: Bool = true,
        authenticatePasskeyCredential: PasskeyCredentialAuthenticator? = nil
    ) {
        self.offerPasskeySetupOnSignup = offerPasskeySetupOnSignup
        self.canCreatePasskey = canCreatePasskey
        self.showPasskeySignIn = showPasskeySignIn
        self.authenticatePasskeyCredential = authenticatePasskeyCredential
        self.client = client
        self.appId = appId ?? client.config.appId
        self.title = title
        self.showDetailedErrors = showDetailedErrors
        self.platform = "ios"
        self.deviceInfo = PlatformDetection.deviceInfo()
        self.deviceName = "iOS Device"
        self.onAuthenticationSuccess = onAuthenticationSuccess
        self.onAuthenticationError = onAuthenticationError
        self.onTwoFactorEnrollmentRequired = onTwoFactorEnrollmentRequired
    }

    // MARK: - Configuration

    public func loadConfiguration() async {
        guard let appId, !appId.isEmpty else { return }
        async let ac = client.auth.getAuthenticationConfiguration(appId: appId)
        async let cc = client.auth.getCaptchaConfiguration(appId: appId)
        async let prov = client.auth.getAvailableProviders(appId: appId)
        authConfig = await ac
        captchaConfig = await cc
        // Passkeys are signed in with the login view's own button, never as an OAuth redirect.
        providers = await prov.filter { !PasskeySignIn.isPasskeyProvider($0) }
        if let captchaConfig {
            client.captcha.setConfiguration(captchaConfig)
        }
        await loadPasskeySignInAvailability(appId: appId)
    }

    /// The enabled check is asked only when the host allows the button and injected a ceremony.
    /// `isPasskeyEnabled` answers false on any failure, so the button stays hidden then.
    private func loadPasskeySignInAvailability(appId: String) async {
        let canAuthenticate = authenticatePasskeyCredential != nil
        guard showPasskeySignIn, canAuthenticate else {
            passkeySignInAvailable = false
            return
        }
        let appPasskeyEnabled = await client.auth.isPasskeyEnabled(appId: appId)
        passkeySignInAvailable = PasskeySignIn.shouldShow(
            showParameter: showPasskeySignIn,
            canAuthenticateWithPasskey: canAuthenticate,
            appPasskeyEnabled: appPasskeyEnabled
        )
    }

    // MARK: - View navigation

    public func setView(_ nextView: AuthView) {
        if nextView != .passkeySetup {
            passkeySetupResponse = nil
        }
        if nextView == .login || nextView == .register {
            resetChallengeState()
        }
        view = nextView
    }

    public func toggleMode() {
        clearMessages()
        password = ""
        regPassword = ""
        regConfirmPassword = ""
        resetChallengeState()
        view = view == .login ? .register : .login
    }

    public func resolveTitle() -> String {
        resolveTitle(for: view)
    }

    /// Title for an explicitly supplied view. Components that render a view other
    /// than the model's own — the registration gate collapses `.register` to
    /// `.login` — must title the view they actually show.
    public func resolveTitle(for view: AuthView) -> String {
        if let title { return title }
        switch view {
        case .login: return "Sign In"
        case .register: return "Create Account"
        case .twoFactor: return "Two-Factor Authentication"
        case .passwordReset: return "Reset Password"
        case .forgotPassword: return "Forgot Password"
        case .disclaimers: return "Accept Disclaimers"
        case .twoFactorEnrollment: return "Set Up Two-Factor Authentication"
        case .passkeySetup: return "Add a Passkey"
        }
    }

    public var allowRegistration: Bool {
        guard let authConfig else { return true }
        return authConfig.allowOpenRegistration || authConfig.allowTokenRegistration
    }

    public var allowPasswordReset: Bool {
        authConfig?.allowPasswordReset ?? true
    }

    public var requiresLoginCaptcha: Bool {
        captchaUsable && captchaConfig?.requireForLogin == true
    }

    public var requiresRegistrationCaptcha: Bool {
        captchaUsable && captchaConfig?.requireForRegistration == true
    }

    private var captchaUsable: Bool {
        captchaConfig?.isEnabled == true && captchaConfig?.siteKey?.isEmpty == false
    }

    /// Tokens are single-use: drop the token after a submit attempt and bump
    /// the attempt counter so the widget re-issues a challenge.
    private func consumeCaptchaToken() {
        guard captchaToken != nil else { return }
        captchaToken = nil
        captchaAttempt += 1
    }

    // MARK: - Helpers

    public func clearMessages() {
        errorMessage = ""
        successMessage = ""
        passkeySignInUnfinished = false
    }

    private func resetChallengeState() {
        twoFactorSessionId = ""
        twoFactorCode = ""
        twoFactorMethods = []
        selectedTwoFactorMethod = ""
        showRecoveryInput = false
        recoveryCode = ""
        rememberDevice = false
        newPassword = ""
        confirmPassword = ""
        pendingAuth = nil
    }

    private func handleError(_ error: any Error) {
        let message = (error as? WildwoodError)?.message ?? error.localizedDescription
        errorMessage = showDetailedErrors ? message : "Authentication failed. Please try again."
        onAuthenticationError?(message)
    }

    // MARK: - Auth completion

    private func completeAuth(_ response: AuthenticationResponse) {
        client.session.login(response)
        succeedOrOfferPasskey(response)
    }

    // MARK: - Passkey setup after sign-up

    /// Sign-in is complete and unrestricted. A newly registered user may be offered a passkey first;
    /// the `.passkeySetup` view reports success itself (``finishPasskeySetup()``). The enabled check
    /// runs in ``passkeyDecision``; any failure reports success, so sign-in is never blocked.
    private func succeedOrOfferPasskey(_ response: AuthenticationResponse) {
        let mark = newSignupMark
        newSignupMark = nil

        // A completing sign-in for a different user (the new user walked away from a later step and
        // someone else signed in) is not the signup. A `let`, because the decision task captures it.
        let isNewSignup: Bool
        if let mark {
            isNewSignup = mark.userId == nil || response.userId.isEmpty || mark.userId == response.userId
        } else {
            isNewSignup = false
        }

        guard isNewSignup, offerPasskeySetupOnSignup, canCreatePasskey,
              let appId, !appId.isEmpty, !response.jwtToken.isEmpty
        else {
            onAuthenticationSuccess?(response)
            return
        }

        passkeyDecision = Task { [weak self] in
            guard let self else { return }
            let appPasskeyEnabled = await self.client.auth.isPasskeyEnabled(appId: appId)
            if PasskeySignupStep.shouldOffer(
                isNewSignup: isNewSignup,
                offerParameter: self.offerPasskeySetupOnSignup,
                canCreatePasskey: self.canCreatePasskey,
                appPasskeyEnabled: appPasskeyEnabled
            ) {
                self.passkeySetupResponse = response
                self.passkeyAdded = false
                self.view = .passkeySetup
            } else {
                self.onAuthenticationSuccess?(response)
            }
        }
    }

    /// Lets an async entry point return only once a pending passkey decision has settled.
    private func settlePasskeyDecision() async {
        guard let decision = passkeyDecision else { return }
        await decision.value
        passkeyDecision = nil
    }

    /// On the `.passkeySetup` view: a passkey was added, renamed or removed.
    public func handlePasskeySetupChanged() {
        passkeyAdded = true
    }

    /// On the `.passkeySetup` view: skip or continue. Leaves the step and reports
    /// `onAuthenticationSuccess` with the held sign-in response, once.
    public func finishPasskeySetup() {
        guard let response = passkeySetupResponse else { return }
        passkeySetupResponse = nil
        passkeyAdded = false
        setView(.login)
        onAuthenticationSuccess?(response)
    }

    /// Route an auth response through the 2FA / password-reset / disclaimers gates.
    public func processAuthResponse(_ response: AuthenticationResponse) {
        if response.requiresTwoFactor {
            pendingAuth = response
            twoFactorSessionId = response.twoFactorSessionId ?? ""
            twoFactorMethods = response.availableTwoFactorMethods ?? []
            selectedTwoFactorMethod = response.defaultTwoFactorMethod ?? ""
            view = .twoFactor
            return
        }

        if response.requiresPasswordReset {
            pendingAuth = response
            view = .passwordReset
            return
        }

        if response.requiresDisclaimerAcceptance, !(response.pendingDisclaimers ?? []).isEmpty {
            pendingAuth = response
            view = .disclaimers
            return
        }

        if Self.needsTwoFactorEnrollment(response) {
            beginTwoFactorEnrollment(response)
            return
        }

        completeAuth(response)
    }

    // MARK: - Required two-factor enrollment

    private static func needsTwoFactorEnrollment(_ response: AuthenticationResponse) -> Bool {
        response.requiresTwoFactorEnrollment || JWTDecoder.isTwoFactorEnrollmentPending(response.jwtToken)
    }

    /// Sign in with the restricted tokens (enrollment calls need them) and hold the user on
    /// two-factor setup. Success is reported only once enrollment lifts the restriction.
    private func beginTwoFactorEnrollment(_ response: AuthenticationResponse) {
        client.session.login(response)
        if let onTwoFactorEnrollmentRequired {
            // The host takes the flow from here and never returns it to this component, so a
            // pending new-signup mark must not linger into a later, unrelated sign-in.
            newSignupMark = nil
            onTwoFactorEnrollmentRequired(response)
            return
        }
        pendingAuth = response
        view = .twoFactorEnrollment
    }

    /// Call once the user has added a two-factor method: refreshes the session for unrestricted
    /// tokens and completes sign-in. When the server still reports enrollment pending, the user
    /// stays on setup with an explanation.
    public func handleTwoFactorEnrollmentCompleted() async {
        guard view == .twoFactorEnrollment, !isLoading else { return }
        clearMessages()
        isLoading = true
        defer { isLoading = false }

        guard await client.session.refreshAfterTwoFactorEnrollment() else {
            errorMessage = "Two-factor setup isn't complete yet. Add a verification method, then continue."
            return
        }
        let response = client.session.user ?? pendingAuth
        pendingAuth = nil
        view = .login
        if let response {
            // A new account may be offered a passkey now that the token is unrestricted.
            succeedOrOfferPasskey(response)
            await settlePasskeyDecision()
        }
    }

    /// Leave required setup: signs the restricted session out and returns to sign-in.
    public func cancelTwoFactorEnrollment() async {
        await client.auth.logout()
        client.session.logout()
        resetChallengeState()
        clearMessages()
        view = .login
    }

    // MARK: - Login / registration

    public func handleLogin() async {
        clearMessages()
        isLoading = true
        defer {
            isLoading = false
            consumeCaptchaToken()
        }
        do {
            let response = try await client.auth.login(
                LoginRequest(
                    username: username,
                    email: username,
                    password: password,
                    appId: appId,
                    rememberMe: rememberMe,
                    captchaResponse: captchaToken,
                    platform: platform,
                    deviceInfo: deviceInfo
                )
            )
            processAuthResponse(response)
            await settlePasskeyDecision()
        } catch {
            handleError(error)
        }
    }

    public func handleRegister() async {
        clearMessages()
        SignupFunnel.submit(client)
        guard regPassword == regConfirmPassword else {
            errorMessage = "Passwords do not match"
            SignupFunnel.error(client, category: "validation")
            return
        }
        isLoading = true
        defer {
            isLoading = false
            consumeCaptchaToken()
        }
        do {
            let response = try await client.auth.register(
                RegistrationRequest(
                    email: regEmail,
                    username: regUsername.isEmpty ? regEmail : regUsername,
                    firstName: regFirstName,
                    lastName: regLastName,
                    password: regPassword,
                    appId: appId ?? "",
                    platform: platform,
                    deviceInfo: deviceInfo,
                    captchaResponse: captchaToken
                )
            )
            // A new account: completing sign-in may offer the passkey step (after disclaimers and any
            // required two-factor enrollment). Only a registration that signed in counts.
            newSignupMark = response.jwtToken.isEmpty
                ? nil
                : NewSignupMark(userId: response.userId.isEmpty ? nil : response.userId)
            processAuthResponse(response)
            await settlePasskeyDecision()
        } catch {
            SignupFunnel.error(client, error)
            handleError(error)
        }
    }

    /// Sign in with a passkey: options from the server, the host's assertion ceremony, verify, then
    /// the same path as a password sign-in (two-factor, forced reset, disclaimers, required
    /// enrollment). A passkey sign-in is never a new signup, so it is never offered the passkey step.
    /// A cancelled ceremony (`CancellationError`) is no error: it sets ``passkeySignInUnfinished``.
    public func handlePasskeySignIn() async {
        clearMessages()
        guard let authenticatePasskeyCredential, let appId, !appId.isEmpty else { return }
        newSignupMark = nil
        isLoading = true
        defer { isLoading = false }
        do {
            let options = try await client.auth.getPasskeyAuthenticationOptions(appId: appId)
            let credential = try await authenticatePasskeyCredential(options)
            let response = try await client.auth.verifyPasskeyAuthentication(appId: appId, credential: credential)
            processAuthResponse(response)
            await settlePasskeyDecision()
        } catch is CancellationError {
            // Dismissed, or this device has no passkey yet: nothing failed, but say what to do next.
            passkeySignInUnfinished = true
        } catch {
            handleError(error)
        }
    }

    /// Complete an OAuth provider login with the token/code from the redirect.
    public func handleProviderLogin(providerName: String, providerToken: String) async {
        clearMessages()
        isLoading = true
        defer { isLoading = false }
        do {
            let response = try await client.auth.loginWithProvider(
                providerName: providerName,
                providerToken: providerToken,
                appId: appId ?? ""
            )
            processAuthResponse(response)
        } catch {
            handleError(error)
        }
    }

    /// Fetch the server-side OAuth authorization URL for a provider.
    public func providerAuthorizationUrl(providerName: String, state: String? = nil) async -> URL? {
        guard let appId else { return nil }
        guard let urlString = await client.auth.getProviderAuthorizationUrl(providerName: providerName, appId: appId, state: state) else {
            return nil
        }
        return URL(string: urlString)
    }

    // MARK: - Two-factor

    public func handleTwoFactorSubmit() async {
        clearMessages()
        isLoading = true
        defer { isLoading = false }
        let result = await client.auth.verifyTwoFactorCode(
            TwoFactorVerifyRequest(
                sessionId: twoFactorSessionId,
                code: twoFactorCode,
                providerType: selectedTwoFactorMethod,
                rememberDevice: rememberDevice,
                deviceFingerprint: deviceInfo,
                deviceName: deviceName
            )
        )
        if result.success, let authResponse = result.authResponse {
            processAuthResponse(authResponse)
        } else {
            errorMessage = result.errorMessage ?? "Verification failed"
        }
    }

    public func handleRecoverySubmit() async {
        clearMessages()
        isLoading = true
        defer { isLoading = false }
        let result = await client.auth.verifyTwoFactorRecoveryCode(
            sessionId: twoFactorSessionId,
            recoveryCode: recoveryCode,
            ipAddress: ""
        )
        if result.success, let authResponse = result.authResponse {
            processAuthResponse(authResponse)
        } else {
            errorMessage = result.errorMessage ?? "Recovery code verification failed"
        }
    }

    public func handleResendCode() async {
        clearMessages()
        isLoading = true
        defer { isLoading = false }
        let result = await client.auth.sendTwoFactorCode(sessionId: twoFactorSessionId)
        if result.success {
            successMessage = "Code sent to \(result.maskedDestination ?? "your device")"
        } else {
            errorMessage = result.errorMessage ?? "Failed to resend code"
        }
    }

    // MARK: - Password reset (forced after login)

    public func handlePasswordReset() async {
        clearMessages()
        guard newPassword == confirmPassword else {
            errorMessage = "Passwords do not match"
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            try await client.auth.resetPassword(
                newPassword: newPassword,
                confirmPassword: confirmPassword,
                appId: appId ?? ""
            )
            successMessage = "Password updated successfully"

            if let pendingAuth {
                let response = try await client.auth.login(
                    LoginRequest(
                        username: pendingAuth.email,
                        email: pendingAuth.email,
                        password: newPassword,
                        appId: appId,
                        platform: platform,
                        deviceInfo: deviceInfo
                    )
                )
                processAuthResponse(response)
            }
        } catch {
            handleError(error)
        }
    }

    // MARK: - Forgot password

    public func handleForgotPasswordSubmit() async {
        clearMessages()
        isLoading = true
        defer { isLoading = false }
        do {
            try await client.auth.requestPasswordReset(email: forgotEmail, appId: appId ?? "")
            successMessage = "If an account exists with that email, a temporary password has been sent."
        } catch {
            handleError(error)
        }
    }

    // MARK: - Disclaimers

    public func handleAcceptDisclaimers() async {
        guard let pendingAuth, let pendingDisclaimers = pendingAuth.pendingDisclaimers else { return }
        clearMessages()
        isLoading = true
        defer { isLoading = false }
        do {
            // Store the JWT first so the acceptance call is authenticated — the
            // API returns tokens alongside pending disclaimers.
            client.session.login(pendingAuth)

            _ = try await client.disclaimer.acceptAllDisclaimers(
                pendingDisclaimers.map {
                    DisclaimerAcceptanceInput(disclaimerId: $0.disclaimerId, versionId: $0.versionId)
                },
                appId: appId
            )

            // Disclaimer acceptance is allowed on a restricted session; setup comes next.
            if Self.needsTwoFactorEnrollment(pendingAuth) {
                beginTwoFactorEnrollment(pendingAuth)
                return
            }

            succeedOrOfferPasskey(pendingAuth)
            await settlePasskeyDecision()
        } catch {
            handleError(error)
        }
    }
}

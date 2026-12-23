#if os(iOS)
// Complete login/register UI with social providers, 2FA challenge, forced
// password reset, forgot password, disclaimer acceptance, and required two-factor
// enrollment (the app requires 2FA and the user has none), and the optional passkey a newly
// registered user is offered before sign-in completes — parity with AuthenticationComponent in
// the React Native package and (passkey step) .NET / React.

import SwiftUI
import AuthenticationServices
import WildwoodCore

public struct AuthenticationComponent: View {
    @Environment(\.wildwoodClient) private var client
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    private let appId: String?
    private let title: String?
    private let showDetailedErrors: Bool
    /// Custom URL scheme the backend OAuth flow redirects to (R3: requires
    /// backend support; provider buttons degrade gracefully without it).
    private let oauthCallbackScheme: String
    /// Two-way override of the server's registration gate: `false` hides sign-up
    /// even when the configuration allows it, `true` shows it even when the
    /// configuration denies it, `nil` leaves the configuration in charge.
    private let allowRegistration: Bool?
    private let onAuthenticationSuccess: ((AuthenticationResponse) -> Void)?
    private let onAuthenticationError: ((String) -> Void)?
    /// Host-owned sign-up action for the login footer, still gated by the
    /// resolved registration access. Without it the button opens this
    /// component's own register view.
    private let onRegisterClick: (() -> Void)?
    /// The app requires two-factor and this user has none: the host takes over instead of the
    /// built-in enrollment view. See `WildwoodAuthModel`.
    private let onTwoFactorEnrollmentRequired: ((AuthenticationResponse) -> Void)?
    /// Offer a newly registered user a passkey before sign-in completes. Only offered when
    /// `createPasskeyCredential` is supplied and passkeys are enabled for the app; the user can
    /// always skip. Same contract as .NET's `OfferPasskeySetupOnSignup`.
    private let offerPasskeySetupOnSignup: Bool
    /// The platform passkey creation ceremony (an `ASAuthorizationController` registration the host
    /// runs), passed to the embedded `PasskeyManagementView`. Without one the step is never offered.
    private let createPasskeyCredential: PasskeyCredentialCreator?
    /// Show "Sign in with Passkey" on the login view. Only shown when
    /// `authenticatePasskeyCredential` is supplied and passkeys are enabled for the app.
    private let showPasskeySignIn: Bool
    /// The platform passkey assertion ceremony (an `ASAuthorizationController` assertion the host
    /// runs). Throw `CancellationError` when the user cancels. Without one the button never shows.
    private let authenticatePasskeyCredential: PasskeyCredentialAuthenticator?

    @State private var model: WildwoodAuthModel?

    public init(
        appId: String? = nil,
        title: String? = nil,
        showDetailedErrors: Bool = true,
        oauthCallbackScheme: String = "wildwoodcomponents",
        allowRegistration: Bool? = nil,
        onAuthenticationSuccess: ((AuthenticationResponse) -> Void)? = nil,
        onAuthenticationError: ((String) -> Void)? = nil,
        onRegisterClick: (() -> Void)? = nil,
        onTwoFactorEnrollmentRequired: ((AuthenticationResponse) -> Void)? = nil,
        offerPasskeySetupOnSignup: Bool = true,
        createPasskeyCredential: PasskeyCredentialCreator? = nil,
        showPasskeySignIn: Bool = true,
        authenticatePasskeyCredential: PasskeyCredentialAuthenticator? = nil
    ) {
        self.offerPasskeySetupOnSignup = offerPasskeySetupOnSignup
        self.createPasskeyCredential = createPasskeyCredential
        self.showPasskeySignIn = showPasskeySignIn
        self.authenticatePasskeyCredential = authenticatePasskeyCredential
        self.appId = appId
        self.title = title
        self.showDetailedErrors = showDetailedErrors
        self.oauthCallbackScheme = oauthCallbackScheme
        self.allowRegistration = allowRegistration
        self.onAuthenticationSuccess = onAuthenticationSuccess
        self.onAuthenticationError = onAuthenticationError
        self.onRegisterClick = onRegisterClick
        self.onTwoFactorEnrollmentRequired = onTwoFactorEnrollmentRequired
    }

    public var body: some View {
        Group {
            if let model {
                AuthFlowView(
                    model: model,
                    oauthCallbackScheme: oauthCallbackScheme,
                    allowRegistration: allowRegistration,
                    onRegisterClick: onRegisterClick,
                    createPasskeyCredential: createPasskeyCredential
                )
            } else {
                LoadingSpinnerView()
            }
        }
        .task {
            guard model == nil, let client = requireClient(client, component: "AuthenticationComponent") else { return }
            let created = WildwoodAuthModel(
                client: client,
                appId: appId,
                title: title,
                showDetailedErrors: showDetailedErrors,
                onAuthenticationSuccess: onAuthenticationSuccess,
                onAuthenticationError: onAuthenticationError,
                onTwoFactorEnrollmentRequired: onTwoFactorEnrollmentRequired,
                offerPasskeySetupOnSignup: offerPasskeySetupOnSignup,
                canCreatePasskey: createPasskeyCredential != nil,
                showPasskeySignIn: showPasskeySignIn,
                authenticatePasskeyCredential: authenticatePasskeyCredential
            )
            model = created
            await created.loadConfiguration()
        }
    }
}

private struct AuthFlowView: View {
    @Bindable var model: WildwoodAuthModel
    let oauthCallbackScheme: String
    let allowRegistration: Bool?
    let onRegisterClick: (() -> Void)?
    let createPasskeyCredential: PasskeyCredentialCreator?
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Environment(\.wildwoodClient) private var client
    /// Campaign Attribution funnel: signup_start goes out once, on the first edit.
    @State private var registerFunnelStarted = false

    /// The component override applied over the model's configuration gate. Read
    /// during render so the register view collapses without a state write.
    private var registrationAccess: RegistrationAccess {
        RegistrationAccess.resolve(
            allowRegistrationProp: allowRegistration,
            configAllowsRegistration: model.allowRegistration,
            view: model.view
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(model.resolveTitle(for: registrationAccess.view))
                .font(.title2.weight(.bold))

            if !model.errorMessage.isEmpty {
                ErrorBannerView(message: model.errorMessage) { model.errorMessage = "" }
            }
            if !model.successMessage.isEmpty {
                Label(model.successMessage, systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
            }

            switch registrationAccess.view {
            case .login: loginView
            case .register: registerView
            case .twoFactor: twoFactorView
            case .passwordReset: passwordResetView
            case .forgotPassword: forgotPasswordView
            case .disclaimers: disclaimersView
            case .twoFactorEnrollment: twoFactorEnrollmentView
            case .passkeySetup: passkeySetupView
            }
        }
    }

    // MARK: - Login

    @ViewBuilder private var loginView: some View {
        VStack(spacing: 12) {
            TextField("Username or email", text: $model.username)
                .textFieldStyle(.roundedBorder)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            WildwoodSecureField("Password", text: $model.password)

            Toggle("Remember me", isOn: $model.rememberMe)
                .font(.subheadline)

            if model.requiresLoginCaptcha {
                captchaSection
            }

            Button {
                Task { await model.handleLogin() }
            } label: {
                if model.isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Text("Sign In").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(
                model.isLoading || model.username.isEmpty || model.password.isEmpty
                    || (model.requiresLoginCaptcha && model.captchaToken == nil)
            )

            if model.passkeySignInAvailable || !model.providers.isEmpty {
                providerButtons
            }

            HStack {
                if registrationAccess.showRegistration {
                    // onRegisterClick hands sign-up to the host app; without it the
                    // button falls back to this component's own register view.
                    Button("Create account") {
                        if let onRegisterClick { onRegisterClick() } else { model.toggleMode() }
                    }
                    .font(.footnote)
                }
                Spacer()
                if model.allowPasswordReset {
                    Button("Forgot password?") { model.setView(.forgotPassword) }
                        .font(.footnote)
                }
            }
        }
    }

    @ViewBuilder private var providerButtons: some View {
        VStack(spacing: 8) {
            HStack {
                VStack { Divider() }
                Text("or continue with").font(.caption).foregroundStyle(.secondary)
                VStack { Divider() }
            }
            // Passkey first, as .NET and React render it. The ceremony is the host's (injected).
            if model.passkeySignInAvailable {
                Button {
                    Task { await model.handlePasskeySignIn() }
                } label: {
                    Label("Sign in with Passkey", systemImage: "person.badge.key")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(model.isLoading)
                .accessibilityIdentifier("passkey-sign-in")

                if model.passkeySignInUnfinished {
                    Text(PasskeySignIn.unfinishedNote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("passkey-note:unfinished")
                }
            }
            ForEach(model.providers) { provider in
                Button {
                    Task { await signIn(with: provider) }
                } label: {
                    // buttonText is an operator-configured full label; the bare
                    // displayName stays the mobile fallback (matches react-native).
                    Text(providerButtonLabel(for: provider))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(model.isLoading)
            }
        }
    }

    private func providerButtonLabel(for provider: AuthProvider) -> String {
        if let buttonText = provider.buttonText,
           !buttonText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return buttonText
        }
        return provider.displayName
    }

    private func signIn(with provider: AuthProvider) async {
        guard let authUrl = await model.providerAuthorizationUrl(
            providerName: provider.name,
            state: "native=\(oauthCallbackScheme)"
        ) else {
            model.errorMessage = "Could not start \(provider.displayName) sign-in."
            return
        }
        do {
            // BACKEND DEPENDENCY (plan item R3): the server's OAuth callback
            // currently completes via window.postMessage for web popups. For
            // this session to complete natively, the backend must support
            // redirecting the callback to `<oauthCallbackScheme>://…` with the
            // provider token/code in the query (the `state` value below carries
            // the requested scheme as a hint). Until then the browser sheet
            // stays open on the callback page and the user has to cancel.
            let callbackURL = try await webAuthenticationSession.authenticate(
                using: authUrl,
                callbackURLScheme: oauthCallbackScheme
            )
            guard let token = Self.extractProviderToken(from: callbackURL) else {
                model.errorMessage = "Sign-in did not return a credential."
                return
            }
            await model.handleProviderLogin(providerName: provider.name, providerToken: token)
        } catch {
            // User cancelled or the session failed; cancellation is not an error.
            if (error as? ASWebAuthenticationSessionError)?.code != .canceledLogin {
                model.errorMessage = "Sign-in failed: \(error.localizedDescription)"
            }
        }
    }

    /// CAPTCHA challenge host. Invisible providers (reCAPTCHA v3) run in a
    /// zero-height web view and post the token automatically; checkbox-style
    /// providers (hCaptcha, Turnstile) get visible space. The `.id` ties the
    /// widget to the attempt counter so a consumed token re-issues a challenge.
    @ViewBuilder private var captchaSection: some View {
        if let config = model.captchaConfig {
            let isInvisible = !["hcaptcha", "turnstile"].contains(config.providerType.lowercased())
            VStack(alignment: .leading, spacing: 4) {
                CaptchaWebView(configuration: config) { token in
                    model.captchaToken = token
                }
                .frame(height: isInvisible ? 1 : 90)
                .opacity(isInvisible ? 0 : 1)
                .id(model.captchaAttempt)

                if model.captchaToken != nil {
                    Label("Verification complete", systemImage: "checkmark.shield")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else if !isInvisible {
                    Text("Complete the verification above to continue.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Label("Verifying…", systemImage: "shield")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    static func extractProviderToken(from url: URL) -> String? {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let candidates = ["providerToken", "provider_token", "token", "access_token", "code"]
        for name in candidates {
            if let value = components?.queryItems?.first(where: { $0.name == name })?.value, !value.isEmpty {
                return value
            }
        }
        return nil
    }

    // MARK: - Register

    @ViewBuilder private var registerView: some View {
        VStack(spacing: 12) {
            TextField("First name", text: $model.regFirstName)
                .textFieldStyle(.roundedBorder)
                .textContentType(.givenName)
            TextField("Last name", text: $model.regLastName)
                .textFieldStyle(.roundedBorder)
                .textContentType(.familyName)
            TextField("Email", text: $model.regEmail)
                .textFieldStyle(.roundedBorder)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("Username (optional)", text: $model.regUsername)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            WildwoodSecureField("Password", text: $model.regPassword, contentType: .newPassword)
            WildwoodSecureField("Confirm password", text: $model.regConfirmPassword, contentType: .newPassword)

            if let config = model.authConfig {
                Text(AuthService.getPasswordRequirementsText(config: config))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if model.requiresRegistrationCaptcha {
                captchaSection
            }

            Button {
                Task { await model.handleRegister() }
            } label: {
                if model.isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Text("Create Account").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(
                model.isLoading || model.regEmail.isEmpty || model.regPassword.isEmpty
                    || (model.requiresRegistrationCaptcha && model.captchaToken == nil)
            )

            Button("Already have an account? Sign in") { model.toggleMode() }
                .font(.footnote)
        }
        // Campaign Attribution funnel: signup_view when the register view shows, signup_start on the
        // first edit (repeats are dropped by the one-shot rule in WildwoodCore).
        .onAppear { SignupFunnel.view(client) }
        .onChange(of: [
            model.regFirstName, model.regLastName, model.regEmail,
            model.regUsername, model.regPassword, model.regConfirmPassword,
        ]) {
            guard !registerFunnelStarted else { return }
            registerFunnelStarted = true
            SignupFunnel.start(client)
        }
    }

    // MARK: - Two-factor challenge

    @ViewBuilder private var twoFactorView: some View {
        VStack(spacing: 12) {
            if model.twoFactorMethods.count > 1 {
                Picker("Method", selection: $model.selectedTwoFactorMethod) {
                    ForEach(model.twoFactorMethods, id: \.providerType) { method in
                        Text(method.name).tag(method.providerType)
                    }
                }
                .pickerStyle(.segmented)
            }

            if model.showRecoveryInput {
                TextField("Recovery code", text: $model.recoveryCode)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    Task { await model.handleRecoverySubmit() }
                } label: {
                    Text("Use Recovery Code").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isLoading || model.recoveryCode.isEmpty)
                Button("Back to verification code") { model.showRecoveryInput = false }
                    .font(.footnote)
            } else {
                TextField("Verification code", text: $model.twoFactorCode)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)

                Toggle("Remember this device", isOn: $model.rememberDevice)
                    .font(.subheadline)

                Button {
                    Task { await model.handleTwoFactorSubmit() }
                } label: {
                    if model.isLoading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("Verify").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isLoading || model.twoFactorCode.isEmpty)

                HStack {
                    Button("Resend code") {
                        Task { await model.handleResendCode() }
                    }
                    .font(.footnote)
                    Spacer()
                    Button("Use a recovery code") { model.showRecoveryInput = true }
                        .font(.footnote)
                }
            }

            Button("Cancel") { model.setView(.login) }
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Forced password reset

    @ViewBuilder private var passwordResetView: some View {
        VStack(spacing: 12) {
            Text("Your password must be updated before continuing.")
                .font(.callout)
                .foregroundStyle(.secondary)
            WildwoodSecureField("New password", text: $model.newPassword, contentType: .newPassword)
            WildwoodSecureField("Confirm new password", text: $model.confirmPassword, contentType: .newPassword)
            Button {
                Task { await model.handlePasswordReset() }
            } label: {
                if model.isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Text("Update Password").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isLoading || model.newPassword.isEmpty)
        }
    }

    // MARK: - Forgot password

    @ViewBuilder private var forgotPasswordView: some View {
        VStack(spacing: 12) {
            TextField("Email", text: $model.forgotEmail)
                .textFieldStyle(.roundedBorder)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button {
                Task { await model.handleForgotPasswordSubmit() }
            } label: {
                if model.isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Text("Send Reset Email").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isLoading || model.forgotEmail.isEmpty)
            Button("Back to sign in") { model.setView(.login) }
                .font(.footnote)
        }
    }

    // MARK: - Disclaimers gate

    @ViewBuilder private var disclaimersView: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(model.pendingAuth?.pendingDisclaimers ?? []) { disclaimer in
                VStack(alignment: .leading, spacing: 6) {
                    Text(disclaimer.title).font(.headline)
                    ScrollView {
                        Text(disclaimer.content)
                            .font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 160)
                }
                .padding()
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
            }
            Button {
                Task { await model.handleAcceptDisclaimers() }
            } label: {
                if model.isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Text("Accept and Continue").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isLoading)
        }
    }

    // MARK: - Required two-factor enrollment

    /// The app requires two-factor authentication and this user has none. The session is signed
    /// in with restricted tokens, which the enrollment calls below accept; sign-in completes once
    /// a method is enabled and the refreshed token no longer carries the restriction.
    @ViewBuilder private var twoFactorEnrollmentView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(
                "This app requires two-factor authentication. Add a verification method to finish signing in.",
                systemImage: "lock.shield"
            )
            .font(.callout)

            TwoFactorSettingsComponent { status in
                // Fires after each load, including the one that follows a completed enrollment.
                if status.isEnabled {
                    Task { await model.handleTwoFactorEnrollmentCompleted() }
                }
            }

            Button {
                Task { await model.handleTwoFactorEnrollmentCompleted() }
            } label: {
                if model.isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Text("Continue").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isLoading)

            Button("Sign out", role: .cancel) {
                Task { await model.cancelTwoFactorEnrollment() }
            }
            .frame(maxWidth: .infinity)
            .disabled(model.isLoading)
        }
    }

    // MARK: - Passkey setup after sign-up

    /// The optional passkey a newly registered user is offered before sign-in completes (.NET
    /// `OfferPasskeySetupOnSignup`). Skip or Continue reports success with the held sign-in.
    @ViewBuilder private var passkeySetupView: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Label("Sign in faster next time", systemImage: "person.badge.key")
                    .font(.headline)
                Text(
                    "Add a passkey to sign in with your fingerprint, face or device PIN instead of a password. You can also do this later."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            PasskeyManagementView(
                appId: model.appId,
                createCredential: createPasskeyCredential,
                onPasskeysChanged: { model.handlePasskeySetupChanged() }
            )

            if model.passkeyAdded {
                Button {
                    model.finishPasskeySetup()
                } label: {
                    Text("Continue").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("passkey-onboarding-continue")
            } else {
                Button {
                    model.finishPasskeySetup()
                } label: {
                    Text("Skip for now").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("passkey-onboarding-skip")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("passkey-onboarding")
    }
}
#endif

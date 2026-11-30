// "Sign in with Passkey" on the login view: port of JS shouldShowPasskeySignIn / handlePasskeySignIn
// (@wildwood/react-shared), the counterpart of .NET Blazor's HandlePasskeyLogin.

import Foundation
import Testing
import WildwoodCore
@testable import WildwoodSwiftUI

struct PasskeySignInRuleTests {
    @Test func showsTheButtonWhenEveryConditionHolds() {
        #expect(PasskeySignIn.shouldShow(showParameter: true, canAuthenticateWithPasskey: true, appPasskeyEnabled: true))
    }

    @Test func hidesTheButtonWhenAnyConditionFails() {
        let cases: [(Bool, Bool, Bool)] = [
            (false, true, true),  // the host turned it off
            (true, false, true),  // no assertion ceremony
            (true, true, false),  // passkeys disabled for the app
        ]
        for c in cases {
            #expect(!PasskeySignIn.shouldShow(showParameter: c.0, canAuthenticateWithPasskey: c.1, appPasskeyEnabled: c.2))
        }
    }

    @Test func recognisesThePasskeyProviderCaseInsensitively() {
        let passkey = AuthProvider(name: "passkey", displayName: "Passkey", icon: "", isEnabled: true)
        let google = AuthProvider(name: "Google", displayName: "Google", icon: "", isEnabled: true)
        #expect(PasskeySignIn.isPasskeyProvider(passkey))
        #expect(!PasskeySignIn.isPasskeyProvider(google))
    }
}

@MainActor
final class PasskeyCeremonyRecorder {
    var optionsSeen: [Data] = []
    var errors: [String] = []
}

@MainActor
struct PasskeySignInFlowTests {
    private static let signedIn = #"{"userId":"u1","email":"pat@example.com","jwtToken":"jwt","refreshToken":"r1"}"#
    private static let options = #"{"challenge":"c1","sessionId":"s1"}"#
    private static let assertion = PasskeyAssertionCredential(
        id: "cred-1",
        rawId: "cred-1",
        response: PasskeyAssertionResponse(clientDataJSON: "e30", authenticatorData: "AA", signature: "AA")
    )

    private func makeModel(
        backend: TestBackend,
        recorder: SuccessRecorder,
        ceremony: PasskeyCeremonyRecorder,
        showPasskeySignIn: Bool = true,
        withCeremony: Bool = true,
        ceremonyError: (any Error)? = nil
    ) -> WildwoodAuthModel {
        let client = WildwoodClient(
            config: WildwoodConfig(baseUrl: backend.baseUrl, appId: "app-1", enableRetry: false, storage: .memory),
            urlSession: backend.makeSession()
        )
        let authenticate: PasskeyCredentialAuthenticator = { options in
            ceremony.optionsSeen.append(options)
            if let ceremonyError { throw ceremonyError }
            return Self.assertion
        }
        return WildwoodAuthModel(
            client: client,
            appId: "app-1",
            onAuthenticationSuccess: { recorder.responses.append($0) },
            onAuthenticationError: { ceremony.errors.append($0) },
            showPasskeySignIn: showPasskeySignIn,
            authenticatePasskeyCredential: withCeremony ? authenticate : nil
        )
    }

    private func enabledChecks(_ backend: TestBackend) -> Int {
        backend.requests().filter { $0.path == "/api/webauthn/enabled/app-1" }.count
    }

    private func verifyCalls(_ backend: TestBackend) -> Int {
        backend.requests().filter { $0.path == "/api/webauthn/authenticate" }.count
    }

    private func stubProviders(_ backend: TestBackend) {
        backend.stub("GET", "/api/AppComponentConfigurations/app-1/auth-providers", TestStubResponse(json: """
        {"authProviders":[
          {"id":"p1","providerName":"Google","displayName":"Google","icon":"g","isEnabled":true},
          {"id":"p2","providerName":"Passkey","displayName":"Passkey","icon":"","isEnabled":true}
        ]}
        """))
    }

    private func stubSignIn(_ backend: TestBackend, verify: TestStubResponse = TestStubResponse(json: PasskeySignInFlowTests.signedIn)) {
        backend.stub("POST", "/api/webauthn/authenticate/options", TestStubResponse(json: Self.options))
        backend.stub("POST", "/api/webauthn/authenticate", verify)
    }

    // MARK: - Availability

    @Test func isAvailableWithACeremonyWhenTheServerEnablesPasskeys() async {
        let backend = TestBackend()
        let model = makeModel(backend: backend, recorder: SuccessRecorder(), ceremony: PasskeyCeremonyRecorder())
        stubProviders(backend)
        backend.stub("GET", "/api/webauthn/enabled/app-1", TestStubResponse(json: "true"))

        await model.loadConfiguration()

        #expect(model.passkeySignInAvailable)
        #expect(enabledChecks(backend) == 1)
        // The Passkey provider is the button, never a social sign-in.
        #expect(model.providers.map(\.name) == ["Google"])
    }

    @Test func isUnavailableWithoutACeremonyOrWhenTheHostTurnsItOff() async {
        for (show, withCeremony) in [(true, false), (false, true)] {
            let backend = TestBackend()
            let model = makeModel(
                backend: backend,
                recorder: SuccessRecorder(),
                ceremony: PasskeyCeremonyRecorder(),
                showPasskeySignIn: show,
                withCeremony: withCeremony
            )
            backend.stub("GET", "/api/webauthn/enabled/app-1", TestStubResponse(json: "true"))

            await model.loadConfiguration()

            #expect(!model.passkeySignInAvailable)
            #expect(enabledChecks(backend) == 0)
        }
    }

    @Test func isUnavailableWhenPasskeysAreDisabledOrTheCheckFails() async {
        for enabledStub in [TestStubResponse(json: "false"), TestStubResponse(statusCode: 500, json: "{}")] {
            let backend = TestBackend()
            let model = makeModel(backend: backend, recorder: SuccessRecorder(), ceremony: PasskeyCeremonyRecorder())
            backend.stub("GET", "/api/webauthn/enabled/app-1", enabledStub)

            await model.loadConfiguration()

            #expect(!model.passkeySignInAvailable)
        }
    }

    // MARK: - Sign-in

    @Test func signsInThroughOptionsCeremonyAndVerify() async {
        let backend = TestBackend()
        let recorder = SuccessRecorder()
        let ceremony = PasskeyCeremonyRecorder()
        let model = makeModel(backend: backend, recorder: recorder, ceremony: ceremony)
        stubSignIn(backend)

        await model.handlePasskeySignIn()

        #expect(ceremony.optionsSeen.count == 1)
        #expect(String(data: ceremony.optionsSeen[0], encoding: .utf8)?.contains("c1") == true)
        #expect(verifyCalls(backend) == 1)
        #expect(recorder.responses.count == 1)
        #expect(recorder.responses.first?.userId == "u1")
        #expect(model.view == .login)
        #expect(!model.isLoading)
        #expect(model.errorMessage.isEmpty)
    }

    @Test func neverOffersThePostSignUpPasskeyStep() async {
        // An existing account signing in with a passkey: success straight away, no step, and no
        // enabled check for the sign-up offer, even with a creation ceremony available.
        let backend = TestBackend()
        let recorder = SuccessRecorder()
        let ceremony = PasskeyCeremonyRecorder()
        let client = WildwoodClient(
            config: WildwoodConfig(baseUrl: backend.baseUrl, appId: "app-1", enableRetry: false, storage: .memory),
            urlSession: backend.makeSession()
        )
        let model = WildwoodAuthModel(
            client: client,
            appId: "app-1",
            onAuthenticationSuccess: { recorder.responses.append($0) },
            canCreatePasskey: true,
            authenticatePasskeyCredential: { options in
                ceremony.optionsSeen.append(options)
                return Self.assertion
            }
        )
        stubSignIn(backend)
        backend.stub("GET", "/api/webauthn/enabled/app-1", TestStubResponse(json: "true"))

        await model.handlePasskeySignIn()

        #expect(recorder.responses.count == 1)
        #expect(model.view != .passkeySetup)
        #expect(enabledChecks(backend) == 0)
    }

    @Test func sendsATwoFactorChallengeToTheTwoFactorView() async {
        let backend = TestBackend()
        let recorder = SuccessRecorder()
        let model = makeModel(backend: backend, recorder: recorder, ceremony: PasskeyCeremonyRecorder())
        stubSignIn(backend, verify: TestStubResponse(json: #"{"userId":"u1","jwtToken":"","requiresTwoFactor":true,"twoFactorSessionId":"tfa-1"}"#))

        await model.handlePasskeySignIn()

        #expect(model.view == .twoFactor)
        #expect(model.twoFactorSessionId == "tfa-1")
        #expect(recorder.responses.isEmpty)
    }

    @Test func saysNothingWhenTheUserCancels() async {
        let backend = TestBackend()
        let recorder = SuccessRecorder()
        let ceremony = PasskeyCeremonyRecorder()
        let model = makeModel(backend: backend, recorder: recorder, ceremony: ceremony, ceremonyError: CancellationError())
        stubSignIn(backend)

        await model.handlePasskeySignIn()

        #expect(model.errorMessage.isEmpty)
        #expect(ceremony.errors.isEmpty)
        #expect(recorder.responses.isEmpty)
        #expect(verifyCalls(backend) == 0)
        #expect(!model.isLoading)
    }

    @Test func reportsAFailedVerification() async {
        let backend = TestBackend()
        let recorder = SuccessRecorder()
        let ceremony = PasskeyCeremonyRecorder()
        let model = makeModel(backend: backend, recorder: recorder, ceremony: ceremony)
        stubSignIn(backend, verify: TestStubResponse(statusCode: 400, json: #"{"message":"Passkey not recognised"}"#))

        await model.handlePasskeySignIn()

        #expect(!model.errorMessage.isEmpty)
        #expect(ceremony.errors.count == 1)
        #expect(recorder.responses.isEmpty)
        #expect(!model.isLoading)
    }

    @Test func doesNothingWithoutACeremony() async {
        let backend = TestBackend()
        let model = makeModel(backend: backend, recorder: SuccessRecorder(), ceremony: PasskeyCeremonyRecorder(), withCeremony: false)
        stubSignIn(backend)

        await model.handlePasskeySignIn()

        #expect(backend.requests().filter { $0.path == "/api/webauthn/authenticate/options" }.isEmpty)
    }
}

// The optional passkey step a newly registered user sees before onAuthenticationSuccess — port of
// .NET PasskeySignupStep / AuthenticationComponent.PasskeyOnboarding (WildwoodComponents.Net #37)
// and JS shouldOfferPasskeySetup / useAuthenticationLogic.

import Foundation
import Testing
import WildwoodCore
@testable import WildwoodSwiftUI

struct PasskeySignupStepRuleTests {
    @Test func offersTheStepWhenEveryConditionHolds() {
        #expect(PasskeySignupStep.shouldOffer(isNewSignup: true, offerParameter: true, canCreatePasskey: true, appPasskeyEnabled: true))
    }

    @Test func skipsTheStepWhenAnyConditionFails() {
        let cases: [(Bool, Bool, Bool, Bool)] = [
            (false, true, true, true),   // an existing user signing in
            (true, false, true, true),   // host opted out
            (true, true, false, true),   // no creation ceremony
            (true, true, true, false),   // passkeys disabled for the app
            (false, false, false, false),
        ]
        for c in cases {
            #expect(!PasskeySignupStep.shouldOffer(isNewSignup: c.0, offerParameter: c.1, canCreatePasskey: c.2, appPasskeyEnabled: c.3))
        }
    }
}

@MainActor
final class SuccessRecorder {
    var responses: [AuthenticationResponse] = []
}

@MainActor
struct PasskeySignupFlowTests {
    private static let signedIn = #"{"userId":"u1","email":"nia@example.com","jwtToken":"jwt","refreshToken":"r1"}"#

    private func makeModel(
        backend: TestBackend,
        recorder: SuccessRecorder,
        offer: Bool = true,
        canCreatePasskey: Bool = true,
        onTwoFactorEnrollmentRequired: ((AuthenticationResponse) -> Void)? = nil
    ) -> (WildwoodAuthModel, WildwoodClient) {
        let client = WildwoodClient(
            config: WildwoodConfig(baseUrl: backend.baseUrl, appId: "app-1", enableRetry: false, storage: .memory),
            urlSession: backend.makeSession()
        )
        let model = WildwoodAuthModel(
            client: client,
            appId: "app-1",
            onAuthenticationSuccess: { recorder.responses.append($0) },
            onTwoFactorEnrollmentRequired: onTwoFactorEnrollmentRequired,
            offerPasskeySetupOnSignup: offer,
            canCreatePasskey: canCreatePasskey
        )
        return (model, client)
    }

    private func register(_ model: WildwoodAuthModel) async {
        model.regEmail = "nia@example.com"
        model.regPassword = "password1"
        model.regConfirmPassword = "password1"
        await model.handleRegister()
    }

    private func enabledChecks(_ backend: TestBackend) -> Int {
        backend.requests().filter { $0.path == "/api/webauthn/enabled/app-1" }.count
    }

    @Test func holdsANewSignupOnThePasskeyStepAndReportsSuccessOnce() async {
        let backend = TestBackend()
        let recorder = SuccessRecorder()
        let (model, _) = makeModel(backend: backend, recorder: recorder)
        backend.stub("POST", "/api/auth/register", TestStubResponse(json: Self.signedIn))
        backend.stub("GET", "/api/webauthn/enabled/app-1", TestStubResponse(json: "true"))

        await register(model)

        #expect(model.view == .passkeySetup)
        #expect(model.resolveTitle() == "Add a Passkey")
        #expect(recorder.responses.isEmpty)

        #expect(!model.passkeyAdded)
        model.handlePasskeySetupChanged()
        #expect(model.passkeyAdded)

        model.finishPasskeySetup()
        model.finishPasskeySetup()

        #expect(recorder.responses.count == 1)
        #expect(recorder.responses.first?.userId == "u1")
        #expect(model.view == .login)
        #expect(!model.passkeyAdded)
    }

    @Test func neverOffersTheStepToAnExistingUserSigningIn() async {
        let backend = TestBackend()
        let recorder = SuccessRecorder()
        let (model, _) = makeModel(backend: backend, recorder: recorder)
        backend.stub("POST", "/api/auth/login", TestStubResponse(json: Self.signedIn))
        backend.stub("GET", "/api/webauthn/enabled/app-1", TestStubResponse(json: "true"))
        model.username = "nia@example.com"
        model.password = "password1"

        await model.handleLogin()

        #expect(recorder.responses.count == 1)
        #expect(model.view == .login)
        #expect(enabledChecks(backend) == 0)
    }

    @Test func reportsSuccessStraightAfterRegistrationWhenOptedOutOrNoCeremony() async {
        // (offer, canCreatePasskey): the host opted out; no creation ceremony was injected.
        for (offer, canCreate) in [(false, true), (true, false)] {
            let backend = TestBackend()
            let recorder = SuccessRecorder()
            let (model, _) = makeModel(backend: backend, recorder: recorder, offer: offer, canCreatePasskey: canCreate)
            backend.stub("POST", "/api/auth/register", TestStubResponse(json: Self.signedIn))
            backend.stub("GET", "/api/webauthn/enabled/app-1", TestStubResponse(json: "true"))

            await register(model)

            #expect(recorder.responses.count == 1)
            #expect(model.view != .passkeySetup)
            #expect(enabledChecks(backend) == 0)
        }
    }

    @Test func reportsSuccessWhenPasskeysAreDisabledOrTheCheckFails() async {
        for enabledStub in [TestStubResponse(json: "false"), TestStubResponse(statusCode: 500, json: "{}")] {
            let backend = TestBackend()
            let recorder = SuccessRecorder()
            let (model, _) = makeModel(backend: backend, recorder: recorder)
            backend.stub("POST", "/api/auth/register", TestStubResponse(json: Self.signedIn))
            backend.stub("GET", "/api/webauthn/enabled/app-1", enabledStub)

            await register(model)

            #expect(recorder.responses.count == 1)
            #expect(model.view != .passkeySetup)
            #expect(model.errorMessage.isEmpty)
        }
    }

    @Test func runsRequiredTwoFactorEnrollmentFirstThenOffersThePasskey() async {
        let backend = TestBackend()
        let recorder = SuccessRecorder()
        let (model, client) = makeModel(backend: backend, recorder: recorder)
        backend.stub("POST", "/api/auth/register", TestStubResponse(json: """
        {"userId":"u1","jwtToken":"restricted","refreshToken":"r1","requiresTwoFactorEnrollment":true}
        """))
        backend.stub("GET", "/api/webauthn/enabled/app-1", TestStubResponse(json: "true"))

        await register(model)
        #expect(model.view == .twoFactorEnrollment)
        #expect(enabledChecks(backend) == 0)

        client.storage.setItem(WildwoodStorageKeys.refreshToken, "r1")
        backend.stub("POST", "/api/auth/refresh-token", TestStubResponse(json: """
        {"userId":"u1","jwtToken":"unrestricted","refreshToken":"r2","requiresTwoFactorEnrollment":false}
        """))
        await model.handleTwoFactorEnrollmentCompleted()

        #expect(model.view == .passkeySetup)
        #expect(recorder.responses.isEmpty)
        model.finishPasskeySetup()
        #expect(recorder.responses.first?.jwtToken == "unrestricted")
    }

    @Test func dropsTheSignupMarkWhenTheHostTakesOverEnrollment() async {
        let backend = TestBackend()
        let recorder = SuccessRecorder()
        var handedOver = 0
        let (model, _) = makeModel(backend: backend, recorder: recorder, onTwoFactorEnrollmentRequired: { _ in handedOver += 1 })
        backend.stub("POST", "/api/auth/register", TestStubResponse(json: """
        {"userId":"u1","jwtToken":"restricted","refreshToken":"r1","requiresTwoFactorEnrollment":true}
        """))
        backend.stub("GET", "/api/webauthn/enabled/app-1", TestStubResponse(json: "true"))

        await register(model)
        #expect(handedOver == 1)

        // A later sign-in by the same user in this component is not the signup.
        model.processAuthResponse(AuthenticationResponse(userId: "u1", jwtToken: "jwt", refreshToken: "r"))

        #expect(recorder.responses.count == 1)
        #expect(model.view != .passkeySetup)
        #expect(enabledChecks(backend) == 0)
    }

    @Test func aSignInByADifferentUserIsNotTheSignup() async {
        let backend = TestBackend()
        let recorder = SuccessRecorder()
        let (model, _) = makeModel(backend: backend, recorder: recorder)
        backend.stub("POST", "/api/auth/register", TestStubResponse(json: """
        {"userId":"u1","jwtToken":"jwt","refreshToken":"r1","requiresTwoFactor":true,"twoFactorSessionId":"s-1"}
        """))
        backend.stub("GET", "/api/webauthn/enabled/app-1", TestStubResponse(json: "true"))

        await register(model)
        #expect(model.view == .twoFactor)

        // The new user walks away; someone else signs in.
        model.processAuthResponse(AuthenticationResponse(userId: "u2", jwtToken: "jwt2", refreshToken: "r2"))

        #expect(recorder.responses.first?.userId == "u2")
        #expect(model.view != .passkeySetup)
        #expect(enabledChecks(backend) == 0)
    }
}

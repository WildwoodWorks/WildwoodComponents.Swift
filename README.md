# WildwoodComponents.Swift

Native Swift/SwiftUI SDK for the [Wildwood platform](https://admin.wildwoodworks.io) — the third
implementation of the WildwoodComponents library, at feature parity with
[WildwoodComponents.Net](https://github.com/WildwoodWorks/WildwoodComponents.Net) (Blazor/Razor) and
[WildwoodComponents.JS](https://github.com/WildwoodWorks/WildwoodComponents.JS) (React/React Native/Node).

Pre-built, production-ready SwiftUI components for authentication, AI chat, secure messaging,
payments and subscriptions, app tiers, two-factor security, disclaimers, notifications, usage
dashboards, and feedback — all backed by the WildwoodAPI.

## Requirements

- iOS 26.0+ (iOS 27 features adopted behind `@available(iOS 27, *)` gates)
- Xcode 27 beta / Swift 6.2+ toolchain
- Swift 6 language mode (strict concurrency)

## Products

| Product | Purpose | JS equivalent |
|---------|---------|---------------|
| `WildwoodCore` | Services, models, session/token management, storage — zero UI dependencies | `@wildwood/core` |
| `WildwoodSwiftUI` | SwiftUI components + `@Observable` view models | `@wildwood/react-native` + `@wildwood/react-shared` |

## Installation

```swift
.package(url: "https://github.com/WildwoodWorks/WildwoodComponents.Swift.git", from: "0.1.0")
```

## Quick start

```swift
import WildwoodCore
import WildwoodSwiftUI

@main
struct MyApp: App {
    @State private var client = WildwoodClient(
        config: WildwoodConfig(
            baseURL: URL(string: "https://api.wildwoodworks.io/")!,
            appId: "your-app-id"
        )
    )

    var body: some Scene {
        WindowGroup {
            ContentView()
                .wildwoodClient(client)
        }
    }
}
```

## Registration & Subscription

One component over everything a customer does with money: see the price list, sign up and buy, and
manage what they bought. `RegistrationAndSubscriptionComponent` is a switch and nothing more — each
of the three views is public on its own, for a screen that would rather pick a type than pass a
value.

```swift
import WildwoodCore
import WildwoodSwiftUI

// Pricing — no session needed. Hand the choice to your navigator.
RegistrationSubscriptionPricingView(
    showAddOns: true,
    packSelection: .multi,
    onSelect: { selection in
        path.append(Signup(tierId: selection.tierId, pricingId: selection.pricingId, packs: selection.addOnIds))
    }
)

// Signup — account, plan, packs, card.
RegistrationSubscriptionSignupView(
    preSelectedTierId: route.tierId,
    preSelectedPricingId: route.pricingId,
    preSelectedAddOnIds: route.packs,
    onSignupComplete: { outcome in path = NavigationPath() }
)

// Manage — the plan, its packs, features, usage and (for an admin) overrides.
RegistrationSubscriptionManageView(
    layout: .stacked,
    allowPackSelfService: true,
    onEntitlementsChanged: { reason in refreshGates(reason) }
)

// Or the shell, when the surface comes out of a route rather than out of the source:
RegistrationAndSubscriptionComponent(.manage(RegistrationSubscriptionManageConfiguration()))
```

The shell takes a `RegistrationSubscriptionScreen` — `.pricing`, `.signup` or `.manage`, each
carrying that view's own configuration struct (`RegistrationSubscriptionPricingConfiguration`,
`…SignupConfiguration`, `…ManageConfiguration`). Every configuration member is the view's own
parameter under the same name, and every one is defaulted except `onSelect` on pricing, so
`init(configuration:)` and the view's designated initializer cannot drift.

| View | Parameters |
|---|---|
| **Pricing** | `appId`, `currency`, `contactUrl`, `showPlans`, `showAddOns`, `offerFreeTierChoice`, `packSelection` (`.none` / `.multi`), `packPurchaseAvailable`, `addOnGroups`, `describeAddOn`, `showBillingToggle`, `defaultBilling`, `showFeatureComparison`, `showLimits`, `highlightTierId`, `labels`, `onError`, `onSelect` |
| **Signup** | `appId`, `preSelectedTierId`, `preSelectedPricingId`, `preSelectedAddOnIds`, `registrationToken`, `prefillEmail`, `planSelection` (`.choose` / `.skip`), `planDefault` (`.none` / `.free`), `packSelection` (`.choose` / `.none`), `tokenMode` (`.auto` / `.required`), `paymentOrder`, `requireBillingAddress`, `packPurchaseAvailable`, `paymentActionHandler`, `currency`, `contactUrl`, `closedMessage`, `labels`, `onAlreadySignedIn`, `onSignupComplete`, `onCancel`, `onEntitlementsChanged`, `onError` |
| **Manage** | `appId`, `layout` (`.tabs` / `.stacked`), `sections`, `showStatusAboveTabs`, `isAdmin`, `userId`, `companyId`, `allowPackSelfService`, `allowCancel`, `showAddOns`, `paymentActionHandler`, `currency`, `contactUrl`, `labels`, `onMergeUsage`, `onPaymentRequired`, `onSubscriptionChanged`, `onEntitlementsChanged`, `onError` |

Every user-facing string is a member of `RegistrationSubscriptionLabels`, defaulted to the same
words the React and React Native packages say; override only the ones you are replacing.
`RegistrationSubscriptionPricingLabels` and `…SignupLabels` are typealiases of it, which is why the
signup view takes a second `pricingLabels` for the grids inside it while the configuration's single
`labels` feeds both.

### The plan the grid opens on (`planDefault`)

`planDefault: .free` opens the plan step MARKED on the app's free plan — a suggestion the visitor
still taps, not a choice already made. Nothing else changes: the step still runs, the flow's state
machine never sees the default, and it is ignored in invite mode (`tokenMode: .required`), where
the plan comes from the token, and when the app sells no free plan. The grid marks
`state.selection.tierId ?? planDefault's tier ?? preSelectedTierId` — the default sits AHEAD of a
link's `?tier=` on purpose, because a stale or hand-edited one is an id the flow already refused.

### Account first, and `paymentOrder`

`paymentOrder` defaults to `.afterAccount` here; the web defaults to `beforeAccount`. A store
purchase that succeeds before a registration that then fails strands a paid subscription with
nobody to attach it to — a support ticket, not a void. An account with no plan is the cheaper and
the recoverable failure, so it is the one this stack risks, and a customer who walks away from the
card still finishes signup: the outcome carries `planActivationPending == true` and the success
panel says activation is pending. Pass `.beforeAccount` for the web's order if you bill by card
only.

### Tokens and invites

A registration token that carries a plan has ALREADY subscribed the account, so the plan and
payment steps are skipped and nothing self-subscribes over the grant. `tokenMode: .required` is
invite redemption: the token step is the only way in. The invite preset is that plus
`planSelection: .skip`, `packSelection: .none` and `prefillEmail`.

`onSignupComplete` reports a `SignupOutcome`: `userId`, the `tier` that ended up active, the
`packs` (granted ones first), the `tokenGrant` the token set up, and `planActivationPending`.

### Dynamic pricing

Every price comes off the app's live public catalog through `client.catalog` (60 s per app and
currency, one in-flight load, failures never cached). There is no fallback price, no remembered
price and no "from" price: while the catalog loads the visitor sees shapes, and if it cannot be
read they see "Pricing is unavailable right now" and a Retry — never a number the server did not
just quote.

### The payment-action handler (host code)

This package takes **no Stripe dependency**. A card sheet and a bank's 3-D Secure challenge need a
native module and merchant configuration, so the one thing the flows cannot do for themselves is
injected — `WildwoodPaymentActionHandler`, the same seam as `FeedbackComponent`'s screenshot
source. In an app that already ships the Stripe iOS SDK it is about twenty lines, and it is YOUR
code, not the SDK's:

```swift
import Stripe          // the host app's dependency, not WildwoodSwiftUI's
import WildwoodCore

struct StripePaymentActionHandler: WildwoodPaymentActionHandler {
    func confirmPayment(clientSecret: String, publishableKey: String?) async -> PaymentActionOutcome {
        if let publishableKey { StripeAPI.defaultPublishableKey = publishableKey }
        let params = STPPaymentIntentParams(clientSecret: clientSecret)
        return await withCheckedContinuation { continuation in
            STPPaymentHandler.shared().confirmPayment(params, with: authenticationContext) { status, _, error in
                switch status {
                case .succeeded: continuation.resume(returning: .succeeded)
                case .canceled: continuation.resume(returning: .cancelled)
                case .failed: continuation.resume(returning: .failed(message: error?.localizedDescription ?? ""))
                @unknown default: continuation.resume(returning: .failed(message: ""))
                }
            }
        }
    }

    func confirmCardSetup(clientSecret: String, publishableKey: String?) async -> PaymentActionOutcome {
        // Same shape over STPSetupIntentConfirmParams. A handler that cannot do this returns
        // .failed AND overrides `supportsCardSetup` to false, so no SetupIntent is ever requested.
    }
}
```

Wire it once with `.wildwoodPaymentActionHandler(handler)` and every Wildwood surface in the
subtree picks it up; a view's own `paymentActionHandler` parameter wins over the environment, and
the environment over `WildwoodClient.paymentActionHandler`.

**Without a handler** nothing fails silently. `SupportsPaymentAction` and `supportsSetupIntent` are
never sent, no checkout payment method is created, an in-app pack purchase is offered only when
the server's quote says a card is already on file (`UseSavedCard: true`), and a `requires_action`
answer that arrives anyway is reported as NOT completed with "finish this purchase on the web"
copy. The plan change is posted in the plain form, so the server refuses a change that needs a
challenge instead of parking one nobody can finish. The card sheet itself still works with no
handler: `PaymentComponent` completes a payment through StoreKit, the provider's own page or a
server-owned completion with no SDK at all.

**A plan change's card** comes from your own `onPaymentRequired` when you pass one, and its answer
is final (a transaction id completes the change, `nil` abandons it). Without one the manage view's
own payment sheet takes it; closing that returns to the confirmation with the priced change intact.

### App-Store-billed apps

When the app is store-exclusive (`requiresAppStorePayment`), plans are bought from the store and
pack PURCHASE is not offered — there is no in-app-purchase product behind an add-on. Owned, bundled
and complimentary packs still render and can still be cancelled, and the plan-change confirmation
drops the server's proration figures for a notice saying the store manages billing for the change.

### Signup deep links

A signup or invite link is `SignupParams`:

```swift
ContentView()
    .onOpenURL { url in
        let params = SignupParams.parse(url: url)   // ?tier= ?pricing= ?addons= ?token= ?invite= ?email=
        route = .signup(params)
    }
```

The signup view also reads `.onOpenURL` itself: a link that lands while the form is open folds its
plan, packs, token and email in and restarts the flow on them. The same URL reaches Campaign
Attribution through `.wildwoodClient(_:)`, so nothing needs capturing twice.

### Testing hooks

Accessibility identifiers carry the web's `data-ww-*` VALUES unchanged
(`RegistrationSubscriptionTestID`): `pricing` / `signup` / `manage` for a view, the step name
(`register`, `packs`, `failed`, …) for a step, `pack:<id>`, `group:<id>`, `section:<name>`,
`modal:<name>`. One test plan reads the same on both stacks.

`DisclaimerComponent` carries the web's `data-ww-disclaimer-action` values, prefixed because a
SwiftUI identifier namespace is flat (`DisclaimerTestID`): `disclaimer-retry` on "Try again",
`disclaimer-accept` on a card's "I have read and accept", and `disclaimer-accept-all` on the
submit. The middle one is a toggle rather than a button here — this component accepts everything
ticked in one call — but it is the same control: the one that accepts THAT disclaimer.

`ConsentComponent` is the one case with no web attribute behind it — the banner there is found by
its CSS classes — so `ConsentTestID` names the two elements a suite actually needs:
`consent-banner` on the banner and `consent-accept-all` on its primary button. The banner also has
an `accessibilityLabel`, but that is translated copy; the identifier is the stable locator.

`AccountDeletionTestID` names the account deletion screen and the pending-deletion banner, with the
same strings as React Native. `account-deletion-state:<state>` says what the screen shows: `ready`,
`pending`, `scheduled`, `erased` or `disabled`.

#### The vocabulary is a product of its own

All four enums, plus `ManageSection` (which `section:<name>` is built from), live in
**`WildwoodTestIDs`** — a Foundation-only library with no dependency on `WildwoodCore`,
`WildwoodSwiftUI`, SwiftUI or UIKit. A UI test target adds that product alone and names an
identifier without linking a single view:

```swift
.testTarget(
    name: "MyAppUITests",
    dependencies: [.product(name: "WildwoodTestIDs", package: "WildwoodComponents")]
)
```

`WildwoodSwiftUI` re-exports the module, so nothing moved as far as app code is concerned: a host
that writes `let sections: [ManageSection] = [.plans, .usage]` after `import WildwoodSwiftUI`
compiles exactly as before.

Two things are deliberately NOT in this product:

- **The step names.** `RegistrationSubscriptionTestID.view(_:step:)` takes the step as a plain
  optional string, and the signup view's step vocabulary (`loading`, `closed`, `register`, `token`, `plan`, `packs`,
  `payment`, `creating`, `disclaimers`, `packCheckout`, `failed`, `success`) is the `SignupBody`
  enum inside `WildwoodSwiftUI`. They are the web's `data-ww-step` values; spell them as strings,
  or repeat them in your suite as the driver below does. A signed-in visitor is the one body that
  hangs no step, so the root carries `signup` then.
- **Plan cards.** `TierCard` carries no identifier of its own, so a plan is chosen by the copy on
  its action button rather than by a hook. Packs do carry `pack:<id>`.

#### A driver for XCUITest

This is **documentation, not a shipped type**, and the reason is a hard one: **a target that
`import`s XCTest can only be linked into a test bundle.** An app that links XCTest cannot load the
framework outside a test host, so it fails at launch on a device and is rejected by App Store
review. `WildwoodSwiftUI` depends on `WildwoodTestIDs`, and every host links `WildwoodSwiftUI` into
its app — so an XCTest import anywhere in this product would break every app that ships the
components, which is exactly the set of hosts the driver is for. The constants ship; the driver is
yours to paste into your UI test target and change.

```swift
import Foundation
import XCTest
import WildwoodTestIDs

/// Drives `RegistrationSubscriptionSignupView` from a UI test target.
///
/// Anything that can fail takes `file`/`line`, so a failure is reported against the test that
/// called it rather than against this file.
struct WildwoodSignupDriver {
    /// The steps the signup view hangs off its root. These mirror `SignupBody` in
    /// `WildwoodSwiftUI`, which a UI test target does not link — hence the copy.
    enum Step: String {
        case loading, closed, register, token, plan, packs, payment
        case creating, disclaimers, packCheckout, failed, success
    }

    let app: XCUIApplication
    var timeout: TimeInterval = 10

    // MARK: - Locating

    /// Anything carrying `identifier`, whatever element type it turned out to be. The view roots
    /// are containers rather than controls, so the query is deliberately untyped.
    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @discardableResult
    func waitFor(
        _ identifier: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIElement {
        let found: XCUIElement = element(identifier)
        XCTAssertTrue(
            found.waitForExistence(timeout: timeout),
            "Timed out waiting for the element identified as \(identifier)",
            file: file,
            line: line
        )
        return found
    }

    /// Waits for the signup root to be carrying `step`.
    @discardableResult
    func waitFor(
        step: Step,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIElement {
        waitFor(step.rawValue, file: file, line: line)
    }

    func tapButton(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) {
        let button: XCUIElement = app.buttons[identifier]
        guard button.waitForExistence(timeout: timeout) else {
            XCTFail("Timed out waiting for the button identified as \(identifier)", file: file, line: line)
            return
        }
        button.tap()
    }

    // MARK: - The registration form

    func fillRegistration(
        firstName: String,
        lastName: String,
        email: String,
        password: String,
        username: String? = nil,
        token: String? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        waitFor(step: .register, file: file, line: line)
        type(firstName, into: .firstName, file: file, line: line)
        type(lastName, into: .lastName, file: file, line: line)
        type(email, into: .email, file: file, line: line)
        if let username { type(username, into: .username, file: file, line: line) }
        type(password, into: .password, file: file, line: line)
        type(password, into: .confirmPassword, file: file, line: line)
        if let token { type(token, into: .registrationToken, file: file, line: line) }
    }

    func type(
        _ value: String,
        into field: RegistrationFieldName,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let identifier: String = RegistrationSubscriptionTestID.field(field)
        guard waitFor(identifier, file: file, line: line).exists else { return }
        // The two password inputs render as SecureFields until their reveal button is pressed, so
        // they answer as secure text fields and the rest as plain ones.
        let plain: XCUIElement = app.textFields[identifier]
        let target: XCUIElement = plain.exists ? plain : app.secureTextFields[identifier]
        guard target.exists else {
            XCTFail("\(identifier) is on screen but is not a text field", file: file, line: line)
            return
        }
        target.tap()
        target.typeText(value)
    }

    func submitRegistration(file: StaticString = #filePath, line: UInt = #line) {
        tapButton(RegistrationSubscriptionTestID.submitRegister, file: file, line: line)
    }

    // MARK: - Packs

    /// Ticks a pack in the multi-select grid, where `pack:<id>` is on the card's own button. A
    /// single-purchase card carries the identifier on its container instead and its button carries
    /// only a label, so drive those by that label.
    func selectPack(_ addOnId: String, file: StaticString = #filePath, line: UInt = #line) {
        let row: XCUIElement = waitFor(
            RegistrationSubscriptionTestID.pack(addOnId),
            file: file,
            line: line
        )
        guard row.exists else { return }
        row.tap()
    }

    func continueFromPacks(file: StaticString = #filePath, line: UInt = #line) {
        tapButton(RegistrationSubscriptionTestID.packsContinue, file: file, line: line)
    }

    // MARK: - Legal

    /// Clears the consent banner if it is up. Not an assertion: an app that never shows one is
    /// just as valid.
    func dismissConsentBannerIfPresent() {
        let button: XCUIElement = app.buttons[ConsentTestID.acceptAll]
        if button.waitForExistence(timeout: timeout) { button.tap() }
    }

    /// Ticks every disclaimer and submits. `disclaimer-accept` is a TOGGLE here rather than the
    /// web's per-disclaimer button, which is why this reads `switches` and not `buttons`.
    func acceptDisclaimers(file: StaticString = #filePath, line: UInt = #line) {
        waitFor(step: .disclaimers, file: file, line: line)
        let toggles: XCUIElementQuery = app.switches.matching(identifier: DisclaimerTestID.accept)
        for index in 0..<toggles.count {
            let toggle: XCUIElement = toggles.element(boundBy: index)
            if toggle.exists, (toggle.value as? String) != "1" { toggle.tap() }
        }
        tapButton(DisclaimerTestID.acceptAll, file: file, line: line)
    }

    // MARK: - How it ended

    /// What the failed step SAID, or "" when nothing failed.
    var errorMessage: String {
        let message: XCUIElement = element(RegistrationSubscriptionTestID.signupErrorMessage)
        return message.exists ? message.label : ""
    }

    func retry(file: StaticString = #filePath, line: UInt = #line) {
        tapButton(RegistrationSubscriptionTestID.signupRetry, file: file, line: line)
    }

    func startOver(file: StaticString = #filePath, line: UInt = #line) {
        tapButton(RegistrationSubscriptionTestID.signupStartOver, file: file, line: line)
    }

    func finish(file: StaticString = #filePath, line: UInt = #line) {
        tapButton(RegistrationSubscriptionTestID.signupGetStarted, file: file, line: line)
    }
}
```

Used as:

```swift
import XCTest

final class SignupUITests: XCTestCase {
    func testSignupWithAPack() {
        let app = XCUIApplication()
        app.launch()

        let signup = WildwoodSignupDriver(app: app)
        signup.dismissConsentBannerIfPresent()
        signup.fillRegistration(
            firstName: "Ada",
            lastName: "Lovelace",
            email: "ada@example.com",
            password: "correct horse battery staple"
        )
        signup.submitRegistration()
        signup.selectPack("documents")
        signup.continueFromPacks()
        signup.waitFor(step: .success)
        XCTAssertEqual(signup.errorMessage, "")
    }
}
```

### Deliberately different from React

| React prop | Here | Why |
|---|---|---|
| `className` | Not here. Accessibility identifiers and `.wildwoodTheme(_:)` take its place. | There is no cascade to hang a class on. |
| `initialCatalog`, `includeJsonLd` | Not here. | No server render to seed from, and no crawler to publish schema.org offers to. |
| `returnUrl` | Not here. | The web carries it and never navigates to it. Where a finished signup goes is the navigator's business — hang it on `onSignupComplete`. |
| `renderClosed`, `loadingFallback`, `errorFallback` | `closedMessage`, or compose around the view. | A `View`-typed slot means a generic parameter on the view AND on the shell that hosts it; no sibling in this package pays that price. |
| `paymentOrder` | Defaults to `.afterAccount`; the web is `beforeAccount`. | See "Account first" above. |
| `paymentActionHandler` | New. | There is no Stripe.js here. |
| `view="pricing" \| "signup" \| "manage"` plus that view's props | `RegistrationSubscriptionScreen` with a configuration per case. | Swift's answer to a discriminated union, and it keeps the shell non-generic. |

### One caveat: keep the flow on top

The signup and manage views detach their drivers in `onDisappear` — in-flight money is never
cancelled, but the callbacks are silenced. A host that PUSHES another screen over a signup or a
plan change mid-flow therefore comes back to a detached flow. Present these two views as the top of
their own navigation stack, or in a sheet.

### Deprecations

| Deprecated | Use instead | Migration |
|---|---|---|
| `SignupWithSubscriptionComponent` | `RegistrationSubscriptionSignupView` | Drop `requireToken` / `allowOpenRegistration` / `showOptionalTokenEntry` — the view reads the app's registration settings itself. `onSignupComplete` now hands you a `SignupOutcome` instead of the auth response plus a subscription result. |
| `AppTierComponent` | `RegistrationSubscriptionManageView` | `onTierChangeRequested` becomes `onPaymentRequired` (or nothing at all, and the view's own payment sheet takes the card). The change then runs through preview, confirmation, 3-D Secure and completion rather than one raw apply. |
| `PricingDisplayComponent` | `RegistrationSubscriptionPricingView` | `onTierSelected(tier, pricing)` becomes `onSelect(PricingSelection)`, which also carries the billing cycle and the chosen packs. |

All three keep working exactly as documented; nothing has been removed.

## Required two-factor authentication

When an app requires two-factor authentication and the signing-in user has not set it up, the API
still signs them in, but with RESTRICTED tokens: the auth response carries
`requiresTwoFactorEnrollment: true` (the token carries the `tfa_enroll_pending` claim), and every
call except two-factor enrollment, the auth endpoints and disclaimer acceptance is refused with 403
`TWO_FACTOR_ENROLLMENT_REQUIRED`.

- `AuthenticationComponent` handles it: the user lands on a "Set Up Two-Factor Authentication" view
  (`TwoFactorSettingsComponent`), and sign-in completes (`onAuthenticationSuccess`) only once a
  method is enabled and the refreshed session is unrestricted.
- A custom flow reads `client.session.requiresTwoFactorEnrollment` (observable) or listens for
  `WildwoodEvent.twoFactorEnrollmentRequired`, which is also raised when any call comes back with
  that 403, then calls `await client.session.refreshAfterTwoFactorEnrollment()` after the user
  enrolls. It returns `true` once the server issues an unrestricted token.
- The event carries `source` (`.authResponse` or `.apiRefusal`), and lifting the restriction raises
  `WildwoodEvent.twoFactorEnrollmentCompleted` — the JS SDK's event pair. `isTwoFactorEnrollmentPending`
  and `completeTwoFactorEnrollment()` are the JS-named spellings of the same session API
  (`completeTwoFactorEnrollment()` skips the refresh when nothing is restricted).
- `AuthenticationComponent(onTwoFactorEnrollmentRequired:)` hands the restricted sign-in to your own
  flow instead of showing the built-in enrollment view.
- `TwoFactorSettingsComponent` lifts the restriction itself after an email or authenticator
  enrollment succeeds. Pass `appId:` and, when the app has no two-factor provider enabled, it says
  sign-in will not ask for a code and offers no new enrollment.

## Passkey management

`client.auth` lists, renames and removes the signed-in user's passkeys (`listPasskeys(appId:)`,
`renamePasskey(id:friendlyName:)`, `deletePasskey(id:)`), checks `isPasskeyEnabled(appId:)`, and
`getPasskeyRegistrationOptions(appId:friendlyName:)` names a new one. `PasskeyManagementView` is
the screen — the same branches and wording as the web and React Native ones. The package takes no
AuthenticationServices dependency, so the creation ceremony is yours to supply:

```swift
PasskeyManagementView(createCredential: { optionsJSON in
    // Run an ASAuthorizationPlatformPublicKeyCredentialProvider registration over optionsJSON
    // (your app needs the associated-domains entitlement), then map the result.
    try await myPasskeyRegistrar.register(optionsJSON)   // -> PasskeyRegistrationCredential
})
```

Throw `CancellationError` when the user dismisses the system sheet; it is reported as nothing.
Without `createCredential`, passkeys can still be listed, renamed and removed, and the add control
is replaced by a notice.

### Passkey setup after sign-up

`AuthenticationComponent` offers a newly registered user an optional passkey before
`onAuthenticationSuccess` — the same step .NET and React show after their own registration. It
appears only when you pass the same ceremony as `createPasskeyCredential:` and passkeys are enabled
for the app, and it comes after disclaimers and any required two-factor setup. The user sees
`PasskeyManagementView` with "Skip for now" (identifier `passkey-onboarding-skip`), which becomes
"Continue" (`passkey-onboarding-continue`) once a passkey is added; either reports success with the
sign-in. Pass `offerPasskeySetupOnSignup: false` to report success straight after registration.

```swift
AuthenticationComponent(
    onAuthenticationSuccess: { response in /* signed in */ },
    createPasskeyCredential: { optionsJSON in try await myPasskeyRegistrar.register(optionsJSON) }
)
```

`AuthView` gained a `.passkeySetup` case for this — source-breaking only for a host that switches over
it exhaustively.

### Passkey sign-in

The login view shows "Sign in with Passkey" (identifier `passkey-sign-in`) when you pass an
assertion ceremony as `authenticatePasskeyCredential:` and passkeys are enabled for the app. The
ceremony gets the server's authentication options (the raw JSON `getPasskeyAuthenticationOptions`
returns), runs your `ASAuthorizationController` assertion, and answers a
`PasskeyAssertionCredential` with base64url fields. Throw `CancellationError` when the user cancels:
the view shows a short note under the button (identifier `passkey-note:unfinished`) that says to sign
in another way and add a passkey later, not an error. The response then goes through the same steps as a password sign-in:
two-factor, a forced reset, disclaimers, required two-factor setup. Pass `showPasskeySignIn: false`
to hide the button.

```swift
AuthenticationComponent(
    onAuthenticationSuccess: { response in /* signed in */ },
    authenticatePasskeyCredential: { optionsJSON in
        do {
            return try await myPasskeyAuthenticator.assert(optionsJSON)
        } catch let error as ASAuthorizationError where error.code == .canceled {
            throw CancellationError()   // the user dismissed the sheet: a note, not an error
        }
    }
)
```

`ASAuthorizationController` reports a dismissed sheet as `ASAuthorizationError.canceled`, so map it
to `CancellationError` as above; any other error is shown to the user.

A provider named `Passkey` in the server's provider list is never shown as a social sign-in button.

## Account deletion and data export

`AccountDeletionComponent` lets the signed-in user delete their account and download their data. What
it offers comes from the app's settings: whether deletion and export are on, the grace period, and
how the user confirms (password, emailed code, or nothing extra). The user always types `DELETE` too.

```swift
AccountDeletionComponent(
    onDeletionScheduled: { result in /* signed out everywhere; go to your login screen */ },
    onDeletionCompleted: { result in /* erased now; result.erasureReference is set */ }
)
```

- A scheduled or completed deletion ends every session on the server, so the component signs out
  locally right after your callback. Pass `signOutOnDeletion: false` to do that yourself.
- If the view goes away when the session ends, show the user the erasure reference yourself: it is on
  the result `onDeletionCompleted` gets.
- The export opens the share sheet with a JSON file, which is removed when the sheet closes. Pass
  `onExport:` to save it yourself. The API allows one export every 10 minutes.

Signing in does not cancel a scheduled deletion. Put `PendingDeletionBanner()` on your signed-in
screen: it shows the date and a "Keep my account" button while the user's deletion is pending, and
nothing otherwise.

For your own screens, `client.account` has `getDeletionStatus()`, `sendDeletionCode()`,
`requestDeletion(password:emailCode:)`, `cancelDeletion()` and `exportData()`, and
`WildwoodAccountDeletionModel` carries the same rules as the component. After a cancel of your own,
call `client.session.clearPendingDeletion()` so the banner goes away. The accessibility identifiers
are in `AccountDeletionTestID`.

## Tables in AI chat

`AIChatComponent` shows a Markdown pipe table in an assistant message as a grid that scrolls sideways.
Tables inside a fenced code block, user messages and error messages stay plain text. `ChatMarkdown`
(in `WildwoodCore`) is the parser, if you draw messages yourself.

## Speech-to-text

`client.ai.transcribeAudio(audioData:contentType:configurationId:language:)` posts a recorded clip
to the app's configured provider and answers a `SpeechTranscriptionResult`
(`success`, `text`, `errorMessage`). It never throws for a business failure — no audio, a refused
format, a non-2xx, a dead network all come back as a failed result with a message you can show as
it stands. The only thing it throws is `CancellationError`.

```swift
let result = try await client.ai.transcribeAudio(
    audioData: recordedData,          // e.g. an AVAudioRecorder file read back
    contentType: "audio/m4a",         // webm, ogg, mp4, m4a, mp3, wav
    configurationId: configurationId,
    language: "en-US"
)
if result.success { prompt += result.text } else { showError(result.errorMessage) }
```

**There is no voice UI in `AIChatComponent`, and none is planned.** Recording needs a microphone
usage string in the HOST's Info.plist and a recorder the host controls, and iOS already offers
on-device dictation in every text field for free. The host records and supplies the bytes; the SDK
keeps the server round trip. (The web stacks ship a recorder because a browser has no dictation
key — that divergence is deliberate.)

## Campaign attribution

`.wildwoodClient(_:)` starts attribution (`client.attribution.initialize()`) and captures every URL
the app opens, so deep links and universal links carrying `utm_*` tags or an ad click id become the
visitor's first/last touch. Registration then carries the payload automatically and drops it once
the signup is recorded; a provider sign-in (Sign in with Apple, Google) claims the touches for the
new account instead.

Injecting the client by hand? Add the capture modifier yourself, once:

```swift
ContentView()
    .environment(\.wildwoodClient, client)
    .wildwoodAttributionCapture(client)   // or: .onOpenURL { client.attribution.capture(url: $0) }
```

Touches are persisted only after the app's consent category (Analytics by default) is granted —
`ConsentService` decisions re-apply that gate on their own. Set
`WildwoodConfig(attributionEnabled: false)` to turn the whole engine off.

### Funnel tracking

With funnel tracking on for the App (WildwoodAdmin, Components, then Campaign Attribution), the SDK
also records what a visitor does between landing and signing up, so the Campaign Attribution report
can show where each campaign's visitors drop off. Nothing is sent until the App's config says so.
Events go to the anonymous `POST /api/attribution/events` endpoint in batches of at most 25: five
seconds after the first event is queued, and whenever the app goes to the background. A session ends
after 30 minutes without activity, and each registration carries the session key, the device class
(`mobile` on a phone, `tablet` on an iPad) and the visitor's session count, which joins the new
account to its funnel. The session is stored alongside the touches, under the same consent gate.

A native app has no URL for the funnel to read, so screens say where the visitor is:

```swift
PricingView()
    .wildwoodTrackScreen("pricing")   // a page_view with path "/pricing" each time it appears
```

Track anything else from code. Calls made before the config loads are buffered and replayed, a name
the App does not allow is dropped, and nothing ever throws:

```swift
client.attribution.track("demo_booked", label: "pricing_page", value: 1) // a configured custom name
client.attribution.trackCta("nav_pricing")                                // a cta_click with this label
client.attribution.trackScreen("pricing")                                 // what .wildwoodTrackScreen calls
await client.attribution.flush()                                          // send the queue now
```

Labels are trimmed and capped at 100 characters. `signup_complete`, `trial_started` and `purchase`
are recorded by the server when they happen, so a client call with one of those names is dropped.
Scroll depth, engagement and automatic CTA clicks are web-only: there is no page to scroll here.

The registration views report the signup steps on their own (`RegistrationSubscriptionSignupView`,
`SignupRegistrationFormView`, `AuthenticationComponent`'s register view, `TokenRegistrationComponent`
and the deprecated `SignupWithSubscriptionComponent`):

| Event | When | Label |
| --- | --- | --- |
| `signup_view` | The registration form appears. | none |
| `signup_start` | The first edit of a registration field (or the submit, for an autofilled form). | none |
| `signup_submit` | The account form is submitted, before the request goes out. | none |
| `signup_error` | A client check or the server refuses the registration. | a category |
| `plan_selected` | A plan is chosen. | the tier id |
| `checkout_start` | The payment step opens for a paid plan. | the pricing option id (else the tier id) |

The first four need the App's "Track signup steps" switch. `signup_error` carries a category, never
what the visitor typed or the server's message: `validation`, `email_taken`, `username_taken`,
`password_policy`, `captcha`, `invalid_token`, `registration_closed`, `rate_limited`, `network`,
`server` or `unknown`, from the server's `errorCode` and then the HTTP status. A custom form can map
its own errors with `SignupFunnelRules.errorCategory(for:)`. The view, start, submit, plan and
checkout events go out once per session (per plan for the last two).

Conversions can also be sent to the ad platforms from the server, so a campaign is credited even when
a pixel is blocked. Configure them in WildwoodAdmin under Campaign Attribution, then Conversion
destinations. No SDK code is needed: the registration payload already carries the click id the
server uses.

## Test suite

`WildwoodComponentsTestSuite.iOS/` is an XcodeGen-defined iOS app with one test screen per
component, mirroring the Blazor and React test suites. On a Mac:

```bash
cd WildwoodComponentsTestSuite.iOS
xcodegen generate
open WildwoodComponentsTestSuite.xcodeproj
```

Configure the API base URL and app ID in `Config/Local.xcconfig` (gitignored) or in the app's
Settings screen.

The app registers the `wildwoodtest` URL scheme, so signup links and campaign links can be walked
without a web domain:

```bash
xcrun simctl openurl booted "wildwoodtest://signup?tier=pro&addons=docs,api&utm_source=reddit"
```

The Registration & Subscription screen parses it with `SignupParams`, the signup view applies it,
and Campaign Attribution records the campaign — three readers of one link. That screen also carries
a clearly-labelled FAKE payment-action handler (a test double that confirms nothing) so the
handler branches can be exercised in the simulator without a payment SDK.

## Building

```bash
swift build      # macOS host
swift test       # unit tests (swift-testing)
```

## License

MIT — see [LICENSE](LICENSE).

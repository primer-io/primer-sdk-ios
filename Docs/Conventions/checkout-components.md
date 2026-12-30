# CheckoutComponents conventions

The rules in `.claude/rules/checkout-components.md` apply to the CheckoutComponents code under `Sources/PrimerSDK/Classes/CheckoutComponents/`, its tests under `Tests/Primer/CheckoutComponents/` and its demos under `Debug App/Sources/View Controllers/CheckoutComponents/`.

## Rules

### CC1: Theme with PrimerCheckoutTheme only

Why: CheckoutComponents views read design tokens from the SwiftUI environment, and `DesignTokensManager` applies the `PrimerCheckoutTheme` overrides to those tokens. No CheckoutComponents code reads a `PrimerTheme`, so styling set there has no effect and adds a second theming path.

### CC2: Scopes are main-actor and declare availability

Why: The public sessions are `@MainActor` types that call scope members synchronously, which needs the scopes on the same actor. The availability attribute keeps each scope's minimum iOS version on its declaration, so a scope that needs a later version states it there.

### CC3: Register in ComposableContainer, resolve with await

Why: `ComposableContainer.configure()` runs every `register*` function, checks the critical dependencies and only then installs the container, so a registration added elsewhere is outside that sequence. On a first resolution, `resolveSync` blocks the calling thread with a semaphore and throws if the async resolution does not finish within 0.5 seconds.

```swift
// Follow
let service = try await container.resolve(ConfigurationService.self)
// Avoid, inside an async context
let service = try container.resolveSync(ConfigurationService.self)
```

### CC4: Name the slot you override

Why: Every slot of the three composable views is a closure parameter with a default, so a bare trailing closure compiles, but the slot it fills depends on Swift's argument matching rules and cannot be seen at the call site. A label makes the target slot explicit.

```swift
// Follow
PrimerCardForm(submitButton: { session in MyPayButton(session) })
// Avoid
PrimerCardForm { session in MyPayButton(session) }
```

### CC5: Shipping handlers go last

Why: The two shipping handlers are optional and default to `nil`. Keeping them at the end of every public signature that declares them gives merchants one parameter order across `PrimerCheckout`, `PrimerCheckoutSession` and `PrimerCheckoutPresenter`.

### CC6: selectVaulted belongs on a pay button

Why: `selectVaulted(_:)` starts a payment with the saved method as soon as it is called. Called from a row tap, it would start the payment when the shopper only meant to highlight a row.

```swift
// Follow
Button("Pay") { session.selectVaulted(highlighted) }
// Avoid
row.onTapGesture { session.selectVaulted(method) }
```

### CC7: Register payment methods in one place

Why: The list of payment methods shown to the shopper keeps only the types found in `PaymentMethodRegistry.shared`, and scopes are created only for registered types. A method that is never registered is filtered out without an error, and one central call site makes the full set visible in one function.

### CC8: Scopes stay internal, no public view per payment method

Why: Every public type becomes API that merchants build against, and changing it later breaks their code. Merchants reach CheckoutComponents through the composable views, the sessions and the `*Defaults` building blocks, so a public scope protocol or a public view for one alternative payment method would widen that surface.

### CC9: Keep the recaptured CVV out of scope state

Why: `PrimerSelectionSession` publishes the selection state as its public `state` property, so a CVV stored there would reach merchant code and every observer. Kept in the view's `@State`, the CVV lives only as long as the screen and goes straight to the payment call.

### CC10: Core reaches CheckoutComponents through an injected protocol

Why: The core awaits each `RequiredActionObserver` call inside the payment flow, so CheckoutComponents handles the event in order before the flow continues. The observer is optional and set only by CheckoutComponents, so drop-in and headless flows are unaffected, while a `NotificationCenter` post is global, untyped and not awaited.

### CC11: Add a ScopeInternal protocol instead of downcasting

Why: A downcast to a `Default*Scope` class returns `nil` for any other conformer, so the view silently loses the feature when a test passes a mock. A refining protocol lets the default scope and its mocks provide the same members, and the compiler checks them.

```swift
// Follow
internalScope = scope as? any PaymentMethodSelectionScopeInternal
// Avoid
internalScope = scope as? DefaultPaymentMethodSelectionScope
```

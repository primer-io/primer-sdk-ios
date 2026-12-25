---
paths:
  - "Sources/PrimerSDK/Classes/CheckoutComponents/**"
  - "Tests/Primer/CheckoutComponents/**"
  - "Debug App/Sources/View Controllers/CheckoutComponents/**"
---

# CheckoutComponents rules

These rules apply to the CheckoutComponents code under `Sources/PrimerSDK/Classes/CheckoutComponents/`, and to its tests and demos.

- **CC1** Theme CheckoutComponents UI with `PrimerCheckoutTheme` and its token overrides, never with `PrimerTheme`. The nested `PrimerTheme.BaseImage` and `PrimerTheme.BaseColors` payment-method asset types are not theming and may stay.
- **CC2** Mark every `Primer*Scope` protocol, every `*ScopeInternal` protocol and every `Default*Scope` class with both `@MainActor` and `@available(iOS 15.0, *)` or a later iOS version. The DI `DependencyScope` protocol is exempt.
- **CC3** Register CheckoutComponents dependencies in the `register*` functions of `ComposableContainer` and resolve them with `await container.resolve(_:)`. Use `resolveSync` only where async resolution is not possible.
- **CC4** Pass a slot override to `PrimerCardForm`, `PrimerPaymentMethods` or `PrimerVaultedPaymentMethods` as a labeled argument, never as a bare trailing closure, which picks a slot implicitly.
- **CC5** Declare `onShippingAddressChange` and `onShippingOptionChange` as the last two parameters of the public `PrimerCheckout` and `PrimerCheckoutSession` initializers and the public `PrimerCheckoutPresenter.presentCheckout` methods.
- **CC6** Call `PrimerSelectionSession.selectVaulted(_:)` from a pay or submit button, never from a row tap, because it starts the payment. Callers keep track of which saved-method row is highlighted themselves.
- **CC7** Register every new payment method by calling its static registration method (`register()`, `registerAll`, or `register(types:)`) from `DefaultCheckoutScope.registerPaymentMethods()`; that method adds it to `PaymentMethodRegistry.shared`. `#if DEBUG` test types may register from their parent's `register()` instead.
- **CC8** Keep every CheckoutComponents `Primer*Scope` protocol internal, and do not add a public view for one alternative payment method. Among payment methods, only the card has public views: `PrimerCardForm` and its `CardFormDefaults` building blocks.
- **CC9** In CheckoutComponents, keep the recaptured CVV of a saved card out of `PrimerPaymentMethodSelectionScope` and its state. The view holds it in `@State` and passes it to `payWithVaultedPaymentMethodAndCvv(_:)`.
- **CC10** Pass information from the shared core to CheckoutComponents through an injected protocol called in the flow, as `RequiredActionObserver` does. Do not add `NotificationCenter` posts for it.
- **CC11** When CheckoutComponents views need scope members that the scope protocol does not declare, add an internal `*ScopeInternal` protocol that refines it and make the default scope and its mocks conform. Do not downcast with `as? Default*Scope`.

## Preferences

Conventions from code review that need judgment. Follow them when you write or change code. A reviewer may ask for them. No automated gate depends on them.

- In CheckoutComponents tests, take shared test constants from `TestData` (files named `TestData+{Domain}.swift`), except expected values in assertions and analytics error messages.
- Use the shared CheckoutComponents test helpers: `ContainerTestHelpers` for a DI container with mocks, the `XCTestCase+Async` helpers `collect()`, `awaitFirst()`, `awaitValue()` and `withTimeout()` for `AsyncStream` state, and `TestError` for error assertions.
- Observe scope state with `for await state in scope.state`.
- Do not add per-field styling structs. Visual styling goes through `PrimerCheckoutTheme` tokens.
- When an async handler can finish after the checkout was dismissed, check for the dismissed state before writing state, as `DefaultCheckoutScope` does in `updateState(_:)` and `updateNavigationState(_:)`.
- Customize a composable view by overriding one slot and composing around the matching `CardFormDefaults`, `PaymentMethodsDefaults` or `VaultedPaymentMethodsDefaults` building blocks, instead of rebuilding the whole view.
- `PrimerCheckout` takes no slot parameters. To customize the layout, embed `PrimerCardForm`, `PrimerPaymentMethods` or `PrimerVaultedPaymentMethods` under `.primerCheckoutSession(_:theme:onCompletion:)`.
- Inside CheckoutComponents, reach a payment-method scope through `getPaymentMethodScope(_:)` or its `for:` overloads on the checkout scope.
- To debug navigation, observe `CheckoutNavigator.navigationEvents` or `CheckoutCoordinator.navigationStack`.
- To debug dependency injection, read the container health log that `ComposableContainer.configure()` writes in DEBUG builds, or call `getDiagnostics()` or `performHealthCheck()` on `ComposableContainer.diContainer`.

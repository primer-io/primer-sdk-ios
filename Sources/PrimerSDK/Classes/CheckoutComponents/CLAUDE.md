# CheckoutComponents map

SwiftUI checkout inside PrimerSDK, iOS 15+. This file only says where things are. Depth is in `README.md` and `API_REFERENCE.md` in this folder. Rules are in `.claude/rules/checkout-components.md` and `.claude/rules/accessibility.md`.

## Entry points
- `PrimerCheckout`: managed flow, builds its own checkout via `CheckoutSDKInitializer`.
- `PrimerCheckoutSession` + `View.primerCheckoutSession(_:theme:onCompletion:)`: inline flow. The modifier injects the sessions, `\.primerCheckoutScope`, `\.diContainer` and `\.designTokens`.
- `PrimerCheckoutPresenter`: UIKit. It hosts `PrimerCheckout` in `PrimerSwiftUIBridgeViewController` and reports to `PrimerCheckoutPresenterDelegate`.
- `PrimerCardForm`, `PrimerPaymentMethods`, `PrimerVaultedPaymentMethods`: read `\.primerCardFormSession` or `\.primerSelectionSession`. Default slot bodies are in `Defaults/CardFormDefaults.swift` and `Defaults/PaymentMethodsDefaults.swift`.

## Folders
- `Scope/`: internal scope protocols and `PaymentMethodRegistry`, plus the public `PrimerCheckoutState` and `PrimerCheckoutTheme`.
- `Core/Data/`: the public `PrimerCardFormState` with its helper types, and the internal `PrimerApplePayState`.
- `PaymentMethods/<Method>/`: a `*PaymentMethod` registrar, most with a state struct.
- `Shipping/`: Apple Pay shipping. `Analytics/`: analytics events.
- `Internal/`: `DI`, `Navigation`, `Presentation` (`Default*Scope`, `Screens`, `Components`), `Domain` (interactors, repository protocols, models), `Data` (repository implementations, mappers), `Core/Validation`, `Tokens`, `Bridge`, `Accessibility`, `Services`, `UI`, `Constants`, `Utilities`.

## Dependency injection
`CheckoutSDKInitializer.initialize()` runs `ComposableContainer.configure()`, which registers with `container.register(T.self).asSingleton()/.asTransient().with { }` and publishes via `DIContainer.setContainer`. Code resolves via `await DIContainer.current` + `resolve`; views via `@Environment(\.diContainer)` + `resolveSync`. `cleanup()` calls `DIContainer.clearContainer()`.

`DefaultCheckoutScope.registerPaymentMethods()` runs the `*PaymentMethod` registrars into `PaymentMethodRegistry.shared`. `preloadPaymentMethodScopes()` caches a scope in `paymentMethodScopeCache` for each registered type whose `createScope` returns one.

## Navigation
`DefaultCheckoutScope.navigationState` (`CheckoutNavigationState`) drives screens. `updateNavigationState(_:)` sets it and mirrors it to `CheckoutNavigator` and `CheckoutCoordinator.navigationStack` (`CheckoutRoute`). `navigateBack()` returns via `navigationEvents`. `navigationStateStream` feeds `CheckoutScopeObserver` or `InlineFlowHost`, which build screens with `FlowScreenFactory.view(for:)`.

## State flow
A scope exposes `state: AsyncStream<State>`. `PrimerCardFormSession` and `PrimerSelectionSession` copy it to `@Published state`. `PrimerCardForm` slots receive the session; the method, item and submit slots of the other two views receive their own arguments. `PrimerCheckoutSession` maps `DefaultCheckoutScope.state` to `phase` and `onCompletion`.

## Theming
`PrimerCheckoutTheme` goes through `DesignTokensManager.applyTheme(_:)` and `fetchTokens(for:)` (PrimerResources `base.json`, plus `dark.json` in dark mode) to `DesignTokens` and `\.designTokens`.

## Tests and demos
- Tests: `Tests/Primer/CheckoutComponents/`.
- Demos: `Debug App/Sources/View Controllers/CheckoutComponents/Demos/`, listed in `DemoRegistry`. `DemoKeyContractTests` pins the keys.

# CheckoutComponents API Reference

Complete public API reference for the CheckoutComponents framework (iOS 15+).

---

## Entry Points

### PrimerCheckout (SwiftUI — managed modal)

Renders the SDK's default screens. To customize the UI, embed the composable views inline under `.primerCheckoutSession(_:theme:onCompletion:)`.

```swift
@available(iOS 15.0, *)
public struct PrimerCheckout: View {
  public init(
    clientToken: String,
    primerSettings: PrimerSettings = PrimerSettings(),
    primerTheme: PrimerCheckoutTheme = PrimerCheckoutTheme(),
    onCompletion: ((PrimerCheckoutState) -> Void)? = nil,
    onShippingAddressChange: ShippingAddressChangeHandler? = nil,
    onShippingOptionChange: ShippingOptionChangeHandler? = nil,
    onBeforePaymentCreate: BeforePaymentCreateHandler? = nil
  )
}
```

`onCompletion` receives `.failure` once per failed attempt, including a failed initialization, while the SDK error screen stays up for a retry. Then it receives `.success` or `.dismissed` at most once. A swipe that closes your own sheet before any payment or `onBeforePaymentCreate` call reports nothing. The same view presented again after a close starts a new checkout with its own outcome, unless the earlier payment still runs. `.success` arrives after the SDK success screen closes. Close your sheet on `.success` and `.dismissed`, not on `.failure`, unless `isErrorScreenEnabled` is `false`.

`onBeforePaymentCreate` is the same gate as `PrimerCheckoutSession.onBeforePaymentCreate`. Until you call the decision handler, the sheet can be swiped away only with `.gestures` in `dismissalMechanism`, and the swipe drops the decision and reports `.dismissed`. The decision drops as the swipe starts, so a swipe the shopper drags back drops it too, and the next pay tap asks you again. While the sheet opens its only method, which has no pay tap, and for a method that asks as it opens, such as a backend-driven one, a dragged-back swipe asks you again at once. To pass it together with `onCompletion`, label `onCompletion:` or use two trailing closures: `PrimerCheckout(clientToken: token) { state in } onBeforePaymentCreate: { _, decide in }`.

### PrimerCheckoutSession + modifier (SwiftUI — composable/inline)

```swift
@available(iOS 15.0, *)
@MainActor
public final class PrimerCheckoutSession: ObservableObject {
  public enum Phase: Equatable { case initializing, ready }
  @Published public private(set) var phase: Phase

  /// Amount, currency, order, line items, fees and customer. Non-nil from `.ready` onwards, and
  /// republished after each client-session update the SDK makes mid-checkout.
  @Published public private(set) var clientSession: PrimerClientSession?

  public var onBeforePaymentCreate: BeforePaymentCreateHandler?
  public var onShippingAddressChange: ShippingAddressChangeHandler?
  public var onShippingOptionChange: ShippingOptionChangeHandler?
  public var idempotencyKey: @Sendable () -> String?

  public init(
    clientToken: String,
    settings: PrimerSettings = PrimerSettings(),
    theme: PrimerCheckoutTheme = PrimerCheckoutTheme(),
    idempotencyKey: @escaping @Sendable () -> String? = { nil },
    onShippingAddressChange: ShippingAddressChangeHandler? = nil,
    onShippingOptionChange: ShippingOptionChangeHandler? = nil
  )

  // Lifecycle. The modifier calls `start()` on appear and `cancel()` when its view leaves the
  // hierarchy (not on a tab switch or a push over it), so you only call these yourself when you
  // drive the session by hand.
  public func start() async
  public func refresh() async
  public func cancel()

  // Sub-sessions, non-nil once `phase == .ready`. Cached, so repeated reads return the same object.
  public var cardForm: PrimerCardFormSession? { get }
  public var selection: PrimerSelectionSession? { get }

  /// Formats minor units with the client session's currency and `PrimerSettings.localeData`.
  /// Returns nil before `.ready`.
  public func formatAmount(_ amountInMinorUnits: Int) -> String?
}

// Wire into view hierarchy:
extension View {
  func primerCheckoutSession(
    _ session: PrimerCheckoutSession,
    theme: PrimerCheckoutTheme? = nil,
    onCompletion: ((PrimerCheckoutState) -> Void)? = nil
  ) -> some View
}
```

`theme` overrides the one the session was built with and re-themes on every change, so an app
that switches appearance at runtime does not have to rebuild the session.

**Usage:**
```swift
@StateObject private var session = PrimerCheckoutSession(clientToken: token)

ScrollView {
    PrimerCardForm()
    PrimerPaymentMethods()
}
.primerCheckoutSession(session) { state in handle(state) }
```

### Composable Views

Composable views resolve their session from the environment and expose `@ViewBuilder` slots.

#### PrimerCardForm

Three slots: `cardDetails`, `billingAddress`, `submitButton` — each `(PrimerCardFormSession) -> some View`. Defaults: `CardFormDefaults.cardDetails/billingAddress/submitButton`.

```swift
@available(iOS 15.0, *)
public struct PrimerCardForm<CardDetails: View, Billing: View, Submit: View>: View {
  public init(
    @ViewBuilder cardDetails: @escaping (PrimerCardFormSession) -> CardDetails
      = { CardFormDefaults.cardDetails($0) },
    @ViewBuilder billingAddress: @escaping (PrimerCardFormSession) -> Billing
      = { CardFormDefaults.billingAddress($0) },
    @ViewBuilder submitButton: @escaping (PrimerCardFormSession) -> Submit
      = { CardFormDefaults.submitButton($0) }
  )
}
```

#### PrimerPaymentMethods

Three slots: `header`, `method (CheckoutPaymentMethod, onSelect)`, `emptyState`. Defaults: `PaymentMethodsDefaults.header/method/emptyState`.

```swift
@available(iOS 15.0, *)
public struct PrimerPaymentMethods<Header: View, Method: View, Empty: View>: View {
  public init(
    @ViewBuilder header: @escaping (PrimerSelectionSession) -> Header
      = { PaymentMethodsDefaults.header($0) },
    @ViewBuilder method: @escaping (CheckoutPaymentMethod, @escaping () -> Void) -> Method
      = { PaymentMethodsDefaults.method($0, onSelect: $1) },
    @ViewBuilder emptyState: @escaping (PrimerSelectionSession) -> Empty
      = { PaymentMethodsDefaults.emptyState($0) }
  )
}
```

#### PrimerVaultedPaymentMethods

Three `AnyView`-erased slots: `header`, `item (method, isSelected, onSelect)`, `submitButton (isLoading, isEnabled, onSubmit)`. Defaults: `VaultedPaymentMethodsDefaults.header/item/submitButton`.

Renders the **selected** method only (the first saved one until the customer picks another), not the whole vault, and renders nothing when there are no saved methods. The default header's "Show all" opens the SDK's saved-methods screen — the only place a customer can delete a method. For a full inline list, iterate `PrimerSelectionSession.vaultedPaymentMethods` yourself.

The item slot marks; the submit slot pays. A card whose client session asks for CVV recapture
raises the SDK's own CVV screen on submit, so no slot has to make room for that field.

```swift
@available(iOS 15.0, *)
public struct PrimerVaultedPaymentMethods: View {
  public init(
    header: @escaping (PrimerSelectionSession) -> AnyView
      = { AnyView(VaultedPaymentMethodsDefaults.header($0)) },
    item: @escaping (VaultedMethod, _ isSelected: Bool, _ onSelect: @escaping () -> Void) -> AnyView
      = { AnyView(VaultedPaymentMethodsDefaults.item($0, isSelected: $1, onSelect: $2)) },
    submitButton: @escaping (_ isLoading: Bool, _ isEnabled: Bool, _ onSubmit: @escaping () -> Void) -> AnyView
      = { AnyView(VaultedPaymentMethodsDefaults.submitButton(isLoading: $0, isEnabled: $1, onSubmit: $2)) }
  )
}
```

### Defaults Namespaces

Pre-built slot bodies and per-field building blocks for recomposition.

- **`CardFormDefaults`**: `cardDetails`, `billingAddress`, `submitButton` + 13 field building blocks: `cardNumber`, `expiryDate`, `cvv`, `cardholderName`, `cardNetwork`, `countryCode`, `firstName`, `lastName`, `addressLine1`, `addressLine2`, `city`, `state`, `postalCode`. Each field building block self-hides unless its field is in `CardFormConfiguration.cardFields`/`billingFields`.
- **`PaymentMethodsDefaults`**: `header`, `method`, `emptyState`.
- **`VaultedPaymentMethodsDefaults`**: `header` (section title + "Show all"), `item`, `submitButton`.

### PrimerCheckoutPresenter (UIKit)

```swift
@available(iOS 15.0, *)
@objc public final class PrimerCheckoutPresenter: NSObject {
  public static let shared: PrimerCheckoutPresenter
  public weak var delegate: PrimerCheckoutPresenterDelegate?
  public static var isAvailable: Bool
  public static var isPresenting: Bool

  // Present checkout
  public static func presentCheckout(
    clientToken: String,
    from viewController: UIViewController,
    primerSettings: PrimerSettings,
    primerTheme: PrimerCheckoutTheme,
    completion: (() -> Void)? = nil,
    onShippingAddressChange: ShippingAddressChangeHandler? = nil,
    onShippingOptionChange: ShippingOptionChangeHandler? = nil,
    onBeforePaymentCreate: BeforePaymentCreateHandler? = nil
  )

  // Convenience overloads
  public static func presentCheckout(clientToken: String, from: UIViewController, completion: (() -> Void)? = nil)
  public static func presentCheckout(clientToken: String, from: UIViewController, primerSettings: PrimerSettings, completion: (() -> Void)? = nil, onShippingAddressChange: ShippingAddressChangeHandler? = nil, onShippingOptionChange: ShippingOptionChangeHandler? = nil, onBeforePaymentCreate: BeforePaymentCreateHandler? = nil)
  public static func presentCheckout(clientToken: String, primerSettings: PrimerSettings, completion: (() -> Void)? = nil, onShippingAddressChange: ShippingAddressChangeHandler? = nil, onShippingOptionChange: ShippingOptionChangeHandler? = nil, onBeforePaymentCreate: BeforePaymentCreateHandler? = nil)

  // Dismiss. `animated` has no effect: the dismissal is always animated.
  public static func dismiss(animated: Bool = true, completion: (() -> Void)? = nil)
}
```

`onBeforePaymentCreate` is the same gate as on `PrimerCheckoutSession`, on the overloads that take `primerSettings`. The `@objc` overloads do not have it. If the sheet closes before you call the decision handler, the decision drops and no payment starts. An answer while the shopper still drags the sheet can start the payment. Present your own UI for the decision from the top-most view controller, because the checkout sheet is already on screen.

### PrimerCheckoutPresenterDelegate

```swift
@available(iOS 15.0, *)
public protocol PrimerCheckoutPresenterDelegate: AnyObject {
  func primerCheckoutPresenterDidCompleteWithSuccess(_ result: PaymentResult)
  func primerCheckoutPresenterDidFailWithError(_ error: PrimerError, checkoutData: PrimerCheckoutData?)
  func primerCheckoutPresenterDidDismiss()
}
```

`primerCheckoutPresenterDidFailWithError` fires once per failed attempt, including a failed initialization. The sheet stays open while the SDK error screen offers a retry, and closes on the failure only when `isErrorScreenEnabled` is false. `primerCheckoutPresenterDidCompleteWithSuccess` fires when the checkout finishes with a payment. Check `status`, which can be `.pending` or `.failed`. `primerCheckoutPresenterDidDismiss` fires when the shopper or `dismiss()` closes the checkout without a success, but not when a failure closes the sheet. If a payment continues after the close, its outcome can still follow.

---

## Observable Sessions

The composable views communicate with the SDK through observable sessions injected by the `.primerCheckoutSession(_:theme:onCompletion:)` modifier.

### PrimerCardFormSession

Bridges the card-form scope into an observable object consumed by `PrimerCardForm`.

```swift
@available(iOS 15.0, *)
@MainActor
public final class PrimerCardFormSession: ObservableObject {
  @Published public private(set) var state: PrimerCardFormState

  // Mutation surface
  public func updateCardNumber(_ value: String)
  public func updateCvv(_ value: String)
  public func updateExpiryDate(_ value: String)
  public func updateCardholderName(_ value: String)
  public func updatePostalCode(_ value: String)
  public func updateCountryCode(_ value: String)
  public func updateCity(_ value: String)
  public func updateState(_ value: String)
  public func updateAddressLine1(_ value: String)
  public func updateAddressLine2(_ value: String)
  public func updateFirstName(_ value: String)
  public func updateLastName(_ value: String)
  public func selectCardNetwork(_ network: PrimerCardNetwork)
  public func setVaultOnSuccess(_ enabled: Bool) async throws
  public func submit()
  public func cancel()
}
```

`setVaultOnSuccess(_:)` updates the client session, so a shopper-facing "save card" control decides whether a successful payment saves the card. The client session needs a customer id. It matches Android's `PrimerCardFormController.setVaultOnSuccess`.

### PrimerSelectionSession

Bridges the payment-method selection scope into an observable object consumed by `PrimerPaymentMethods` and `PrimerVaultedPaymentMethods`.

```swift
@available(iOS 15.0, *)
@MainActor
public final class PrimerSelectionSession: ObservableObject {
  @Published public private(set) var state: PrimerPaymentMethodSelectionState

  /// Published, so a list you build yourself re-renders when the set changes. That covers
  /// `delete(_:)` and a delete made on the SDK's saved-methods screen.
  @Published public private(set) var vaultedPaymentMethods: [PrimerHeadlessUniversalCheckout.VaultedPaymentMethod]

  public func select(_ method: CheckoutPaymentMethod)
  public func cancel()

  /// Pays with a saved method. Call it from your pay button, not from a row tap.
  public func selectVaulted(_ method: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod)

  public func delete(_ method: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod) async throws
  public func showAll()
}
```

`select(_:)` starts the method's flow without the SDK list, matching Android's `PrimerPaymentMethodsController.select(method)`.
A method that cannot start opens no SDK screen and does not reach `onBeforePaymentCreate`; `onCompletion`
receives `.failure` instead: `unableToPresentPaymentMethod` for a method the session does not offer
or for Apple Pay on a device that cannot pay, `invalidMerchantIdentifier` for Apple Pay without
`applePayOptions`, `invalidValue(key: "urlScheme")` for PayPal without a valid `urlScheme`. In `PrimerCheckout`
the same check shows the error screen at once, without Retry, for a row tap or for the only method opening itself.
There Apple Pay on a device that cannot pay, listed only when it is the only method, opens "Apple Pay Unavailable".

`selectVaulted(_:)` is the pay verb, matching Android's `PrimerVaultedPaymentMethodsController.select(method)`.
It returns at once and the payment runs on. The outcome arrives through the modifier's
`onCompletion`. Keep which row looks selected in your own view state. A card that needs CVV
recapture raises the SDK's CVV screen first, and that screen finishes the payment.

While a payment is processing, `select(_:)`, `selectVaulted(_:)`, `showAll()`, `cancel()`, `PrimerCardFormSession.submit()`
and `PrimerCheckoutSession.refresh()` do nothing, so they cannot start a second payment or leave the processing screen.
An Apple Pay payment after authorization and an ACH payment after the mandate count as processing until they end,
also when the shopper swipes the sheet away.

A backend-driven method that the shopper swipes away does not count as processing, so another payment can start. Before
its pay request, the swipe cancels it and no payment is created. After it, the payment runs on, and `refresh()` does
nothing until it ends. `cancel()` does nothing either. But if a screen has asked for the shopper's input since the pay
request, `cancel()` ends the checkout with `.dismissed`. If the payment has shown no screen since its pay request and
needs one after the swipe, it ends there and reports no outcome, unless the shopper opened the method again. If it fails
while another payment runs or waits for your decision, or while another method is open, the SDK shows no error screen
and only `onCompletion` receives the failure. `refresh()` also does nothing while a backend-driven method is open.

When the shopper swipes a QR code away, closes it or goes back before the SDK sees their payment, the SDK stops polling
and that payment reports no outcome.

---

## State Types

### PrimerCheckoutState

```
initializing -> ready -> success | failure -> dismissed
```

`.ready` carries a snapshot taken when the checkout initializes, and again after `refresh()`. A
client-session update triggered mid-checkout (surcharge, billing address) does not re-emit it,
but `PrimerCheckoutSession.clientSession` follows it. When switching on this enum, include a
`default` case so future additions do not break the build.

```swift
public enum PrimerCheckoutState: Equatable {
  case initializing
  case ready(clientSession: PrimerClientSession)
  case success(PaymentResult)
  case dismissed
  case failure(PrimerError, checkoutData: PrimerCheckoutData? = nil)  // checkoutData: payment id + order id of a created payment. Can be nil even if a payment exists
}
```

### PrimerPaymentMethodSelectionState

```swift
public struct PrimerPaymentMethodSelectionState: Equatable {
  var paymentMethods: [CheckoutPaymentMethod]
  var isLoading: Bool
  var selectedPaymentMethod: CheckoutPaymentMethod?
  var searchQuery: String
  var filteredPaymentMethods: [CheckoutPaymentMethod]
  var error: String?
  var selectedVaultedPaymentMethod: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod?
  var isVaultPaymentLoading: Bool
  var isPaymentMethodsExpanded: Bool
}
```

### PrimerCardFormState

```swift
public struct PrimerCardFormState: Equatable {
  var configuration: CardFormConfiguration
  var data: FormData
  var fieldErrors: [FieldError]
  var isLoading: Bool
  var isValid: Bool
  var selectedCountry: PrimerCountry?
  var selectedNetwork: PrimerCardNetwork?
  var availableNetworks: [PrimerCardNetwork]
  var surchargeAmountRaw: Int?
  var surchargeAmount: String?
  public internal(set) var binData: PrimerBinData?
  var displayFields: [PrimerInputElementType]

  func hasError(for fieldType: PrimerInputElementType) -> Bool
  func errorMessage(for fieldType: PrimerInputElementType) -> String?
}
```

---

## Configuration

### PrimerCheckoutTheme

Design token overrides for the entire checkout UI.

```swift
public struct PrimerCheckoutTheme: Equatable {
  public init(
    colors: ColorOverrides? = nil,
    darkColors: ColorOverrides? = nil,
    radius: RadiusOverrides? = nil,
    spacing: SpacingOverrides? = nil,
    sizes: SizeOverrides? = nil,
    typography: TypographyOverrides? = nil,
    width: WidthOverrides? = nil
  )
}
```

**Override types**: `ColorOverrides`, `RadiusOverrides`, `SpacingOverrides`, `SizeOverrides`, `TypographyOverrides`, `WidthOverrides`. See `Scope/PrimerCheckoutTheme.swift` for all token names.

**Light and dark colours**: `colors` applies in light mode only. Dark mode reads `darkColors` alone, and each value left nil there takes Primer's dark default, not the matching `colors` value: a colour picked against white is a guess on a dark background. To keep a colour in dark mode, name it in `darkColors` too. `radius`, `spacing`, `sizes`, `typography` and `width` are colour-scheme independent and have no dark counterpart.

```swift
PrimerCheckoutTheme(
    colors: ColorOverrides(primerColorBrand: Color(red: 0.10, green: 0.14, blue: 0.49)),
    darkColors: ColorOverrides(primerColorBrand: Color(red: 0.55, green: 0.62, blue: 1.00))
)
```

---

## Data Types

### CheckoutPaymentMethod

```swift
public struct CheckoutPaymentMethod: Equatable, Identifiable {
  let id: String
  let type: String                  // e.g., "PAYMENT_CARD", "PAYPAL"
  let name: String                  // Display name
  let icon: UIImage?
  let surcharge: Int?               // Minor units
  let hasUnknownSurcharge: Bool
  let formattedSurcharge: String?
  let backgroundColor: UIColor?
  let buttonText: String?           // Custom button text (e.g., "Pay with Klarna")
  let textColor: UIColor?
  let borderColor: UIColor?
  let borderWidth: CGFloat?
  let cornerRadius: CGFloat?
}
```

### PrimerCountry

```swift
public struct PrimerCountry: Equatable, Identifiable {
  public var id: String { code }
  let code: String      // ISO 3166-1 alpha-2 (e.g., "US")
  let name: String      // Localized name
  let flag: String?     // Flag emoji
  let dialCode: String? // Dialing code
}
```

### FieldError

```swift
public struct FieldError: Equatable, Identifiable {
  public var id: PrimerInputElementType { fieldType }
  let fieldType: PrimerInputElementType
  let message: String
  let errorCode: String?
}
```

### CardFormConfiguration

```swift
public struct CardFormConfiguration: Equatable {
  let cardFields: [PrimerInputElementType]
  let billingFields: [PrimerInputElementType]
  let requiresBillingAddress: Bool
  var allFields: [PrimerInputElementType]
}
```

### FormData

```swift
public struct FormData: Equatable {
  subscript(fieldType: PrimerInputElementType) -> String { get set }
  var dictionary: [PrimerInputElementType: String]
}
```

### DismissalMechanism

```swift
public enum DismissalMechanism: String, Codable {
  case gestures = "GESTURES"       // Swipe-down dismissal
  case closeButton = "CLOSE_BUTTON" // Close/cancel button
}
```

Declared in `PrimerCore`, and passed to the SDK through `PrimerUIOptions`, not through
CheckoutComponents directly.

Without `.gestures`, the shopper cannot swipe away the `PrimerCheckoutPresenter` sheet, the sheet
you present `PrimerCheckout` in, or the inline session's sheet, on any screen. With `.gestures`,
the swipe is blocked only while a payment is processing, except while BLIK, MB WAY or OVO waits for
approval in the shopper's app. A swipe before `onBeforePaymentCreate` answers drops the decision.

### PaymentResult

Delivered by `PrimerCheckoutState.success` and by the presenter delegate.

```swift
public struct PaymentResult: Sendable, Equatable {
  public let paymentId: String
  public let status: PaymentStatus
  public let token: String?
  public let redirectUrl: String?
  public let errorMessage: String?
  public let amount: Int?
  public let currencyCode: String?
  public let paymentMethodType: String?
}

public enum PaymentStatus: Sendable {
  case pending
  case success
  case failed
}
```


---

## Express Checkout Shipping (Apple Pay)

Supply shipping options for the shopper's address while the Apple Pay sheet is open, and commit the
selection so Primer recomputes the authoritative total. Same handler names and payload shapes as
Android's `PrimerCheckoutController.onShippingAddressChange` / `onShippingOptionChange`.

```swift
@available(iOS 15.0, *)
public typealias ShippingAddressChangeHandler =
  @Sendable (_ change: PrimerShippingAddressChange) async throws -> [PrimerShippingOption]

@available(iOS 15.0, *)
public typealias ShippingOptionChangeHandler =
  @Sendable (_ change: PrimerShippingOptionChange) async throws -> Void

@available(iOS 15.0, *)
public struct PrimerShippingAddressChange: Sendable {
  public let paymentMethodType: String
  public let shippingAddress: PrimerAddress
}

@available(iOS 15.0, *)
public struct PrimerShippingOptionChange: Sendable {
  public let paymentMethodType: String
  public let selectedShippingOption: PrimerShippingOption
}

@available(iOS 15.0, *)
public struct PrimerShippingOption: Equatable, Sendable {
  public let id: String
  public let name: String
  public let description: String
  public let amount: Int    // minor units

  public init(id: String, name: String, description: String, amount: Int)
}
```

Rules:

- Both handlers must return within 20 seconds. A slower response fails the attempt and nothing is charged.
- `onShippingAddressChange` returning an empty list shows Apple Pay's "cannot deliver to this address" error in the sheet.
- `onShippingOptionChange` must `PATCH` `order.shipping.methodId` and `order.shipping.amount` on the client session from your backend. The SDK re-reads the session, checks the values match, and only then allows authorization.
- A SHIPPING checkout module without `callbackMode` always wins. The handlers are ignored in that case.
- The handlers turn shipping on in the sheet. No `PrimerApplePayOptions.ShippingOptions` are needed: the SDK asks for a postal address itself.
- With both handlers, the sheet shows the options and the selection is committed. With only `onShippingAddressChange`, the sheet shows no options and the SDK re-reads the total after each address. Without `onShippingAddressChange`, the legacy path runs.
- If a commit fails, the sheet stays open and shows the option the client session still holds.
- `shippingContactFields` still adds other fields, for example name or email.

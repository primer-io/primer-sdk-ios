# CheckoutComponents API Reference

Public API reference for the CheckoutComponents framework (iOS 15+). Covers the merchant entry points; declarations in the Swift source win where this file disagrees.

---

## Entry Points

### PrimerCheckout (SwiftUI — managed modal)

Renders the SDK's default screens. To customize the UI, embed the composable views inline under `.primerCheckoutSession(_:theme:onCompletion:)`.

```swift
@available(iOS 15.0, *)
@MainActor
public struct PrimerCheckout: View {
  public init(
    clientToken: String,
    primerSettings: PrimerSettings = PrimerSettings(),
    primerTheme: PrimerCheckoutTheme = PrimerCheckoutTheme(),
    onCompletion: ((PrimerCheckoutState) -> Void)? = nil,
    onShippingAddressChange: ShippingAddressChangeHandler? = nil,
    onShippingOptionChange: ShippingOptionChangeHandler? = nil
  )
}
```

`onCompletion` follows the session's contract. It receives `.failure` once per failed attempt, including a failed initialization, while the SDK error screen stays up for a retry. Then it receives `.success` or `.dismissed` exactly once. `.success` arrives after the SDK success screen closes. Close your sheet on `.success` and `.dismissed`, not on `.failure`.

### PrimerCheckoutSession + modifier (SwiftUI — composable/inline)

```swift
@available(iOS 15.0, *)
@MainActor
public final class PrimerCheckoutSession: ObservableObject {
  public enum Phase: Equatable { case initializing, ready }
  @Published public private(set) var phase: Phase

  /// Amount, currency, order, line items, fees and customer. Non-nil from `.ready` onwards.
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

  // Lifecycle. The modifier calls `start()` on appear and `cancel()` on disappear, so you
  // only call these yourself when you drive the session by hand.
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

@available(iOS 15.0, *)
public typealias BeforePaymentCreateHandler = @Sendable (_ data: PrimerCheckoutPaymentMethodData,
                                                        _ decisionHandler: @escaping (PrimerPaymentCreationDecision) -> Void) -> Void

// Wire into view hierarchy:
@available(iOS 15.0, *)
public extension View {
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

The modifier puts the sessions in the SwiftUI environment. Read them in your own views with
`@Environment(\.primerCheckoutSession)`, `@Environment(\.primerCardFormSession)` or
`@Environment(\.primerSelectionSession)`.

```swift
@available(iOS 15.0, *)
public extension EnvironmentValues {
  var primerCheckoutSession: PrimerCheckoutSession? { get set }
  var primerCardFormSession: PrimerCardFormSession? { get set }    // non-nil once the session is ready
  var primerSelectionSession: PrimerSelectionSession? { get set }
}
```

### Composable Views

Composable views resolve their session from the environment and expose `@ViewBuilder` slots.
Without a session in the environment, each view renders its namespace's `unavailable()` content.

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

Renders the **selected** method only (the first saved one until the customer picks another), not the whole vault, and renders nothing when there are no saved methods. The default header's "Show all" opens the SDK's saved-methods screen — the only built-in place a customer can delete a method. For a full inline list, iterate `PrimerSelectionSession.vaultedPaymentMethods` yourself, and call `PrimerSelectionSession.delete(_:)` to remove one.

The item slot marks; the submit slot pays. A card whose client session asks for CVV recapture
raises the SDK's own CVV screen on submit, so no slot has to make room for that field.

```swift
@available(iOS 15.0, *)
public struct PrimerVaultedPaymentMethods: View {
  public typealias VaultedMethod = PrimerHeadlessUniversalCheckout.VaultedPaymentMethod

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

- **`CardFormDefaults`**: `cardDetails`, `billingAddress`, `submitButton`, `unavailable()` + 13 field building blocks: `cardNumber`, `expiryDate`, `cvv`, `cardholderName`, `cardNetwork`, `countryCode`, `firstName`, `lastName`, `addressLine1`, `addressLine2`, `city`, `state`, `postalCode`. Each field building block except `cardNetwork` renders nothing unless its field is in `CardFormConfiguration.cardFields`/`billingFields`. `cardNetwork` renders only when more than one network is available.
- **`PaymentMethodsDefaults`**: `header`, `method`, `emptyState`, `unavailable()`.
- **`VaultedPaymentMethodsDefaults`**: `header` (section title + "Show all"), `item`, `submitButton`, `unavailable()`.

`unavailable()` is what the composable views render when no session is in the environment.

The `CardFormDefaults` and `PaymentMethodsDefaults` functions return public view types, so a slot
can return them as they are. These types have no public initializer; get them from the functions.
The `VaultedPaymentMethodsDefaults` functions and every `unavailable()` return `some View`.

```swift
@available(iOS 15.0, *)
public enum CardFormDefaults {
  public static func cardDetails(_ session: PrimerCardFormSession) -> CardDetailsContent
  public static func billingAddress(_ session: PrimerCardFormSession) -> BillingAddressContent
  public static func submitButton(_ session: PrimerCardFormSession) -> CardSubmitButton
  public static func unavailable() -> some View
  public static func cardNetwork(_ session: PrimerCardFormSession) -> CardNetworkFieldContent
  // The other 12 field building blocks have this shape:
  public static func cardNumber(_ session: PrimerCardFormSession) -> CardFieldContent
}

@available(iOS 15.0, *)
public enum PaymentMethodsDefaults {
  public static func header(_ session: PrimerSelectionSession) -> PaymentMethodsHeaderContent
  public static func method(_ method: CheckoutPaymentMethod, onSelect: @escaping () -> Void) -> PaymentMethodRowContent
  public static func emptyState(_ session: PrimerSelectionSession) -> PaymentMethodsEmptyContent
  public static func unavailable() -> some View
}

@available(iOS 15.0, *)
public enum VaultedPaymentMethodsDefaults {
  public static func header(_ session: PrimerSelectionSession) -> some View
  public static func item(_ method: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod, isSelected: Bool, onSelect: @escaping () -> Void) -> some View
  public static func submitButton(isLoading: Bool, isEnabled: Bool, onSubmit: @escaping () -> Void) -> some View
  public static func unavailable() -> some View
}

// Return types, all `@available(iOS 15.0, *) public struct ...: View`:
// CardDetailsContent, BillingAddressContent, CardFieldContent, CardNetworkFieldContent, CardSubmitButton,
// PaymentMethodsHeaderContent, PaymentMethodRowContent, PaymentMethodsEmptyContent
```

### PrimerCheckoutPresenter (UIKit)

```swift
@available(iOS 15.0, *)
@MainActor
@objc public final class PrimerCheckoutPresenter: NSObject {
  @objc public static let shared: PrimerCheckoutPresenter
  public weak var delegate: PrimerCheckoutPresenterDelegate?
  @objc public static var isAvailable: Bool { get }
  @objc public static var isPresenting: Bool { get }

  // Present checkout
  public static func presentCheckout(
    clientToken: String,
    from viewController: UIViewController,
    primerSettings: PrimerSettings,
    primerTheme: PrimerCheckoutTheme,
    completion: (() -> Void)? = nil,
    onShippingAddressChange: ShippingAddressChangeHandler? = nil,
    onShippingOptionChange: ShippingOptionChangeHandler? = nil
  )

  // Convenience overloads
  @objc public static func presentCheckout(clientToken: String, completion: (() -> Void)? = nil)
  @objc public static func presentCheckout(clientToken: String, from viewController: UIViewController, completion: (() -> Void)? = nil)
  public static func presentCheckout(clientToken: String, from viewController: UIViewController, primerSettings: PrimerSettings, completion: (() -> Void)? = nil, onShippingAddressChange: ShippingAddressChangeHandler? = nil, onShippingOptionChange: ShippingOptionChangeHandler? = nil)
  public static func presentCheckout(clientToken: String, primerSettings: PrimerSettings, completion: (() -> Void)? = nil, onShippingAddressChange: ShippingAddressChangeHandler? = nil, onShippingOptionChange: ShippingOptionChangeHandler? = nil)

  // Dismiss
  @objc public static func dismiss(animated: Bool = true, completion: (() -> Void)? = nil)
}
```

The overloads without `from:` find the top view controller themselves. When there is none, they call
`primerCheckoutPresenterDidFailWithError` and present nothing. The overloads without `primerSettings`
use `PrimerSettings.current`.

### PrimerCheckoutPresenterDelegate

```swift
@available(iOS 15.0, *)
public protocol PrimerCheckoutPresenterDelegate: AnyObject {
  func primerCheckoutPresenterDidCompleteWithSuccess(_ result: PaymentResult)
  func primerCheckoutPresenterDidFailWithError(_ error: PrimerError, checkoutData: PrimerCheckoutData?)
  func primerCheckoutPresenterDidDismiss()
}
```

`primerCheckoutPresenterDidFailWithError` fires once per failed attempt, including a failed initialization. The sheet stays open while the SDK error screen offers a retry, and closes on the failure only when `PrimerSettings.uiOptions.isErrorScreenEnabled` is false. Then `primerCheckoutPresenterDidCompleteWithSuccess` or `primerCheckoutPresenterDidDismiss` fires exactly once.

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

`setVaultOnSuccess(_:)` updates the client session, so a shopper-facing "save card" control decides whether a successful payment saves the card. The client session needs a customer id.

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

`selectVaulted(_:)` is the pay verb.
It returns at once and the payment runs on. The outcome arrives through the modifier's
`onCompletion`. Keep which row looks selected in your own view state. A card that needs CVV
recapture raises the SDK's CVV screen first, and that screen finishes the payment.

---

## State Types

### PrimerCheckoutState

```
onCompletion: failure* -> (success | dismissed)
```

`onCompletion` receives `.failure` once per failed attempt, then `.success` or `.dismissed` exactly
once. Under the `.primerCheckoutSession(_:theme:onCompletion:)` modifier, a failed initialization
ends the session, so nothing follows it. `PrimerCheckoutSession.cancel()` ends the session without
a call to `onCompletion`: the modifier calls it when its view disappears, and the next `start()`
begins a new sequence. `onCompletion` never receives `.initializing` or `.ready`.
For the client session, read `PrimerCheckoutSession.clientSession` and `PrimerCheckoutSession.phase`.
`clientSession` is set when the checkout initializes, and again after `refresh()`. A client-session
update triggered mid-checkout (surcharge, billing address) does not refresh it.
When switching on this enum, include a `default` case so future additions do not break the build.

```swift
@available(iOS 15.0, *)
public enum PrimerCheckoutState: Equatable {
  case initializing
  case ready(clientSession: PrimerClientSession)
  case success(PaymentResult)
  case dismissed
  case failure(PrimerError, checkoutData: PrimerCheckoutData? = nil)  // checkoutData: payment id + order id when a payment was created
}
```

### PrimerPaymentMethodSelectionState

```swift
@available(iOS 15.0, *)
public struct PrimerPaymentMethodSelectionState: Equatable {
  public internal(set) var paymentMethods: [CheckoutPaymentMethod]
  public internal(set) var isLoading: Bool
  public internal(set) var selectedPaymentMethod: CheckoutPaymentMethod?
  public internal(set) var searchQuery: String
  public internal(set) var filteredPaymentMethods: [CheckoutPaymentMethod]
  public internal(set) var error: String?
  public internal(set) var selectedVaultedPaymentMethod: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod?
  public internal(set) var isVaultPaymentLoading: Bool
  public internal(set) var isPaymentMethodsExpanded: Bool

  public init(
    paymentMethods: [CheckoutPaymentMethod] = [],
    isLoading: Bool = false,
    selectedPaymentMethod: CheckoutPaymentMethod? = nil,
    searchQuery: String = "",
    filteredPaymentMethods: [CheckoutPaymentMethod] = [],
    error: String? = nil,
    selectedVaultedPaymentMethod: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod? = nil,
    isVaultPaymentLoading: Bool = false,
    isPaymentMethodsExpanded: Bool = true
  )
}
```

### PrimerCardFormState

```swift
@available(iOS 15.0, *)
public struct PrimerCardFormState: Equatable {
  public internal(set) var configuration: CardFormConfiguration
  public internal(set) var data: FormData
  public internal(set) var fieldErrors: [FieldError]
  public internal(set) var isLoading: Bool
  public internal(set) var isValid: Bool
  public internal(set) var selectedCountry: PrimerCountry?
  public internal(set) var selectedNetwork: PrimerCardNetwork?
  public internal(set) var availableNetworks: [PrimerCardNetwork]
  public internal(set) var surchargeAmountRaw: Int?
  public internal(set) var surchargeAmount: String?
  public internal(set) var binData: PrimerBinData?
  public var displayFields: [PrimerInputElementType] { get }

  public init(
    configuration: CardFormConfiguration = .default,
    data: FormData = FormData(),
    fieldErrors: [FieldError] = [],
    isLoading: Bool = false,
    isValid: Bool = false,
    selectedCountry: PrimerCountry? = nil,
    selectedNetwork: PrimerCardNetwork? = nil,
    availableNetworks: [PrimerCardNetwork] = [],
    surchargeAmountRaw: Int? = nil,
    surchargeAmount: String? = nil,
    binData: PrimerBinData? = nil
  )

  public func hasError(for fieldType: PrimerInputElementType) -> Bool
  public func errorMessage(for fieldType: PrimerInputElementType) -> String?
}
```

---

## Configuration

### PrimerCheckoutTheme

Design token overrides for the entire checkout UI.

```swift
@available(iOS 15.0, *)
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

**Override types**: `ColorOverrides`, `RadiusOverrides`, `SpacingOverrides`, `SizeOverrides`, `TypographyOverrides`, `WidthOverrides`. See `Scope/PrimerCheckoutTheme.swift` for all token names. `TypographyOverrides` takes one `TypographyOverrides.TypographyStyle` per text style, built with `public init(font: String? = nil, letterSpacing: CGFloat? = nil, weight: Font.Weight? = nil, size: CGFloat? = nil, lineHeight: CGFloat? = nil)`.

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
@available(iOS 15.0, *)
public struct CheckoutPaymentMethod: Equatable, Identifiable {
  public let id: String
  public let type: String                  // e.g., "PAYMENT_CARD", "PAYPAL"
  public let name: String                  // Display name
  public let icon: UIImage?
  public let surcharge: Int?               // Minor units
  public let hasUnknownSurcharge: Bool
  public let formattedSurcharge: String?
  public let backgroundColor: UIColor?
  public let buttonText: String?           // Custom button text (e.g., "Pay with Klarna")
  public let textColor: UIColor?
  public let borderColor: UIColor?
  public let borderWidth: CGFloat?
  public let cornerRadius: CGFloat?

  public init(
    id: String,
    type: String,
    name: String,
    icon: UIImage? = nil,
    surcharge: Int? = nil,
    hasUnknownSurcharge: Bool = false,
    formattedSurcharge: String? = nil,
    backgroundColor: UIColor? = nil,
    buttonText: String? = nil,
    textColor: UIColor? = nil,
    borderColor: UIColor? = nil,
    borderWidth: CGFloat? = nil,
    cornerRadius: CGFloat? = nil
  )
}
```

### PrimerCountry

```swift
@available(iOS 15.0, *)
public struct PrimerCountry: Equatable, Identifiable {
  public var id: String { code }
  public let code: String      // ISO 3166-1 alpha-2 (e.g., "US")
  public let name: String      // Localized name
  public let flag: String?     // Flag emoji
  public let dialCode: String? // Dialing code

  public init(code: String, name: String, flag: String? = nil, dialCode: String? = nil)
}
```

### FieldError

```swift
@available(iOS 15.0, *)
public struct FieldError: Equatable, Identifiable {
  public var id: PrimerInputElementType { fieldType }
  public let fieldType: PrimerInputElementType
  public let message: String
  public let errorCode: String?

  public init(fieldType: PrimerInputElementType, message: String, errorCode: String? = nil)
}
```

### CardFormConfiguration

```swift
@available(iOS 15.0, *)
public struct CardFormConfiguration: Equatable {
  public let cardFields: [PrimerInputElementType]
  public let billingFields: [PrimerInputElementType]
  public let requiresBillingAddress: Bool
  public var allFields: [PrimerInputElementType] { get }   // cardFields + billingFields

  /// Card number, expiry date, CVV and cardholder name; no billing fields.
  public static let `default`: CardFormConfiguration

  public init(
    cardFields: [PrimerInputElementType],
    billingFields: [PrimerInputElementType] = [],
    requiresBillingAddress: Bool = false
  )
}
```

### FormData

```swift
@available(iOS 15.0, *)
public struct FormData: Equatable {
  public init()
  public init(_ data: [PrimerInputElementType: String])
  public subscript(fieldType: PrimerInputElementType) -> String { get set }  // "" when unset
  public var dictionary: [PrimerInputElementType: String] { get }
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

  public init(
    paymentId: String,
    status: PaymentStatus,
    token: String? = nil,
    redirectUrl: String? = nil,
    errorMessage: String? = nil,
    amount: Int? = nil,
    currencyCode: String? = nil,
    paymentMethodType: String? = nil
  )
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
selection so Primer recomputes the authoritative total.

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

  public init(paymentMethodType: String, shippingAddress: PrimerAddress)
}

@available(iOS 15.0, *)
public struct PrimerShippingOptionChange: Sendable {
  public let paymentMethodType: String
  public let selectedShippingOption: PrimerShippingOption

  public init(paymentMethodType: String, selectedShippingOption: PrimerShippingOption)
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

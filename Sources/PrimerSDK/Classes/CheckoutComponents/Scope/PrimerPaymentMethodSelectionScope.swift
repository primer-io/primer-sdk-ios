//
//  PrimerPaymentMethodSelectionScope.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

/// Scope interface for payment method selection screen interactions and customization.
@available(iOS 15.0, *)
@MainActor
protocol PrimerPaymentMethodSelectionScope: AnyObject {

  /// The current state of the payment method selection as an async stream.
  var state: AsyncStream<PrimerPaymentMethodSelectionState> { get }

  /// Controls how users can dismiss the checkout modal.
  var dismissalMechanism: [DismissalMechanism] { get }

  var requiresCvvInput: Bool { get }

  // MARK: - Navigation Methods

  /// Called when a payment method is selected by the user.
  /// - Parameter paymentMethod: The selected payment method.
  func onPaymentMethodSelected(paymentMethod: CheckoutPaymentMethod)

  func cancel()

  // MARK: - Vault Payment Methods

  /// Initiates payment with the currently selected vaulted payment method. Routes to the CVV
  /// recapture screen first when the client session asks for it.
  func payWithVaultedPaymentMethod() async

  /// Pays with the currently selected vaulted payment method and a recaptured CVV.
  /// - Parameter cvv: The CVV entered by the user
  func payWithVaultedPaymentMethodAndCvv(_ cvv: String) async

  /// Validates a CVV against the selected card's scheme.
  /// - Returns: `isValid`, plus an error message once the input can no longer become valid.
  func validateCvv(_ cvv: String) -> (isValid: Bool, errorMessage: String?)

  /// Navigates to the screen showing all vaulted payment methods.
  func showAllVaultedPaymentMethods()

  /// Expands the payment methods section to show all available payment methods.
  /// Called when user taps "Show other ways to pay" button.
  func showOtherWaysToPay()
}

/// Represents the current state of available payment methods and loading status.
@available(iOS 15.0, *)
public struct PrimerPaymentMethodSelectionState: Equatable {
  public internal(set) var paymentMethods: [CheckoutPaymentMethod] = []
  public internal(set) var isLoading: Bool = false
  public internal(set) var selectedPaymentMethod: CheckoutPaymentMethod?
  public internal(set) var searchQuery: String = ""
  public internal(set) var filteredPaymentMethods: [CheckoutPaymentMethod] = []
  public internal(set) var error: String?
  public internal(set) var selectedVaultedPaymentMethod: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod?
  public internal(set) var isVaultPaymentLoading: Bool = false

  // MARK: - Payment Methods Expansion State

  /// Whether the payment methods section is expanded (showing all methods).
  /// Default is true. Set to false when the customer picks a saved method.
  public internal(set) var isPaymentMethodsExpanded: Bool = true

  /// True while the merchant decides on the method picked from the list, so the SDK's own lists show loading.
  var isLaunchingPaymentMethod = false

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
  ) {
    self.paymentMethods = paymentMethods
    self.isLoading = isLoading
    self.selectedPaymentMethod = selectedPaymentMethod
    self.searchQuery = searchQuery
    self.filteredPaymentMethods = filteredPaymentMethods
    self.error = error
    self.selectedVaultedPaymentMethod = selectedVaultedPaymentMethod
    self.isVaultPaymentLoading = isVaultPaymentLoading
    self.isPaymentMethodsExpanded = isPaymentMethodsExpanded
  }

  public static func == (
    lhs: PrimerPaymentMethodSelectionState, rhs: PrimerPaymentMethodSelectionState
  ) -> Bool {
    lhs.paymentMethods == rhs.paymentMethods && lhs.isLoading == rhs.isLoading
      && lhs.selectedPaymentMethod == rhs.selectedPaymentMethod
      && lhs.searchQuery == rhs.searchQuery
      && lhs.filteredPaymentMethods == rhs.filteredPaymentMethods && lhs.error == rhs.error
      && lhs.selectedVaultedPaymentMethod?.id == rhs.selectedVaultedPaymentMethod?.id
      && lhs.isVaultPaymentLoading == rhs.isVaultPaymentLoading
      && lhs.isPaymentMethodsExpanded == rhs.isPaymentMethodsExpanded
      && lhs.isLaunchingPaymentMethod == rhs.isLaunchingPaymentMethod
  }
}

// MARK: - Payment Method Model

/// Represents a payment method available for selection in the checkout flow.
///
/// `CheckoutPaymentMethod` contains display information and metadata for payment methods
/// shown in the payment method selection screen. This includes the method's name, icon,
/// any applicable surcharges, and custom styling.
///
/// Use this struct when customizing the payment method selection UI or when handling
/// user selection events.
///
/// Example usage:
/// ```swift
/// for await state in selectionScope.state {
///     for method in state.paymentMethods {
///         print("\(method.name) - Surcharge: \(method.formattedSurcharge ?? "None")")
///     }
/// }
/// ```
@available(iOS 15.0, *)
public struct CheckoutPaymentMethod: Equatable, Identifiable {
  /// Unique identifier for this payment method instance.
  public let id: String

  /// The payment method type identifier (e.g., "PAYMENT_CARD", "PAYPAL", "APPLE_PAY").
  public let type: String

  /// Human-readable display name for the payment method.
  public let name: String

  /// Icon image to display for this payment method.
  public let icon: UIImage?

  /// Surcharge amount in minor currency units (e.g., cents), if applicable.
  public let surcharge: Int?

  /// Indicates whether the surcharge amount is unknown (e.g., varies by card network).
  public let hasUnknownSurcharge: Bool

  /// Pre-formatted surcharge string for display (e.g., "+ $0.50").
  public let formattedSurcharge: String?

  /// Custom background color for the payment method button.
  public let backgroundColor: UIColor?

  /// Custom button text from display metadata (e.g., "Pay with Klarna").
  public let buttonText: String?

  /// Custom text color for the payment method button.
  public let textColor: UIColor?

  /// Custom border color for the payment method button. The SDK's default row ignores it.
  public let borderColor: UIColor?

  /// Custom border width for the payment method button. The SDK's default row ignores it.
  public let borderWidth: CGFloat?

  /// Custom corner radius for the payment method button. The SDK's default row ignores it.
  public let cornerRadius: CGFloat?

  // Not public: the default row picks one backend version per button at render time;
  // `icon`, `backgroundColor`, `textColor` and `borderWidth` stay the public snapshot.
  var logoVariants: PrimerTheme.BaseImage?
  var backgroundColorVariants: PrimerTheme.BaseColors?
  var textColorVariants: PrimerTheme.BaseColors?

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
  ) {
    self.id = id
    self.type = type
    self.name = name
    self.icon = icon
    self.surcharge = surcharge
    self.hasUnknownSurcharge = hasUnknownSurcharge
    self.formattedSurcharge = formattedSurcharge
    self.backgroundColor = backgroundColor
    self.buttonText = buttonText
    self.textColor = textColor
    self.borderColor = borderColor
    self.borderWidth = borderWidth
    self.cornerRadius = cornerRadius
  }

  /// Compares two payment methods by identity and payment-relevant properties only.
  /// Intentionally excludes `icon`, `buttonText`, `textColor`, `borderColor`, `borderWidth`,
  /// and `cornerRadius` — these are display-only properties that should not trigger state
  /// change propagation.
  public static func == (lhs: CheckoutPaymentMethod, rhs: CheckoutPaymentMethod) -> Bool {
    lhs.id == rhs.id && lhs.type == rhs.type && lhs.name == rhs.name
      && lhs.surcharge == rhs.surcharge && lhs.hasUnknownSurcharge == rhs.hasUnknownSurcharge
      && lhs.formattedSurcharge == rhs.formattedSurcharge
      && sameColor(lhs.backgroundColor, rhs.backgroundColor)
  }

  /// Backend colours are dynamic, and two dynamic `UIColor`s never compare equal even for the same hex.
  private static func sameColor(_ lhs: UIColor?, _ rhs: UIColor?) -> Bool {
    guard let lhs, let rhs else { return lhs == nil && rhs == nil }
    return [UIUserInterfaceStyle.light, .dark].allSatisfy {
      let traits = UITraitCollection(userInterfaceStyle: $0)
      return lhs.resolvedColor(with: traits) == rhs.resolvedColor(with: traits)
    }
  }
}

//
//  ApplePayAuthorizationCoordinator.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Contacts
@preconcurrency import PassKit
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

/// Coordinator that handles `PKPaymentAuthorizationControllerDelegate` callbacks.
/// Bridges PassKit's delegate pattern to async/await, and drives Express Checkout shipping while the
/// sheet is open.
@available(iOS 15.0, *)
@MainActor
final class ApplePayAuthorizationCoordinator: NSObject, PKPaymentAuthorizationControllerDelegate, LogReporter {

  private var authorizationContinuation: CheckedContinuation<PKPayment, Error>?
  private var onAuthorize: (@MainActor () -> Void)?
  private var isCancelled = true
  private var didTimeout = false
  private var isStopped = false
  private var sheet: PKPaymentAuthorizationController?
  private let shippingSession: ApplePayShippingSession?
  /// The options the sheet opened with. A contact update that omits them clears the sheet's shipping
  /// list, so the legacy path has to resend them on every address change.
  private var requestShippingMethods: [PKShippingMethod] = []
  /// Writes the legacy-mode shipping changes. Without it nothing is written.
  var clientSessionActions: ClientSessionActionsProtocol?

  init(shippingSession: ApplePayShippingSession? = nil) {
    self.shippingSession = shippingSession
  }

  /// - Parameter onAuthorize: runs when the shopper authorizes, before the sheet closes and this returns.
  func authorize(
    with request: ApplePayRequest,
    presentationManager: ApplePayPresenting,
    onAuthorize: @escaping @MainActor () -> Void = {}
  ) async throws -> PKPayment {
    guard !isStopped else { throw cancelledError }
    requestShippingMethods = request.shippingMethods ?? []
    self.onAuthorize = onAuthorize

    return try await withCheckedThrowingContinuation { continuation in
      self.authorizationContinuation = continuation
      self.isCancelled = true
      self.didTimeout = false

      Task { @MainActor in
        do {
          let sheet = try await presentationManager.present(withRequest: request, delegate: self)
          self.sheet = sheet
          // A stop that came while the sheet opened found nothing to close.
          if self.isStopped { self.closeSheet() }
        } catch {
          self.authorizationContinuation?.resume(throwing: error)
          self.authorizationContinuation = nil
        }
      }
    }
  }

  /// Closes the open sheet and ends the wait with a cancellation, for a checkout that left before the shopper authorized.
  /// An authorization that still arrives fails in the sheet and creates nothing.
  func stop() {
    isStopped = true
    // Once the shopper authorized, the continuation is gone and the payment completes.
    guard let continuation = authorizationContinuation else { return }
    authorizationContinuation = nil
    closeSheet()
    continuation.resume(throwing: cancelledError)
  }

  private var cancelledError: PrimerError {
    .cancelled(paymentMethodType: PrimerPaymentMethodType.applePay.rawValue)
  }

  private func closeSheet() {
    sheet?.dismiss(completion: nil)
    sheet = nil
  }

  // MARK: - PKPaymentAuthorizationControllerDelegate

  func paymentAuthorizationControllerDidFinish(_ controller: PKPaymentAuthorizationController) {
    controller.dismiss(completion: nil)
    sheet = nil

    if isCancelled {
      authorizationContinuation?.resume(throwing: cancelledError)
      authorizationContinuation = nil
    } else if didTimeout {
      let error = PrimerError.applePayTimedOut()
      authorizationContinuation?.resume(throwing: error)
      authorizationContinuation = nil
    }
  }

  func paymentAuthorizationController(
    _ controller: PKPaymentAuthorizationController,
    didAuthorizePayment payment: PKPayment,
    handler completion: @escaping (PKPaymentAuthorizationResult) -> Void
  ) {
    guard !isStopped else {
      completion(PKPaymentAuthorizationResult(status: .failure, errors: nil))
      controller.dismiss(completion: nil)
      return
    }
    isCancelled = false
    // Tokenization runs after dismissal, so an unverified shipping commit has to fail the sheet here.
    do {
      try shippingSession?.requireVerifiedCommit(selectedOptionId: payment.shippingMethod?.identifier)
    } catch {
      logger.error(message: "Apple Pay authorization blocked: \(error.localizedDescription)")
      completion(PKPaymentAuthorizationResult(status: .failure, errors: [error]))
      let continuation = authorizationContinuation
      authorizationContinuation = nil
      controller.dismiss { continuation?.resume(throwing: error) }
      return
    }

    didTimeout = false
    onAuthorize?()
    completion(PKPaymentAuthorizationResult(status: .success, errors: nil))

    // Capture and clear continuation before dismiss to avoid @MainActor access in @Sendable closure
    let continuation = authorizationContinuation
    authorizationContinuation = nil
    controller.dismiss { continuation?.resume(returning: payment) }
  }

  func paymentAuthorizationController(
    _: PKPaymentAuthorizationController,
    didSelectShippingContact contact: PKContact
  ) async -> PKPaymentRequestShippingContactUpdate {
    guard let shippingSession, shippingSession.mode != .legacy else {
      let error = await writeLegacyShipping(ApplePayContactActions.sheetShippingAddress(of: contact))
      let methods = ApplePayRequestBuilder.legacyShippingMethods()
      // As Drop-in does: an address without options must not authorize when the merchant requires one.
      let unserviceable = error == nil && methods?.isEmpty != false && Self.requiresShippingMethod
      return withMerchantTokenRequests(PKPaymentRequestShippingContactUpdate(
        errors: unserviceable ? [PKPaymentError(.shippingAddressUnserviceableError)] : error.map { [$0] },
        paymentSummaryItems: currentSummaryItems(),
        shippingMethods: unserviceable ? [] : methods ?? requestShippingMethods
      ))
    }

    do {
      try await shippingSession.handleShippingAddressChange(Self.address(from: contact))

      if shippingSession.isAddressUnserviceable {
        return withMerchantTokenRequests(PKPaymentRequestShippingContactUpdate(
          errors: [PKPaymentError(.shippingAddressUnserviceableError)],
          paymentSummaryItems: currentSummaryItems(),
          shippingMethods: []
        ))
      }

      return withMerchantTokenRequests(PKPaymentRequestShippingContactUpdate(
        errors: nil,
        paymentSummaryItems: currentSummaryItems(),
        shippingMethods: ApplePayRequestBuilder.shippingMethods(from: shippingSession.options)
      ))
    } catch {
      logger.error(message: "Apple Pay shipping address change failed: \(error.localizedDescription)")
      // An in-sheet error keeps the session alive so the shopper can correct the address, rather than
      // tearing the sheet down on a merchant-side hiccup.
      return withMerchantTokenRequests(PKPaymentRequestShippingContactUpdate(
        errors: [error],
        paymentSummaryItems: currentSummaryItems(),
        shippingMethods: ApplePayRequestBuilder.shippingMethods(from: shippingSession.options)
      ))
    }
  }

  func paymentAuthorizationController(
    _: PKPaymentAuthorizationController,
    didSelectShippingMethod shippingMethod: PKShippingMethod
  ) async -> PKPaymentRequestShippingMethodUpdate {
    guard let shippingSession, shippingSession.mode == .callbacks else {
      let error = await writeLegacyShipping(shippingMethod.identifier.map {
        .selectShippingMethodActionWithParameters(["shipping_method_id": $0])
      })
      let update = withMerchantTokenRequests(PKPaymentRequestShippingMethodUpdate(paymentSummaryItems: currentSummaryItems()))
      // Apple keeps the shopper's pick selected unless the list comes back with the held option first.
      if error != nil { update.shippingMethods = ApplePayRequestBuilder.legacyShippingMethods() ?? requestShippingMethods }
      return update
    }

    do {
      try await shippingSession.handleShippingOptionChange(optionId: shippingMethod.identifier)
      return withMerchantTokenRequests(PKPaymentRequestShippingMethodUpdate(paymentSummaryItems: currentSummaryItems()))
    } catch {
      logger.error(message: "Apple Pay shipping option change failed: \(error.localizedDescription)")
      // A failed update makes Apple close the sheet, so resend the options with the held one first.
      let update = withMerchantTokenRequests(PKPaymentRequestShippingMethodUpdate(paymentSummaryItems: currentSummaryItems()))
      update.shippingMethods = ApplePayRequestBuilder.shippingMethods(from: shippingSession.options)
      return update
    }
  }

  // MARK: - Helpers

  private static var requiresShippingMethod: Bool {
    PrimerSettings.current.paymentMethodOptions.applePayOptions?.shippingOptions?.requireShippingMethod == true
  }

  /// Legacy mode writes each shipping change, as Drop-in does, so the SHIPPING and tax modules price the
  /// open sheet. Returns the error of a failed write.
  private func writeLegacyShipping(_ action: ClientSession.Action?) async -> Error? {
    guard let action, let clientSessionActions, (shippingSession?.mode ?? .legacy) == .legacy else { return nil }
    do {
      try await clientSessionActions.dispatch(actions: [action])
      return nil
    } catch {
      logger.error(message: "Apple Pay \(action.type.rawValue) failed: \(error.localizedDescription)")
      return error
    }
  }

  /// Summary items as the client session stands now, so the sheet shows the total Primer recomputed
  /// after the merchant's commit.
  private func currentSummaryItems() -> [PKPaymentSummaryItem] {
    let mode = shippingSession?.mode ?? .legacy
    return ((try? ApplePayRequestBuilder.orderItems(mode: mode)) ?? []).map(\.applePayItem)
  }

  /// Re-read per update, because a shipping commit can change the billing amount the requests carry.
  private func withMerchantTokenRequests<Update: PKPaymentRequestUpdate>(
    _ makeUpdate: @autoclosure () -> Update
  ) -> Update {
    let update = makeUpdate()
    guard let options = ApplePayRequestBuilder.getApplePayOptions(), let currency = AppState.current.currency else {
      return update
    }
    do {
      try options.updatePKPaymentRequestUpdate(
        update,
        orderAmount: AppState.current.amount,
        currency: currency,
        descriptor: PrimerAPIConfigurationModule.apiConfiguration?.clientSession?.paymentMethod?.descriptor
      )
      return update
    } catch {
      logger.error(message: "Apple Pay update sent without merchant token requests: \(error.localizedDescription)")
      // A throw can leave the requests mapped before it on the update.
      return makeUpdate()
    }
  }

  /// Apple redacts the shipping contact until the payment is authorized, so most fields arrive nil.
  static func address(from contact: PKContact) -> PrimerAddress {
    let addressLines = contact.postalAddress?.street.components(separatedBy: "\n") ?? []
    return PrimerAddress(
      firstName: contact.name?.givenName,
      lastName: contact.name?.familyName,
      addressLine1: addressLines.first,
      addressLine2: addressLines.count > 1 ? addressLines[1] : nil,
      postalCode: contact.postalAddress?.postalCode,
      city: contact.postalAddress?.city,
      state: contact.postalAddress?.state,
      countryCode: contact.postalAddress?.isoCountryCode
    )
  }
}

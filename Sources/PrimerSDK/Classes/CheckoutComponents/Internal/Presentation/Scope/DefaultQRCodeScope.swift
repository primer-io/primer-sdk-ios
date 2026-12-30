//
//  DefaultQRCodeScope.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
@MainActor
final class DefaultQRCodeScope: PrimerQRCodeScope, ObservableObject, LogReporter {

  private(set) var presentationContext: PresentationContext
  var screen: QRCodeScreenComponent?

  var dismissalMechanism: [DismissalMechanism] {
    checkoutScope?.dismissalMechanism ?? []
  }

  var state: AsyncStream<PrimerQRCodeState> {
    AsyncStream { continuation in
      let task = Task { @MainActor in
        for await _ in $internalState.values {
          continuation.yield(internalState)
        }
        continuation.finish()
      }

      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }

  // MARK: - Private Properties

  private weak var checkoutScope: DefaultCheckoutScope?
  private let interactor: ProcessQRCodePaymentInteractor
  private let analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol?
  private let paymentMethodType: String

  @Published private var internalState = PrimerQRCodeState()

  private var paymentTask: Task<Void, Never>?
  private var hasStarted = false

  // MARK: - Initialization

  init(
    checkoutScope: DefaultCheckoutScope,
    presentationContext: PresentationContext = .fromPaymentSelection,
    interactor: ProcessQRCodePaymentInteractor,
    analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol? = nil,
    paymentMethodType: String
  ) {
    self.checkoutScope = checkoutScope
    self.presentationContext = presentationContext
    self.interactor = interactor
    self.analyticsInteractor = analyticsInteractor
    self.paymentMethodType = paymentMethodType
  }

  // MARK: - PrimerPaymentMethodScope Methods

  func start() {
    guard !hasStarted, paymentTask == nil else { return }
    hasStarted = true
    logger.debug(message: "QR code scope started")
    paymentTask = Task { [self] in
      await performPayment()
      // A stopped run already let go of its handle, which a newer run may hold now.
      if !Task.isCancelled { paymentTask = nil }
    }
  }

  /// Leaving the code stops its payment, as the Drop-in does when its QR screen goes away.
  func prepareForReentry() {
    guard !internalState.isCompletingPayment else { return }
    hasStarted = false
    stopPayment()
  }

  func checkoutDidClose() {
    stopPayment()
  }

  /// False once the shopper paid, as a close no longer stops the payment.
  var isPaymentRunning: Bool { paymentTask != nil && !internalState.isCompletingPayment }

  // No-op: QR code payments auto-submit via start()
  func submit() {}

  // The payment stops when the checkout really leaves the code, through `prepareForReentry()` or `checkoutDidClose()`.
  func cancel() {
    guard !internalState.isCompletingPayment else { return }
    logger.debug(message: "QR code payment cancelled")
    interactor.cancelPolling()
    checkoutScope?.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
  }

  // MARK: - Navigation Methods

  func onBack() {
    if presentationContext.shouldShowBackButton, !internalState.isCompletingPayment {
      prepareForReentry()
      checkoutScope?.checkoutNavigator.navigateBack()
    }
  }

  // MARK: - Private Methods

  private func stopPayment() {
    guard !internalState.isCompletingPayment else { return }
    interactor.cancelPolling()
    paymentTask?.cancel()
    paymentTask = nil
  }

  // Before the outcome, which navigation tracks only once the payment no longer completes.
  private func endCompletingPayment() {
    guard internalState.isCompletingPayment else { return }
    internalState.isCompletingPayment = false
    checkoutScope?.isCompletingPayment = false
  }

  private func performPayment() async {
    internalState.status = .loading

    do {
      do {
        try await checkoutScope?.invokeBeforePaymentCreate(paymentMethodType: paymentMethodType)
      } catch is CancellationError {
        // A refused run never paid, so picking the method again must start it.
        hasStarted = false
        return
      }
      // A stopped run creates no payment, shows no code and reports nothing, because the shopper left it.
      try Task.checkCancellation()

      // No SUBMITTED: the shopper pays outside the SDK, so only the outcome is seen.
      await analyticsInteractor?.trackProcessingStarted(paymentMethodType)
      let result: PaymentResult
      switch try await interactor.startPayment() {
      case let .requiresAction(paymentData):
        try Task.checkCancellation()
        internalState.qrCodeImageData = paymentData.qrCodeImageData
        internalState.status = .displaying
        result = try await PaymentFailure.attaching(paymentData.checkoutData) {
          try await interactor.pollAndComplete(
            statusUrl: paymentData.statusUrl,
            paymentId: paymentData.paymentId
          ) { [self] in
            // A poll sent before the shopper left does not resume the payment, and a resume cannot be stopped.
            try Task.checkCancellation()
            internalState.isCompletingPayment = true
            checkoutScope?.isCompletingPayment = true
          }
        }
      case let .completed(created):
        result = created
      }
      try Task.checkCancellation()

      endCompletingPayment()
      internalState.status = .success
      checkoutScope?.handlePaymentSuccess(result)
    } catch {
      endCompletingPayment()
      guard !Task.isCancelled else { return }
      let failure = PaymentFailure(unwrapping: error)
      if case .cancelled = failure.error {
        logger.debug(message: "QR code payment cancelled by user")
        checkoutScope?.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
        return
      }
      logger.error(message: "QR code payment failed: \(error.localizedDescription)")
      internalState.status = .failure(error.localizedDescription)
      checkoutScope?.handlePaymentError(failure.error, checkoutData: failure.checkoutData)
    }
  }
}

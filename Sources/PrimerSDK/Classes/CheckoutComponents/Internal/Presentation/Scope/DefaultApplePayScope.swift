//
//  DefaultApplePayScope.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@preconcurrency import PassKit
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
@MainActor
final class DefaultApplePayScope: PrimerApplePayScope, ObservableObject {

  @Published var structuredState: PrimerApplePayState

  var state: AsyncStream<PrimerApplePayState> {
    AsyncStream { continuation in
      let task = Task { [self] in
        continuation.yield(structuredState)

        for await _ in $structuredState.values {
          continuation.yield(structuredState)
        }
        continuation.finish()
      }

      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }

  var screen: ApplePayScreenComponent?
  var applePayButton: ApplePayButtonComponent?

  var dismissalMechanism: [DismissalMechanism] {
    checkoutScope?.dismissalMechanism ?? []
  }

  private(set) var presentationContext: PresentationContext = .fromPaymentSelection

  var isPresentable: Bool { applePayPresentationManager.isPresentable }

  private weak var checkoutScope: DefaultCheckoutScope?
  private var processPaymentInteractor: ProcessApplePayPaymentInteractor?
  let analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol?
  private let applePayPresentationManager: ApplePayPresenting
  private var authorizationCoordinator: ApplePayAuthorizationCoordinator?
  private(set) var paymentTask: Task<Void, Never>?
  private var isClosed = false

  private let clientSessionActionsFactory: () -> ClientSessionActionsProtocol
  private let applePayRequestFactory: (ApplePayShippingSession.Mode) throws -> ApplePayRequest
  private let authorizationCoordinatorFactory: @MainActor (ApplePayShippingSession) -> ApplePayAuthorizationCoordinator

  init(
    checkoutScope: DefaultCheckoutScope,
    presentationContext: PresentationContext = .fromPaymentSelection,
    analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol? = nil,
    applePayPresentationManager: ApplePayPresenting = ApplePayPresentationManager(),
    clientSessionActionsFactory: @escaping () -> ClientSessionActionsProtocol = { ClientSessionActionsModule() },
    applePayRequestFactory: @escaping (ApplePayShippingSession.Mode) throws -> ApplePayRequest = {
      try ApplePayRequestBuilder.build(mode: $0)
    },
    authorizationCoordinatorFactory: @MainActor @escaping (ApplePayShippingSession) -> ApplePayAuthorizationCoordinator = {
      ApplePayAuthorizationCoordinator(shippingSession: $0)
    }
  ) {
    self.checkoutScope = checkoutScope
    self.presentationContext = presentationContext
    self.analyticsInteractor = analyticsInteractor
    self.applePayPresentationManager = applePayPresentationManager
    self.clientSessionActionsFactory = clientSessionActionsFactory
    self.applePayRequestFactory = applePayRequestFactory
    self.authorizationCoordinatorFactory = authorizationCoordinatorFactory

    structuredState = applePayPresentationManager.isPresentable
      ? .available()
      : .unavailable(error: applePayPresentationManager.errorForDisplay.localizedDescription)

    Task { [self] in
      await setupInteractors()
    }
  }

  private func setupInteractors() async {
    do {
      guard let container = await DIContainer.current else {
        throw ContainerError.containerUnavailable
      }
      processPaymentInteractor = try await container.resolve(ProcessApplePayPaymentInteractor.self)
    } catch {
      // Interactor resolution failed - will be retried lazily during payment
    }
  }

  func start() {
    // A checkout presented again after a close keeps this scope, and picking or retrying must open the sheet.
    isClosed = false
    if applePayPresentationManager.isPresentable {
      structuredState = .available(
        buttonStyle: structuredState.buttonStyle,
        buttonType: structuredState.buttonType,
        cornerRadius: structuredState.cornerRadius
      )
    } else {
      structuredState = .unavailable(error: applePayPresentationManager.errorForDisplay.localizedDescription)
    }
  }

  func cancel() {
    paymentTask?.cancel()
    paymentTask = nil
    structuredState.isLoading = false
    checkoutScope?.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
  }

  deinit {
    paymentTask?.cancel()
  }

  func onBack() {
    if presentationContext.shouldShowBackButton {
      prepareForReentry()
      checkoutScope?.checkoutNavigator.navigateBack()
    }
  }

  func prepareForReentry() {
    stopBeforeAuthorization()
  }

  func checkoutDidClose() {
    isClosed = true
    stopBeforeAuthorization()
  }

  // Leaving before authorization must not open the sheet over another screen; an authorized payment completes.
  private func stopBeforeAuthorization() {
    guard checkoutScope?.isCompletingPayment != true else { return }
    // The task is flagged first, so the run that the open sheet's end releases sees that it was stopped.
    paymentTask?.cancel()
    authorizationCoordinator?.stop()
    structuredState.isLoading = false
  }

  func onDismiss() {
    // Closing would end the checkout as `.dismissed` while the authorized payment completes.
    guard checkoutScope?.isPaymentInProgress != true else { return }
    checkoutScope?.onDismiss()
  }

  func submit() {
    // The screen submits as it appears, which can come after the close.
    guard !isClosed, structuredState.isAvailable, !structuredState.isLoading else { return }

    // Set before the run starts, so a second call starts no other run and a stop is not undone.
    structuredState.isLoading = true
    paymentTask = Task { [self] in
      await performPayment()
    }
  }

  private func performPayment() async {
    var shippingSession: ApplePayShippingSession?
    ExpressCheckoutShippingLog.clearContext()
    // Runs after the payment log, which is sent synchronously and so still carries the attempt's flag.
    defer {
      shippingSession?.finish()
      ExpressCheckoutShippingLog.clearContext()
    }

    do {
      do {
        try await checkoutScope?.invokeBeforePaymentCreate(paymentMethodType: PrimerPaymentMethodType.applePay.rawValue)
      } catch is CancellationError {
        // A stop already reset the state, which a newer attempt may own by now.
        if !Task.isCancelled { structuredState.isLoading = false }
        return
      }

      let clientSessionActions = clientSessionActionsFactory()
      try await clientSessionActions.selectPaymentMethodIfNeeded(PrimerPaymentMethodType.applePay.rawValue, cardNetwork: nil)

      // Built per attempt: the option list, the commit and the gate must not survive a retry.
      let session = makeShippingSession()
      shippingSession = session
      let applePayRequest = try applePayRequestFactory(session.mode)

      let coordinator = authorizationCoordinatorFactory(session)
      coordinator.clientSessionActions = clientSessionActions

      // A checkout closed while the payment got ready opens no sheet, so the shopper cannot pay unseen.
      guard let state = checkoutScope?.currentState, state != .dismissed else {
        throw PrimerError.cancelled(paymentMethodType: PrimerPaymentMethodType.applePay.rawValue)
      }
      // A close, Back or swipe stopped it and reset the state, which a newer attempt may own by now.
      guard !Task.isCancelled else { return }
      // Only the run that opens the sheet holds the slot, so a stop reaches that sheet.
      authorizationCoordinator = coordinator
      defer { checkoutScope?.isCompletingPayment = false }
      // Set at authorization, before the sheet closes, so no close lands before the payment completes.
      let payment = try await coordinator.authorize(
        with: applePayRequest,
        presentationManager: applePayPresentationManager
      ) { [weak checkoutScope] in checkoutScope?.isCompletingPayment = true }
      let applePay = PrimerPaymentMethodType.applePay.rawValue
      await analyticsInteractor?.trackProcessingStarted(applePay)
      await analyticsInteractor?.trackSubmitted(applePay)

      // Before tokenization, so a failed write fails the attempt with nothing charged.
      for actions in ApplePayContactActions.requests(
        for: ApplePayContactActions.make(billingContact: payment.billingContact, shippingContact: payment.shippingContact),
        sessionHasCustomer: PrimerAPIConfigurationModule.apiConfiguration?.clientSession?.customer != nil
      ) {
        try await clientSessionActions.dispatch(actions: actions)
      }

      var interactor = processPaymentInteractor
      if interactor == nil {
        if let container = await DIContainer.current {
          interactor = try? await container.resolve(ProcessApplePayPaymentInteractor.self)
          processPaymentInteractor = interactor
        }
      }

      guard let interactor else {
        throw PrimerError.invalidArchitecture(
          description: "ProcessApplePayPaymentInteractor not initialized",
          recoverSuggestion: "Ensure proper SDK initialization"
        )
      }

      let result = try await interactor.execute(payment: payment)
      await handlePaymentSuccess(result)

    } catch let error as PrimerError {
      // A stopped run fails or cancels on its own, which must not touch the screen or the payment a newer attempt owns.
      guard !Task.isCancelled else { return }
      if case .cancelled = error {
        structuredState.isLoading = false
        checkoutScope?.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
        return
      }
      await handlePaymentError(error)

    } catch {
      guard !Task.isCancelled else { return }
      await handlePaymentError(error)
    }
  }

  private func makeShippingSession() -> ApplePayShippingSession {
    ApplePayShippingSession(
      mode: ApplePayShippingSession.resolveMode(
        checkoutModules: PrimerAPIConfigurationModule.apiConfiguration?.checkoutModules,
        hasAddressChangeHandler: checkoutScope?.onShippingAddressChange != nil,
        hasOptionChangeHandler: checkoutScope?.onShippingOptionChange != nil
      ),
      addressChangeProvider: { [weak checkoutScope] in checkoutScope?.onShippingAddressChange },
      optionChangeProvider: { [weak checkoutScope] in checkoutScope?.onShippingOptionChange }
    )
  }

  private func handlePaymentSuccess(_ result: PaymentResult) async {
    structuredState.isLoading = false

    guard let checkoutScope else { return }
    checkoutScope.handlePaymentSuccess(result)
  }

  private func handlePaymentError(_ error: Error) async {
    structuredState.isLoading = false

    let failure = PaymentFailure(unwrapping: error)

    guard let checkoutScope else { return }
    checkoutScope.handlePaymentError(failure.error, checkoutData: failure.checkoutData)
  }

  // swiftlint:disable identifier_name

  func PrimerApplePayButton(action: @escaping () -> Void) -> AnyView {
    AnyView(
      ApplePayButtonView(
        style: structuredState.buttonStyle,
        type: structuredState.buttonType,
        cornerRadius: structuredState.cornerRadius,
        action: action
      )
    )
  }

  // swiftlint:enable identifier_name
}

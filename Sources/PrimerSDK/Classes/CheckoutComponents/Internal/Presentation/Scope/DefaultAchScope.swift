//
//  DefaultAchScope.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI
import UIKit

@available(iOS 15.0, *)
@MainActor
final class DefaultAchScope: PrimerAchScope, ObservableObject, LogReporter {

  var screen: AchScreenComponent?
  var userDetailsScreen: AchScreenComponent?
  var mandateScreen: AchScreenComponent?
  var submitButton: AchButtonComponent?

  private(set) var presentationContext: PresentationContext
  private(set) var bankCollectorViewController: UIViewController?

  var dismissalMechanism: [DismissalMechanism] {
    checkoutScope?.dismissalMechanism ?? []
  }

  var state: AsyncStream<PrimerAchState> {
    AsyncStream { continuation in
      let task = Task { [self] in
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

  private weak var checkoutScope: DefaultCheckoutScope?
  private let processAchInteractor: ProcessAchPaymentInteractor
  private let analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol?

  @Published private var internalState = PrimerAchState()

  private var currentFirstName = ""
  private var currentLastName = ""
  private var currentEmailAddress = ""

  private var stripeData: AchStripeData?
  private var userDetailsTask: Task<Void, Never>?

  init(
    checkoutScope: DefaultCheckoutScope,
    presentationContext: PresentationContext = .fromPaymentSelection,
    processAchInteractor: ProcessAchPaymentInteractor,
    analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol? = nil
  ) {
    self.checkoutScope = checkoutScope
    self.presentationContext = presentationContext
    self.processAchInteractor = processAchInteractor
    self.analyticsInteractor = analyticsInteractor
  }

  func start() {
    logger.debug(message: "ACH scope started")
    Task { [self] in
      await loadInitialUserDetails()
    }
  }

  func submit() {
    submitUserDetails()
  }

  func cancel() {
    guard let checkoutScope else {
      logger.warn(message: "ACH checkout scope was deallocated during cancel")
      return
    }
    let returnToSelection = presentationContext.shouldShowBackButton
    // Without a list to return to, closing would end the checkout as `.dismissed` while the payment completes.
    guard returnToSelection || !checkoutScope.isPaymentInProgress else { return }
    logger.debug(message: "ACH payment cancelled")
    userDetailsTask?.cancel()
    // From the list, the close button after the mandate leaves the screen but not the payment.
    checkoutScope.cancelActivePaymentMethod(
      returnToSelection: returnToSelection,
      abandonsMethod: !checkoutScope.isPaymentInProgress
    )
  }

  /// Leaving the form stops its details save, so a save that lands later asks no merchant and creates no payment.
  func prepareForReentry() {
    userDetailsTask?.cancel()
  }

  func checkoutDidClose() {
    userDetailsTask?.cancel()
  }

  func updateFirstName(_ value: String) {
    currentFirstName = value
    validateAndUpdateState()
  }

  func updateLastName(_ value: String) {
    currentLastName = value
    validateAndUpdateState()
  }

  func updateEmailAddress(_ value: String) {
    currentEmailAddress = value
    validateAndUpdateState()
  }

  func submitUserDetails() {
    guard validateUserDetails() else {
      logger.warn(message: "Cannot submit user details: validation failed")
      return
    }
    guard internalState.step == .userDetailsCollection else {
      logger.warn(message: "Cannot submit user details in current step: \(internalState.step)")
      return
    }

    logger.debug(message: "Submitting ACH user details")

    let detailsState = internalState
    internalState = PrimerAchState(
      step: .loading,
      userDetails: internalState.userDetails,
      isSubmitEnabled: false
    )

    userDetailsTask = Task { [self] in
      await patchUserDetailsAndCreateBankCollector(restoringOnCancel: detailsState)
    }
  }

  func acceptMandate() {
    guard internalState.step == .mandateAcceptance else {
      logger.warn(message: "Cannot accept mandate in current step: \(internalState.step)")
      return
    }

    // The gate lets a marked ACH payment through, so another method's running payment stops it here.
    guard checkoutScope?.isPaymentInProgress != true else { return }

    logger.debug(message: "ACH mandate accepted")
    // Set on the tap, so no close lands before the payment starts.
    checkoutScope?.isCompletingPayment = true

    internalState = PrimerAchState(
      step: .processing,
      userDetails: internalState.userDetails,
      mandateText: internalState.mandateText,
      isSubmitEnabled: false
    )

    Task { [self] in
      defer { checkoutScope?.isCompletingPayment = false }
      await processPayment()
    }
  }

  func declineMandate() {
    logger.debug(message: "ACH mandate declined")
    guard let checkoutScope else {
      logger.warn(message: "ACH checkout scope was deallocated during mandate decline")
      return
    }
    // The debit completes once the mandate is accepted, so a decline before the screen changes must not end the checkout.
    guard !checkoutScope.isCompletingPayment else { return }
    // Declining the mandate is a deliberate user cancellation, not a payment failure.
    checkoutScope.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
  }

  func onBack() {
    guard presentationContext.shouldShowBackButton else { return }
    guard let checkoutScope else {
      logger.warn(message: "ACH checkout scope was deallocated during navigation back")
      return
    }
    prepareForReentry()
    checkoutScope.checkoutNavigator.navigateBack()
  }

  private func loadInitialUserDetails() async {
    // A retry reopens this cached scope, so a failure before the new payment must not report the old one.
    stripeData = nil
    internalState = PrimerAchState(step: .loading)

    do {
      try await processAchInteractor.validate()

      let userDetailsResult = try await processAchInteractor.loadUserDetails()

      currentFirstName = userDetailsResult.firstName
      currentLastName = userDetailsResult.lastName
      currentEmailAddress = userDetailsResult.emailAddress

      let userDetails = PrimerAchState.UserDetails(
        firstName: userDetailsResult.firstName,
        lastName: userDetailsResult.lastName,
        emailAddress: userDetailsResult.emailAddress
      )

      let isSubmitEnabled = validateCurrentFields()

      internalState = PrimerAchState(
        step: .userDetailsCollection,
        userDetails: userDetails,
        isSubmitEnabled: isSubmitEnabled
      )

      logger.debug(message: "ACH user details loaded successfully")
    } catch {
      handleError(error, context: "user details loading")
    }
  }

  private func validateAndUpdateState() {
    let isSubmitEnabled = validateCurrentFields()
    let fieldValidation = getFieldErrors()

    let userDetails = PrimerAchState.UserDetails(
      firstName: currentFirstName,
      lastName: currentLastName,
      emailAddress: currentEmailAddress
    )

    internalState = PrimerAchState(
      step: internalState.step,
      userDetails: userDetails,
      fieldValidation: fieldValidation,
      mandateText: internalState.mandateText,
      isSubmitEnabled: isSubmitEnabled
    )
  }

  private func validateUserDetails() -> Bool {
    validateCurrentFields()
  }

  private func validateCurrentFields() -> Bool {
    ACHUserDetailsCollectableData.firstName(currentFirstName).isValid
      && ACHUserDetailsCollectableData.lastName(currentLastName).isValid
      && ACHUserDetailsCollectableData.emailAddress(currentEmailAddress).isValid
  }

  private func getFieldErrors() -> PrimerAchState.FieldValidation? {
    var firstNameError: String?
    var lastNameError: String?
    var emailError: String?

    if !currentFirstName.isEmpty, !ACHUserDetailsCollectableData.firstName(currentFirstName).isValid {
      firstNameError = CheckoutComponentsStrings.firstNameErrorInvalid
    }

    if !currentLastName.isEmpty, !ACHUserDetailsCollectableData.lastName(currentLastName).isValid {
      lastNameError = CheckoutComponentsStrings.lastNameErrorInvalid
    }

    if !currentEmailAddress.isEmpty, !ACHUserDetailsCollectableData.emailAddress(currentEmailAddress).isValid {
      emailError = CheckoutComponentsStrings.emailErrorInvalid
    }

    if firstNameError == nil, lastNameError == nil, emailError == nil {
      return nil
    }

    return PrimerAchState.FieldValidation(
      firstNameError: firstNameError,
      lastNameError: lastNameError,
      emailError: emailError
    )
  }

  private func patchUserDetailsAndCreateBankCollector(restoringOnCancel detailsState: PrimerAchState) async {
    stripeData = nil
    guard checkoutScope != nil else {
      logger.warn(message: "ACH checkout scope was deallocated before patching user details")
      return
    }

    do {
      try await processAchInteractor.patchUserDetails(
        firstName: currentFirstName,
        lastName: currentLastName,
        emailAddress: currentEmailAddress
      )
    } catch {
      // A shopper who left while the details saved is not shown their failure.
      if !Task.isCancelled { handleError(error, context: "user details update") }
      return
    }
    // A stopped run ends here, again after the gate, and once more between tokenization and the payment.
    guard !Task.isCancelled else {
      return logger.debug(message: "ACH details saved after the shopper left, creating no payment")
    }

    do {
      guard let checkoutScope else {
        logger.warn(message: "ACH checkout scope was deallocated before payment creation")
        return
      }
      // After the details are on the session, as in Drop-in, and before the payment exists, so an abort leaves none.
      do {
        try await checkoutScope.invokeBeforePaymentCreate(paymentMethodType: PrimerPaymentMethodType.stripeAch.rawValue)
      } catch is CancellationError {
        internalState = detailsState
        return
      }
      try Task.checkCancellation()

      let stripeData: AchStripeData
      switch try await processAchInteractor.startPaymentAndGetStripeData() {
      case let .requiresAction(action):
        stripeData = action
      case let .completed(result):
        checkoutScope.handlePaymentSuccess(result)
        return
      }
      self.stripeData = stripeData

      let collectorVC = try await processAchInteractor.createBankCollector(
        firstName: currentFirstName,
        lastName: currentLastName,
        emailAddress: currentEmailAddress,
        clientSecret: stripeData.stripeClientSecret,
        delegate: self
      )

      bankCollectorViewController = collectorVC

      internalState = PrimerAchState(
        step: .bankAccountCollection,
        userDetails: PrimerAchState.UserDetails(firstName: currentFirstName, lastName: currentLastName, emailAddress: currentEmailAddress),
        isSubmitEnabled: false
      )

      logger.debug(message: "ACH bank collector created, transitioning to bank account collection")
    } catch {
      // The shopper left this run, so it reports nothing; any other failure still does.
      guard !isStopped(error) else { return }
      handleError(error, context: "payment creation and bank collector setup")
    }
  }

  private func isStopped(_ error: Error) -> Bool {
    guard Task.isCancelled else { return false }
    if case .cancelled = PaymentFailure(unwrapping: error).error { return true }
    return error is CancellationError
  }

  private func transitionToMandateAcceptance() async {
    do {
      let mandateResult = try await processAchInteractor.getMandateData()

      let mandateText: String
      if let fullText = mandateResult.fullMandateText {
        mandateText = fullText
      } else if let merchantName = mandateResult.templateMandateText {
        mandateText = CheckoutComponentsStrings.achMandateTemplate(merchantName: merchantName)
      } else {
        throw PrimerError.merchantError(message: "No mandate data available")
      }

      internalState = PrimerAchState(
        step: .mandateAcceptance,
        userDetails: internalState.userDetails,
        mandateText: mandateText,
        isSubmitEnabled: true
      )

      logger.debug(message: "ACH transitioned to mandate acceptance")
    } catch {
      handleError(error, context: "mandate loading")
    }
  }

  private func processPayment() async {
    guard let checkoutScope else {
      logger.warn(message: "ACH checkout scope was deallocated before payment processing")
      return
    }

    guard let stripeData else {
      handleError(
        PrimerError.invalidClientToken(reason: "Stripe data not available for payment completion"),
        context: "payment completion"
      )
      return
    }

    await analyticsInteractor?.trackProcessingStarted(PrimerPaymentMethodType.stripeAch.rawValue)
    await analyticsInteractor?.trackSubmitted(PrimerPaymentMethodType.stripeAch.rawValue)

    do {
      let result = try await processAchInteractor.completePayment(stripeData: stripeData)
      checkoutScope.handlePaymentSuccess(result)
    } catch {
      handleError(error, context: "payment completion")
    }
  }

  private func handleError(_ error: Error, context: String) {
    logger.error(message: "ACH \(context) failed: \(error.localizedDescription)")
    guard let checkoutScope else {
      logger.error(message: "ACH checkout scope was deallocated during \(context)")
      return
    }
    let failure = PaymentFailure(unwrapping: error)
    // A cancel reports no payment, like the other methods.
    let checkoutData: PrimerCheckoutData? = if case .cancelled = failure.error { nil } else { failure.checkoutData ?? stripeData?.checkoutData }
    checkoutScope.handlePaymentError(failure.error, checkoutData: checkoutData)
  }
}

@available(iOS 15.0, *)
extension DefaultAchScope: AchBankCollectorDelegate {

  func achBankCollectorDidSucceed(paymentId: String) {
    logger.debug(message: "ACH bank collector succeeded with paymentId: \(paymentId)")
    bankCollectorViewController = nil
    Task { @MainActor in
      await transitionToMandateAcceptance()
    }
  }

  func achBankCollectorDidCancel() {
    logger.debug(message: "ACH bank collector cancelled")
    bankCollectorViewController = nil
    guard let checkoutScope else {
      logger.error(message: "ACH checkout scope was deallocated during bank collector cancellation")
      return
    }
    // Dismissing the bank-selection sheet is a user cancellation, not a payment failure.
    checkoutScope.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
  }

  func achBankCollectorDidFail(error: PrimerError) {
    logger.error(message: "ACH bank collector failed: \(error.localizedDescription)")
    bankCollectorViewController = nil
    guard let checkoutScope else {
      logger.error(message: "ACH checkout scope was deallocated during bank collector failure")
      return
    }
    checkoutScope.handlePaymentError(error, checkoutData: stripeData?.checkoutData)
  }
}

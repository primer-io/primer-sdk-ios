//
//  DefaultFormRedirectScope.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
@MainActor
final class DefaultFormRedirectScope: PrimerFormRedirectScope, ObservableObject, LogReporter {

  private enum Constants {
    static let blikOtpLength = 6
    static let defaultDialCode = "+351"
    static let defaultCountryFlag = "🇵🇹"
    static let ovoDialCode = "+62"
    // The 2.53.1 OVO rule without the +62.
    static let ovoNationalNumberPattern = #"^8\d{8,10}$"#
  }

  let paymentMethodType: String

  private(set) var presentationContext: PresentationContext

  var dismissalMechanism: [DismissalMechanism] {
    checkoutScope?.dismissalMechanism ?? []
  }

  var state: AsyncStream<PrimerFormRedirectState> {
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

  var screen: FormRedirectScreenComponent?
  var formSection: FormRedirectFormSectionComponent?
  var submitButton: FormRedirectButtonComponent?
  var submitButtonText: String?

  private weak var checkoutScope: DefaultCheckoutScope?
  private let processPaymentInteractor: ProcessFormRedirectPaymentInteractor
  private let validationService: ValidationService
  private let analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol?

  @Published private var internalState = PrimerFormRedirectState()

  private var paymentTask: Task<Void, Never>?
  private var isResuming = false
  private var heldResume: CheckedContinuation<Void, Never>?
  private var isWaitHeld = false {
    didSet { if !isWaitHeld { heldResume?.resume(); heldResume = nil } }
  }
  private var hasStarted = false
  private var hasTrackedDetailsEntered = false

  init(
    paymentMethodType: String,
    checkoutScope: DefaultCheckoutScope? = nil,
    presentationContext: PresentationContext = .fromPaymentSelection,
    processPaymentInteractor: ProcessFormRedirectPaymentInteractor,
    validationService: ValidationService = DefaultValidationService(),
    analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol? = nil
  ) {
    self.paymentMethodType = paymentMethodType
    self.checkoutScope = checkoutScope
    self.presentationContext = presentationContext
    self.processPaymentInteractor = processPaymentInteractor
    self.validationService = validationService
    self.analyticsInteractor = analyticsInteractor
    configureFieldsForPaymentMethod()
  }

  func start() {
    guard !hasStarted else { return }
    hasStarted = true
    logger.debug(message: "Form redirect scope started for \(paymentMethodType)")

    Task {
      try? await ClientSessionActionsModule().selectPaymentMethodIfNeeded(paymentMethodType, cardNetwork: nil)
    }
  }

  func prepareForReentry() {
    hasStarted = false
  }

  func submit() {
    guard internalState.isSubmitEnabled else {
      logger.warn(message: "Submit called but form is not valid")
      return
    }
    guard paymentTask == nil else { return }

    paymentTask = Task {
      await performPayment()
      paymentTask = nil
    }
  }

  func cancel() {
    // The resume cannot be stopped, so a close tapped as the pending screen goes away does nothing.
    guard !isResuming else { return }
    logger.debug(message: "Form redirect payment cancelled")
    cancelPaymentProcessing()
    checkoutScope?.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
  }

  /// Also ends the wait for the shopper's app, because `cancelPaymentProcessing()` stops its run and its polling.
  func checkoutDidClose() {
    cancelPaymentProcessing()
  }

  var isAwaitingExternalCompletion: Bool { internalState.status == .awaitingExternalCompletion }

  /// A swipe or a closed checkout ends the wait for the shopper's app, as in the Drop-in. True when one was running.
  func endExternalCompletionWait() -> Bool {
    guard isAwaitingExternalCompletion else { return false }
    cancelPaymentProcessing()
    return true
  }

  /// A close starts with the swipe, but ends the wait only once it finished, so an approval in between waits for it:
  /// a finished close ends the wait without the resume, and a swipe the shopper drags back lets the payment go on.
  func holdExternalCompletionWait(_ isHeld: Bool) {
    isWaitHeld = isHeld && isAwaitingExternalCompletion
    logger.debug(message: "Close of the \(paymentMethodType) wait \(isHeld ? "started" : "dragged back"), held: \(isWaitHeld)")
  }

  // MARK: - Field Management

  func updateField(_ fieldType: PrimerFormFieldState.FieldType, value: String) {
    guard let index = internalState.fields.firstIndex(where: { $0.fieldType == fieldType }) else {
      logger.warn(message: "Field type \(fieldType) not found in state")
      return
    }

    let filteredValue = filterInput(value, for: fieldType)
    let validationResult = validateField(filteredValue, for: fieldType)

    internalState.fields[index].value = filteredValue
    internalState.fields[index].isValid = validationResult.isValid
    internalState.fields[index].errorMessage = validationResult.error

    if !hasTrackedDetailsEntered, internalState.fields.allSatisfy({ !$0.value.isEmpty }) {
      hasTrackedDetailsEntered = true
      Task { await analyticsInteractor?.trackDetailsEntered(paymentMethodType) }
    }
  }

  // MARK: - Navigation Methods

  func onBack() {
    if presentationContext.shouldShowBackButton {
      cancelPaymentProcessing()
      checkoutScope?.checkoutNavigator.navigateBack()
    }
  }

  // MARK: - Private Methods

  private func configureFieldsForPaymentMethod() {
    switch paymentMethodType {
    case PrimerPaymentMethodType.adyenBlik.rawValue:
      configureBlikField()

    case PrimerPaymentMethodType.adyenMBWay.rawValue:
      configureMBWayField()

    case PrimerPaymentMethodType.xenditOvo.rawValue:
      configureOvoField()

    default:
      logger.error(message: "Unsupported form redirect payment method type: \(paymentMethodType)")
      let errorMessage = "Unsupported payment method type: \(paymentMethodType)"
      internalState.status = .failure(errorMessage)
    }
  }

  private func configureBlikField() {
    let field = PrimerFormFieldState.blikOtpField()
    internalState.fields = [field]
    internalState.pendingMessage = CheckoutComponentsStrings.formRedirectBlikPendingMessage
  }

  private func configureMBWayField() {
    let countryCode = PrimerAPIConfigurationModule.apiConfiguration?.clientSession?.order?.countryCode

    let phoneData = CountryCode.phoneNumberCountryCodes.first {
      $0.code == countryCode?.rawValue
    }

    let dialCode = phoneData?.dialCode ?? Constants.defaultDialCode
    let flag = countryCode?.flag ?? Constants.defaultCountryFlag

    let field = PrimerFormFieldState.mbwayPhoneField(
      countryCodePrefix: "\(flag) \(dialCode)",
      dialCode: dialCode
    )

    internalState.fields = [field]
    internalState.pendingMessage = CheckoutComponentsStrings.formRedirectMBWayPendingMessage
  }

  // OVO takes Indonesian numbers only, so the prefix does not follow the order country.
  private func configureOvoField() {
    let dialCode = Constants.ovoDialCode
    internalState.fields = [.ovoPhoneField(countryCodePrefix: "\(CountryCode.id.flag) \(dialCode)", dialCode: dialCode)]
    internalState.pendingMessage = CheckoutComponentsStrings.formRedirectOvoPendingMessage
  }

  private var isOvo: Bool { paymentMethodType == PrimerPaymentMethodType.xenditOvo.rawValue }

  private func filterInput(_ input: String, for fieldType: PrimerFormFieldState.FieldType) -> String {
    let numericOnly = input.filter(\.isNumber)

    switch fieldType {
    case .otpCode:
      return String(numericOnly.prefix(Constants.blikOtpLength))

    case .phoneNumber:
      let national = nationalNumber(from: input, digits: numericOnly)
      return isOvo ? ovoNationalNumber(national) : national
    }
  }

  /// Indonesian mobile numbers start with 8, so a trunk 0 or a 62 typed without the plus is dropped.
  private func ovoNationalNumber(_ digits: String) -> String {
    guard let prefix = ["0", "62"].first(where: { digits.hasPrefix($0 + "8") }) else { return digits }
    return String(digits.dropFirst(prefix.count))
  }

  /// Submit prepends the session's dialling code, so a pasted number that carries the same one drops it here.
  private func nationalNumber(from input: String, digits: String) -> String {
    // Pasted text can start with a newline, an invisible direction mark or a bracket before the "+".
    let trimmed = String(String.UnicodeScalarView(input.unicodeScalars.drop {
      $0 != "+" && !CharacterSet.decimalDigits.contains($0)
    }))
    let dialDigits = (internalState.phoneField?.dialCode ?? "").filter(\.isNumber)
    guard !dialDigits.isEmpty, trimmed.hasPrefix("+") || trimmed.hasPrefix("00") else { return digits }
    let international = trimmed.hasPrefix("+") ? digits : String(digits.dropFirst(2))
    guard international.hasPrefix(dialDigits), international.count > dialDigits.count else { return digits }
    return String(international.dropFirst(dialDigits.count))
  }

  private func validateField(_ value: String, for fieldType: PrimerFormFieldState.FieldType) -> (isValid: Bool, error: String?) {
    guard !value.isEmpty else {
      return (false, nil)
    }

    // Submit button is disabled when invalid, so error messages are not needed
    guard !isOvo else {
      return (value.range(of: Constants.ovoNationalNumberPattern, options: .regularExpression) != nil, nil)
    }

    let inputType: PrimerInputElementType = switch fieldType {
    case .otpCode: .otp
    case .phoneNumber: .phoneNumber
    }

    let result = validationService.validateField(type: inputType, value: value)
    return (result.isValid, nil)
  }

  private func performPayment() async {
    logger.debug(message: "Starting form redirect payment for \(paymentMethodType)")

    internalState.status = .submitting
    defer {
      isResuming = false
      isWaitHeld = false
    }

    do {
      // The merchant gate runs before any navigation: `startProcessing()` presents the processing
      // screen, and UIKit drops merchant UI raised from the callback while that transition is live.
      do {
        try await checkoutScope?.invokeBeforePaymentCreate(paymentMethodType: paymentMethodType)
      } catch is CancellationError {
        internalState.status = .ready
        return
      }

      checkoutScope?.startProcessing(payingWith: self)

      let sessionInfo = try buildSessionInfo()

      await analyticsInteractor?.trackProcessingStarted(paymentMethodType)
      await analyticsInteractor?.trackSubmitted(paymentMethodType)

      let result = try await processPaymentInteractor.execute(
        paymentMethodType: paymentMethodType,
        sessionInfo: sessionInfo,
        onPollingStarted: { [self] in
          Task { @MainActor in
            internalState.status = .awaitingExternalCompletion
            // As in the Drop-in, a swipe ends the wait only when the merchant allows swipes.
            if dismissalMechanism.contains(.gestures) { checkoutScope?.checkoutNavigator.checkoutCoordinator.showExternalCompletionWait() }
          }
        },
        onPollingCompleted: { [self] in
          while isWaitHeld, !Task.isCancelled { await withCheckedContinuation { heldResume = $0 } }
          // A poll sent before the shopper left the wait does not resume the payment.
          guard !Task.isCancelled else { throw PrimerError.cancelled(paymentMethodType: paymentMethodType) }
          // The resume cannot be stopped, so the wait and its swipe end before it, in the same main-actor step.
          isResuming = true
          // A swipe already under way still finds a payment in progress, so the inline sheet keeps the method.
          checkoutScope?.isCompletingPayment = true
          internalState.status = .submitting
          checkoutScope?.checkoutNavigator.checkoutCoordinator.showExternalCompletionWait(false)
        }
      )

      // Before the outcome, which navigation tracks only once the payment no longer completes.
      if isResuming { checkoutScope?.isCompletingPayment = false }
      internalState.status = .success
      checkoutScope?.handlePaymentSuccess(result)

    } catch {
      if isResuming { checkoutScope?.isCompletingPayment = false }
      let failure = PaymentFailure(unwrapping: error)
      if case .cancelled = failure.error {
        logger.debug(message: "Form redirect payment cancelled by user")
        // Leaving again would undo the shopper's next pick, but a close before the wait leaves the screen to this run.
        if !Task.isCancelled || (internalState.status != .ready && checkoutScope?.processingScope === self) {
          checkoutScope?.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
        }
        return
      }

      logger.error(message: "Form redirect payment failed: \(error.localizedDescription)")
      internalState.status = .failure(error.localizedDescription)
      checkoutScope?.handlePaymentError(failure.error, checkoutData: failure.checkoutData)
    }
  }

  private func buildSessionInfo() throws -> any OffSessionPaymentSessionInfo {
    switch paymentMethodType {
    case PrimerPaymentMethodType.adyenBlik.rawValue:
      let blikCode = internalState.otpField?.value ?? ""
      return BlikSessionInfo(
        blikCode: blikCode,
        locale: PrimerSettings.current.localeData.localeCode
      )

    case PrimerPaymentMethodType.adyenMBWay.rawValue, PrimerPaymentMethodType.xenditOvo.rawValue:
      let phoneField = internalState.phoneField
      let dialCode = phoneField?.dialCode ?? ""
      let phoneNumber = phoneField?.value ?? ""
      return InputPhonenumberSessionInfo(
        phoneNumber: "\(dialCode)\(phoneNumber)"
      )

    default:
      let error = PrimerError.invalidValue(
        key: "paymentMethodType",
        reason: "Unsupported form redirect payment method type: \(paymentMethodType)"
      )
      ErrorHandler.handle(error: error)
      throw error
    }
  }

  // Keeps `paymentTask` set: the run clears it when it ends, so a new submit waits for the cancelled one.
  private func cancelPaymentProcessing() {
    paymentTask?.cancel()
    isWaitHeld = false
    processPaymentInteractor.cancelPolling(paymentMethodType: paymentMethodType)
    // Picking the method again opens its form, not the pending screen of the payment cancelled here.
    if internalState.status == .awaitingExternalCompletion { internalState.status = .ready }
  }
}

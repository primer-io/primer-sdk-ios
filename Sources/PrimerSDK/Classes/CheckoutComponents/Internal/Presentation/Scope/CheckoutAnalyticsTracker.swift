//
//  CheckoutAnalyticsTracker.swift
//
//  Copyright © 2027 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

/// Turns checkout state changes into the terminal and lifecycle events.
@available(iOS 15.0, *)
@MainActor
final class CheckoutAnalyticsTracker: LogReporter {

  /// Status, message, event, fields and payment id of one remote log; the payment id goes out as `primer.payment_id`.
  typealias SendLog = (DatadogLogStatus, String, String, [String: Any], String?) -> Void

  private let analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol?
  /// Settable, so the scope that builds the tracker can hand it the sender it was given.
  var sendLog: SendLog

  init(
    analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol?,
    sendLog: @escaping SendLog = CheckoutAnalyticsTracker.sendRemoteLog
  ) {
    self.analyticsInteractor = analyticsInteractor
    self.sendLog = sendLog
  }

  func trackStateChange(_ state: PrimerCheckoutState, availablePaymentMethods: [String] = []) async {
    switch state {
    case .ready:
      await analyticsInteractor?.trackCheckoutFlowStarted(availablePaymentMethods: availablePaymentMethods)
      let initDuration = await LoggingSessionContext.shared.calculateInitDuration()
      // A refresh reaches `.ready` again and must not repeat this start's duration.
      await LoggingSessionContext.shared.resetInitStartTime()
      let message = initDuration.map { "Checkout initialized (\($0)ms)" } ?? "Checkout initialized"
      sendLog(.info, message, "checkout-initialized", initDuration.map { ["init_duration_ms": $0] } ?? [:], nil)

    case let .success(result):
      await analyticsInteractor?.trackSuccess(result.paymentMethodType, paymentId: Self.paymentId(of: result))

    case let .failure(error, checkoutData):
      let context = Self.paymentContext(of: error)
      await analyticsInteractor?.trackFailure(
        error,
        paymentMethod: context.paymentMethod,
        paymentId: checkoutData?.payment?.id ?? context.paymentId
      )

    case .dismissed:
      await analyticsInteractor?.trackFlowExited()

    default:
      break
    }
  }

  /// One Datadog log per payment attempt, in the Web SDK's shape so one dashboard query serves both.
  func logPaymentSucceeded(_ result: PaymentResult) {
    sendLog(.info, Constants.successMessage, Constants.successEvent, Self.successLogFields(result), Self.paymentId(of: result))
  }

  /// `paymentMethod` nil falls back to the method the error carries.
  func logPaymentFailed(_ error: PrimerError, checkoutData: PrimerCheckoutData?, paymentMethod: String?, shopperSubmitted: Bool = false) {
    let fields = Self.failureLogFields(
      error,
      checkoutData: checkoutData,
      paymentMethod: paymentMethod ?? Self.paymentMethod(of: error),
      shopperSubmitted: shopperSubmitted
    )
    sendLog(.warn, Constants.failureMessage, error.errorId, fields, Self.paymentId(of: checkoutData))
  }

  nonisolated static func logInitFailed(
    _ error: PrimerError,
    send: SendLog = CheckoutAnalyticsTracker.sendRemoteLog
  ) {
    send(.warn, Constants.initFailureMessage, Constants.initFailureEvent, initFailureLogFields(error), nil)
  }

  func trackRetry() async {
    await analyticsInteractor?.trackReattempted()
  }

  /// Leaving a method's screen for the list abandons that method.
  func trackNavigation(from previous: CheckoutNavigationState, to state: CheckoutNavigationState) async {
    guard case .paymentMethodSelection = state, case let .paymentMethod(type) = previous else { return }
    await trackMethodLeft(type, reason: .shopperCancel)
  }

  /// `paymentMethod` nil means the method of the open attempt.
  func trackMethodLeft(_ paymentMethod: String?, reason: AnalyticsContract.UnselectReason) async {
    await analyticsInteractor?.trackMethodUnselected(paymentMethod, reason: reason)
  }

  /// For surfaces that close without passing through `.dismissed`.
  func trackFlowExited() async {
    await analyticsInteractor?.trackFlowExited()
  }

  static func successLogFields(_ result: PaymentResult) -> [String: Any] {
    var fields: [String: Any] = [Constants.checkoutOutcomeKey: Constants.checkoutComplete]
    fields[Constants.paymentMethodKey] = result.paymentMethodType
    // Without a payment id the status can be the SDK's fallback, so both go out together.
    if paymentId(of: result) != nil { fields[Constants.paymentStatusKey] = result.status.apiStatus.rawValue }
    return fields
  }

  static func failureLogFields(
    _ error: PrimerError,
    checkoutData: PrimerCheckoutData?,
    paymentMethod: String? = nil,
    shopperSubmitted: Bool = false
  ) -> [String: Any] {
    var fields = initFailureLogFields(error)
    fields[Constants.errorMessageKey] = error.localizedDescription
    // The abort reason is the merchant's own free text.
    if case .merchantError = error { fields[Constants.errorMessageKey] = nil }
    // The value can be what the shopper typed, such as the expiry, or a URL from the client token.
    if case let .invalidValue(key, _, reason, diagnosticsId) = error {
      fields[Constants.errorMessageKey] = PrimerError.invalidValue(key: key, reason: reason, diagnosticsId: diagnosticsId).localizedDescription
    }
    fields[Constants.paymentMethodKey] = paymentMethod
    guard let payment = checkoutData?.payment, paymentId(of: checkoutData) != nil else { return fields }
    fields[Constants.paymentStatusKey] = Response.Body.Payment.Status(rawValue: payment.status)?.rawValue
    // Once a payment exists the checkout could not complete, even while PENDING; a cancel before the submit is the shopper's.
    if case .cancelled = error, !shopperSubmitted { return fields }
    fields[Constants.checkoutOutcomeKey] = Constants.checkoutFailure
    return fields
  }

  nonisolated static func initFailureLogFields(_ error: PrimerError) -> [String: Any] {
    [
      Constants.errorCodeKey: error.datadogErrorCode,
      Constants.errorOriginKey: error.analyticsOrigin.rawValue,
      Constants.diagnosticsIdKey: error.diagnosticsId
    ]
  }

  /// The id a payment log sends as `primer.payment_id`; an empty one means the API returned none.
  static func paymentId(of result: PaymentResult) -> String? {
    result.paymentId.isEmpty ? nil : result.paymentId
  }

  static func paymentId(of checkoutData: PrimerCheckoutData?) -> String? {
    guard let id = checkoutData?.payment?.id, !id.isEmpty else { return nil }
    return id
  }

  nonisolated static func sendRemoteLog(
    _ status: DatadogLogStatus,
    message: String,
    event: String,
    userInfo: [String: Any],
    paymentId: String?
  ) {
    if status == .warn {
      logger.warn(message: message, event: event, userInfo: userInfo, paymentId: paymentId)
    } else {
      logger.info(message: message, event: event, userInfo: userInfo, paymentId: paymentId)
    }
  }

  private static func paymentMethod(of error: PrimerError) -> String? {
    if case let .cancelled(paymentMethodType, _) = error { return paymentMethodType }
    return paymentContext(of: error).paymentMethod
  }

  private static func paymentContext(of error: PrimerError) -> (paymentMethod: String?, paymentId: String?) {
    guard case let .paymentFailed(paymentMethodType, paymentId, _, _, _) = error else { return (nil, nil) }
    // The shared vault flow says UNKNOWN when its token has no type, so the attempt's method is used instead.
    return (paymentMethodType == "UNKNOWN" ? nil : paymentMethodType, paymentId)
  }
}

private extension PaymentStatus {
  /// The Payments API value that Android and the dashboards use.
  var apiStatus: Response.Body.Payment.Status {
    switch self {
    case .success: .success
    case .pending: .pending
    case .failed: .failed
    }
  }
}

@available(iOS 15.0, *)
private extension CheckoutAnalyticsTracker {
  enum Constants {
    static let successMessage = "Payment complete"
    static let failureMessage = "Payment failed"
    static let successEvent = "payment-complete"
    static let initFailureMessage = "Checkout initialization failed"
    static let initFailureEvent = "checkout-init-failed"
    static let checkoutOutcomeKey = "checkout_outcome"
    static let errorCodeKey = "error_code"
    static let errorOriginKey = "error_origin"
    static let errorMessageKey = "error_message"
    static let diagnosticsIdKey = "diagnostics_id"
    static let paymentStatusKey = "payment_status"
    static let paymentMethodKey = "payment_method"
    static let checkoutComplete = "CHECKOUT_COMPLETE"
    static let checkoutFailure = "CHECKOUT_FAILURE"
  }
}

extension PrimerError {
  /// The Web SDK's code where one exists, otherwise the error id in the same case.
  var datadogErrorCode: String {
    switch self {
    case .paymentFailed: "PAYMENT_FAILED"
    case .cancelled: "PAYMENT_CANCELLED"
    case .merchantError: "PAYMENT_CREATION_ABORTED"
    case .failedToResumePayment: "RESUME_FAILED"
    case .invalidClientToken: "INVALID_CLIENT_TOKEN"
    case .unknown: "UNEXPECTED"
    default: errorId.replacingOccurrences(of: "-", with: "_").uppercased()
    }
  }
}

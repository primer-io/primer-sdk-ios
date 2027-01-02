//
//  CheckoutAnalyticsTrackerTests.swift
//
//  Copyright © 2027 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class CheckoutAnalyticsTrackerTests: XCTestCase {

    private var sut: CheckoutAnalyticsTracker!
    private var mockAnalytics: MockTrackingAnalyticsInteractor!
    private var logs: [Log] = []

    private struct Log {
        let status: DatadogLogStatus
        let message: String
        let event: String
        let fields: [String: Any]
        let paymentId: String?
    }

    override func setUp() {
        super.setUp()
        mockAnalytics = MockTrackingAnalyticsInteractor()
        sut = CheckoutAnalyticsTracker(analyticsInteractor: mockAnalytics) { [weak self] in
            self?.logs.append(Log(status: $0, message: $1, event: $2, fields: $3, paymentId: $4))
        }
    }

    override func tearDown() {
        sut = nil
        mockAnalytics = nil
        logs = []
        super.tearDown()
    }

    // MARK: - Helpers

    private func makePaymentResult(
        paymentId: String = TestData.PaymentIds.success,
        paymentMethodType: String? = nil
    ) -> PaymentResult {
        PaymentResult(paymentId: paymentId, status: .success, paymentMethodType: paymentMethodType)
    }

    private func makeError(message: String) -> PrimerError {
        PrimerError.unknown(message: message, diagnosticsId: "test_diagnostics")
    }

    private func makeClientSession(totalAmount: Int = 1000, currencyCode: String = "USD") -> PrimerClientSession {
        PrimerClientSession(
            customerId: nil,
            orderId: nil,
            currencyCode: currencyCode,
            totalAmount: totalAmount,
            lineItems: nil,
            orderDetails: nil,
            customer: nil,
            paymentMethod: nil,
            fees: nil
        )
    }

    // MARK: - trackStateChange: ready

    func test_trackStateChange_ready_tracksCheckoutFlowStartedWithAvailablePaymentMethods() async {
        // Given
        let state = PrimerCheckoutState.ready(clientSession: makeClientSession())
        let methods = [TestData.PaymentMethodTypes.card, TestData.PaymentMethodTypes.paypal]

        // When
        await sut.trackStateChange(state, availablePaymentMethods: methods)

        // Then
        let events = await mockAnalytics.trackedEvents
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.eventType, .checkoutFlowStarted)
        XCTAssertEqual(events.first?.metadata?.availablePaymentMethods, methods)
    }

    // MARK: - trackStateChange: success

    func test_trackStateChange_success_withPaymentMethodType_tracksPaymentSuccessWithMetadata() async {
        // Given
        let result = makePaymentResult(paymentMethodType: TestData.PaymentMethodTypes.card)

        // When
        await sut.trackStateChange(.success(result))

        // Then
        let events = await mockAnalytics.trackedEvents
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.eventType, .paymentSuccess)
        XCTAssertEqual(events.first?.metadata?.paymentMethod, TestData.PaymentMethodTypes.card)
        XCTAssertEqual(events.first?.metadata?.paymentId, TestData.PaymentIds.success)
    }

    func test_trackStateChange_success_withoutPaymentMethodType_tracksPaymentSuccessWithGeneralMetadata() async {
        // Given
        let result = makePaymentResult()

        // When
        await sut.trackStateChange(.success(result))

        // Then
        let events = await mockAnalytics.trackedEvents
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.eventType, .paymentSuccess)
        XCTAssertNil(events.first?.metadata?.paymentMethod)
    }

    func test_trackStateChange_success_withoutPaymentId_sendsNoId() async {
        // When
        await sut.trackStateChange(.success(makePaymentResult(paymentId: "", paymentMethodType: TestData.PaymentMethodTypes.card)))

        // Then
        let events = await mockAnalytics.trackedEvents
        XCTAssertEqual(events.first?.metadata?.paymentMethod, TestData.PaymentMethodTypes.card)
        XCTAssertNil(events.first?.metadata?.paymentId)
    }

    // MARK: - trackStateChange: failure

    func test_trackStateChange_failure_tracksPaymentFailure() async {
        // Given
        let error = makeError(message: "Payment failed")

        // When
        await sut.trackStateChange(.failure(error))

        // Then
        let hasTracked = await mockAnalytics.hasTracked(.paymentFailure)
        XCTAssertTrue(hasTracked)
    }

    func test_trackStateChange_failure_withPaymentFailed_tracksErrorDetails() async {
        // Given
        let error = PrimerError.paymentFailed(
            paymentMethodType: TestData.PaymentMethodTypes.card,
            paymentId: TestData.PaymentIds.success,
            orderId: nil,
            status: "FAILED",
            diagnosticsId: "test_diagnostics"
        )

        // When
        await sut.trackStateChange(.failure(error))

        // Then
        let events = await mockAnalytics.trackedEvents
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.eventType, .paymentFailure)
        let payment = events.first?.metadata?.paymentEvent
        XCTAssertEqual(payment?.paymentMethod, TestData.PaymentMethodTypes.card)
        XCTAssertEqual(payment?.paymentId, TestData.PaymentIds.success)
        XCTAssertEqual(payment?.errorCode, "payment-failed")
        XCTAssertEqual(payment?.errorOrigin, "payment")
        XCTAssertEqual(payment?.outcome, "failed")
    }

    // The shared vault flow reports UNKNOWN when its token has no payment method type.
    func test_trackStateChange_failureWithAnUnknownMethod_sendsTheAttemptsMethod() async {
        // Given
        let funnel = FunnelAnalyticsInteractor()
        let tracker = CheckoutAnalyticsTracker(analyticsInteractor: funnel)
        await funnel.trackMethodSelected(TestData.PaymentMethodTypes.card)
        let error = PrimerError.paymentFailed(
            paymentMethodType: "UNKNOWN",
            paymentId: TestData.PaymentIds.success,
            orderId: nil,
            status: "FAILED",
            diagnosticsId: "test_diagnostics"
        )

        // When
        await tracker.trackStateChange(.failure(error))

        // Then
        let sent = await funnel.sent
        XCTAssertEqual(sent.last, FunnelAnalyticsInteractor.Sent(.paymentFailure, TestData.PaymentMethodTypes.card, attempt: 1))
    }

    func test_trackStateChange_failure_takesThePaymentIdFromCheckoutData() async {
        // Given
        let checkoutData = PrimerCheckoutData(
            payment: PrimerCheckoutDataPayment(id: "pay_declined", orderId: nil, paymentFailureReason: nil, status: "DECLINED")
        )

        // When
        await sut.trackStateChange(.failure(makeError(message: "Declined"), checkoutData: checkoutData))

        // Then
        let paymentId = await mockAnalytics.trackedEvents.first?.metadata?.paymentEvent?.paymentId
        XCTAssertEqual(paymentId, "pay_declined")
    }

    // MARK: - trackStateChange: dismissed

    func test_trackStateChange_dismissed_tracksPaymentFlowExited() async {
        // When
        await sut.trackStateChange(.dismissed)

        // Then
        let hasTracked = await mockAnalytics.hasTracked(.paymentFlowExited)
        XCTAssertTrue(hasTracked)
    }

    // MARK: - trackStateChange: initializing

    func test_trackStateChange_initializing_doesNotTrack() async {
        // When
        await sut.trackStateChange(.initializing)

        // Then
        let count = await mockAnalytics.trackEventCallCount
        XCTAssertEqual(count, 0)
    }

    // MARK: - trackRetry

    func test_trackRetry_tracksPaymentReattempted() async {
        // When
        await sut.trackRetry()

        // Then
        let events = await mockAnalytics.trackedEvents
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.eventType, .paymentReattempted)
        XCTAssertNil(events.first?.metadata)
    }

    // MARK: - trackNavigation

    func test_trackNavigation_fromPaymentMethodToSelection_tracksUnselectedWithShopperCancelReason() async {
        // When
        await sut.trackNavigation(from: .paymentMethod(TestData.PaymentMethodTypes.card), to: .paymentMethodSelection)

        // Then
        let events = await mockAnalytics.trackedEvents
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.eventType, .paymentMethodUnselected)
        XCTAssertEqual(events.first?.metadata?.paymentMethod, TestData.PaymentMethodTypes.card)
        XCTAssertEqual(
            events.first?.metadata?.paymentEvent?.reason,
            AnalyticsContract.UnselectReason.shopperCancel.rawValue
        )
    }

    func test_trackNavigation_otherTransitions_tracksNothing() async {
        // When
        await sut.trackNavigation(from: .loading, to: .paymentMethodSelection)
        await sut.trackNavigation(from: .paymentMethod(TestData.PaymentMethodTypes.klarna), to: .cvvRecapture)
        await sut.trackNavigation(from: .paymentMethodSelection, to: .paymentMethod(TestData.PaymentMethodTypes.paypal))

        // Then
        let count = await mockAnalytics.trackEventCallCount
        XCTAssertEqual(count, 0)
    }

    // MARK: - Payment outcome log

    func test_failureLogFields_withCreatedPayment_includesCheckoutFailureOutcome() {
        // Given
        let error = PrimerError.paymentFailed(paymentMethodType: "PAYMENT_CARD", paymentId: "pay_123", orderId: nil, status: "DECLINED")
        let checkoutData = PrimerCheckoutData(payment: PrimerCheckoutDataPayment(id: "pay_123", orderId: nil, paymentFailureReason: nil, status: "DECLINED"))

        // When
        let fields = CheckoutAnalyticsTracker.failureLogFields(error, checkoutData: checkoutData)

        // Then
        XCTAssertEqual(fields["checkout_outcome"] as? String, "CHECKOUT_FAILURE")
        XCTAssertEqual(fields["error_code"] as? String, "PAYMENT_FAILED")
        XCTAssertEqual(fields["error_origin"] as? String, "payment")
        XCTAssertEqual(fields["diagnostics_id"] as? String, error.diagnosticsId)
        XCTAssertNotNil(fields["error_message"])
    }

    func test_failureLogFields_withoutPayment_omitsCheckoutOutcome() {
        // When
        let fields = CheckoutAnalyticsTracker.failureLogFields(.cancelled(paymentMethodType: "PAYPAL"), checkoutData: nil)

        // Then
        XCTAssertNil(fields["checkout_outcome"])
        XCTAssertEqual(fields["error_code"] as? String, "PAYMENT_CANCELLED")
    }

    func test_successLogFields_carriesStatusAndMethodButNotTheId() {
        // When
        let fields = CheckoutAnalyticsTracker.successLogFields(
            PaymentResult(paymentId: "pay_123", status: .pending, paymentMethodType: "PAYMENT_CARD")
        )

        // Then
        XCTAssertEqual(fields["checkout_outcome"] as? String, "CHECKOUT_COMPLETE")
        XCTAssertNil(fields["payment_id"])
        XCTAssertEqual(fields["payment_status"] as? String, "PENDING")
        XCTAssertEqual(fields["payment_method"] as? String, "PAYMENT_CARD")
    }

    func test_successLogFields_withoutPaymentId_leavesItAndTheFallbackStatusOut() {
        // When
        let fields = CheckoutAnalyticsTracker.successLogFields(PaymentResult(paymentId: "", status: .success))

        // Then
        XCTAssertEqual(fields["checkout_outcome"] as? String, "CHECKOUT_COMPLETE")
        XCTAssertNil(fields["payment_id"])
        XCTAssertNil(fields["payment_method"])
        XCTAssertNil(fields["payment_status"])
    }

    func test_failureLogFields_withPayment_carriesStatusAndMethodButNoIds() {
        // Given
        let checkoutData = PrimerCheckoutData(
            payment: PrimerCheckoutDataPayment(id: "pay_123", orderId: "order-9", paymentFailureReason: nil, status: "FAILED")
        )

        // When
        let fields = CheckoutAnalyticsTracker.failureLogFields(
            .paymentFailed(paymentMethodType: "PAYMENT_CARD", paymentId: "pay_123", orderId: "order-9", status: "FAILED"),
            checkoutData: checkoutData,
            paymentMethod: "PAYMENT_CARD"
        )

        // Then
        XCTAssertEqual(fields["checkout_outcome"] as? String, "CHECKOUT_FAILURE")
        XCTAssertNil(fields["payment_id"])
        XCTAssertEqual(fields["payment_status"] as? String, "FAILED")
        XCTAssertEqual(fields["payment_method"] as? String, "PAYMENT_CARD")
        XCTAssertFalse(fields.values.contains { ($0 as? String)?.contains("order-9") == true })
    }

    func test_failureLogFields_withPendingPayment_carriesStatusAndFailureOutcome() {
        // Given
        let checkoutData = PrimerCheckoutData(
            payment: PrimerCheckoutDataPayment(id: "pay_123", orderId: nil, paymentFailureReason: nil, status: "PENDING")
        )

        // When
        let fields = CheckoutAnalyticsTracker.failureLogFields(
            .paymentFailed(paymentMethodType: "ADYEN_BLIK", paymentId: "pay_123", orderId: nil, status: "PENDING"),
            checkoutData: checkoutData
        )

        // Then
        XCTAssertEqual(fields["checkout_outcome"] as? String, "CHECKOUT_FAILURE")
        XCTAssertNil(fields["payment_id"])
        XCTAssertEqual(fields["payment_status"] as? String, "PENDING")
    }

    func test_failureLogFields_cancelWithPendingPayment_carriesStatusButNoOutcome() {
        // Given
        let checkoutData = PrimerCheckoutData(
            payment: PrimerCheckoutDataPayment(id: "pay_123", orderId: nil, paymentFailureReason: nil, status: "PENDING")
        )

        // When
        let fields = CheckoutAnalyticsTracker.failureLogFields(.cancelled(paymentMethodType: "PAYMENT_CARD"), checkoutData: checkoutData)

        // Then
        XCTAssertNil(fields["checkout_outcome"])
        XCTAssertNil(fields["payment_id"])
        XCTAssertEqual(fields["payment_status"] as? String, "PENDING")
        XCTAssertEqual(fields["error_code"] as? String, "PAYMENT_CANCELLED")
    }

    func test_failureLogFields_withEmptyPaymentId_omitsPaymentIdStatusAndOutcome() {
        // Given
        let checkoutData = PrimerCheckoutData(
            payment: PrimerCheckoutDataPayment(id: "", orderId: nil, paymentFailureReason: nil, status: "FAILED")
        )

        // When
        let fields = CheckoutAnalyticsTracker.failureLogFields(.unknown(message: "declined"), checkoutData: checkoutData)

        // Then
        XCTAssertNil(fields["checkout_outcome"])
        XCTAssertNil(fields["payment_id"])
        XCTAssertNil(fields["payment_status"])
    }

    func test_failureLogFields_withoutPayment_omitsPaymentIdStatusAndOutcome() {
        // When
        let fields = CheckoutAnalyticsTracker.failureLogFields(
            .cancelled(paymentMethodType: "PAYPAL"), checkoutData: nil, paymentMethod: "PAYPAL"
        )

        // Then
        XCTAssertNil(fields["payment_id"])
        XCTAssertNil(fields["payment_status"])
        XCTAssertNil(fields["checkout_outcome"])
        XCTAssertEqual(fields["payment_method"] as? String, "PAYPAL")
    }

    func test_failureLogFields_statusTheApiNeverReturns_isLeftOut() {
        // Given
        let checkoutData = PrimerCheckoutData(
            payment: PrimerCheckoutDataPayment(id: "pay_123", orderId: nil, paymentFailureReason: nil, status: "DECLINED")
        )

        // When
        let fields = CheckoutAnalyticsTracker.failureLogFields(.unknown(message: "declined"), checkoutData: checkoutData)

        // Then
        XCTAssertNil(fields["payment_status"])
        XCTAssertNil(fields["payment_id"])
        XCTAssertEqual(fields["checkout_outcome"] as? String, "CHECKOUT_FAILURE")
    }

    // The id goes out as the typed `primer.payment_id`, never as a field at the root.
    func test_paymentId_isTheNonEmptyIdOfTheResultOrTheCreatedPayment() {
        let created = PrimerCheckoutData(
            payment: PrimerCheckoutDataPayment(id: "pay_2", orderId: nil, paymentFailureReason: nil, status: "FAILED")
        )
        let withoutId = PrimerCheckoutData(
            payment: PrimerCheckoutDataPayment(id: "", orderId: nil, paymentFailureReason: nil, status: "FAILED")
        )

        XCTAssertEqual(CheckoutAnalyticsTracker.paymentId(of: PaymentResult(paymentId: "pay_1", status: .success)), "pay_1")
        XCTAssertNil(CheckoutAnalyticsTracker.paymentId(of: PaymentResult(paymentId: "", status: .success)))
        XCTAssertEqual(CheckoutAnalyticsTracker.paymentId(of: created), "pay_2")
        XCTAssertNil(CheckoutAnalyticsTracker.paymentId(of: withoutId))
        XCTAssertNil(CheckoutAnalyticsTracker.paymentId(of: nil))
    }

    func test_failureLogFields_merchantAbort_sendsNoErrorMessage() {
        // Given
        let reason = "Out of stock for jane@example.com"

        // When
        let fields = CheckoutAnalyticsTracker.failureLogFields(.merchantError(message: reason), checkoutData: nil)

        // Then
        XCTAssertNil(fields["error_message"])
        XCTAssertEqual(fields["error_code"] as? String, "PAYMENT_CREATION_ABORTED")
        XCTAssertFalse(fields.values.contains { ($0 as? String)?.contains(reason) == true })
    }

    func test_failureLogFields_invalidValue_sendsTheKeyButNotTheValue() {
        let values = ["12/2", "https://example.com/complete?token=secret"]

        for value in values {
            let fields = CheckoutAnalyticsTracker.failureLogFields(
                .invalidValue(key: "expiryDate", value: value, reason: "Invalid expiry date format"),
                checkoutData: nil
            )

            let message = fields["error_message"] as? String
            XCTAssertEqual(message?.contains("expiryDate"), true, value)
            XCTAssertEqual(message?.contains("Invalid expiry date format"), true, value)
            XCTAssertFalse(fields.values.contains { ($0 as? String)?.contains(value) == true }, value)
        }
    }

    func test_logPaymentSucceeded_sendsOneInfoLog() {
        // When
        sut.logPaymentSucceeded(makePaymentResult(paymentMethodType: TestData.PaymentMethodTypes.card))

        // Then
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual(logs.first?.status, .info)
        XCTAssertEqual(logs.first?.message, "Payment complete")
        XCTAssertEqual(logs.first?.event, "payment-complete")
        XCTAssertEqual(logs.first?.paymentId, TestData.PaymentIds.success)
    }

    func test_logPaymentFailed_sendsOneWarnLogNamedAfterTheError() {
        // Given
        let error = PrimerError.paymentFailed(paymentMethodType: "PAYMENT_CARD", paymentId: "pay_123", orderId: nil, status: "FAILED")

        // When
        sut.logPaymentFailed(error, checkoutData: error.failedPaymentCheckoutData, paymentMethod: "PAYMENT_CARD")

        // Then
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual(logs.first?.status, .warn)
        XCTAssertEqual(logs.first?.message, "Payment failed")
        XCTAssertEqual(logs.first?.event, error.errorId)
        XCTAssertEqual(logs.first?.paymentId, "pay_123")
    }

    func test_logPaymentFailed_withoutTheAttemptsMethod_usesTheErrorsMethod() {
        // When
        sut.logPaymentFailed(.cancelled(paymentMethodType: "PAYPAL"), checkoutData: nil, paymentMethod: nil)
        sut.logPaymentFailed(.cancelled(paymentMethodType: "PAYPAL"), checkoutData: nil, paymentMethod: "APPLE_PAY")
        sut.logPaymentFailed(
            .paymentFailed(paymentMethodType: "UNKNOWN", paymentId: "pay_123", orderId: nil, status: "FAILED"),
            checkoutData: nil,
            paymentMethod: nil
        )

        // Then
        XCTAssertEqual(logs.map { $0.fields["payment_method"] as? String }, ["PAYPAL", "APPLE_PAY", nil])
    }

    func test_datadogErrorCode_matchesWebCodesAndFallsBackToErrorId() {
        let expected: [(PrimerError, String)] = [
            (.paymentFailed(paymentMethodType: "PAYMENT_CARD", paymentId: "pay_123", orderId: nil, status: "DECLINED"), "PAYMENT_FAILED"),
            (.cancelled(paymentMethodType: "PAYPAL"), "PAYMENT_CANCELLED"),
            (.merchantError(message: "abort"), "PAYMENT_CREATION_ABORTED"),
            (.failedToResumePayment(paymentMethodType: "PAYMENT_CARD", description: "resume"), "RESUME_FAILED"),
            (.invalidClientToken(reason: "expired"), "INVALID_CLIENT_TOKEN"),
            (.unknown(message: "boom"), "UNEXPECTED"),
            (.applePayTimedOut(), "APPLE_PAY_TIMED_OUT")
        ]

        for (error, code) in expected {
            XCTAssertEqual(error.datadogErrorCode, code, "\(error.errorId)")
        }
    }

    // MARK: - Init failure

    func test_logInitFailed_sendsOneWarnLogNamedCheckoutInitFailed() {
        // When
        CheckoutAnalyticsTracker.logInitFailed(.invalidClientToken(diagnosticsId: "diag_1")) { [weak self] in
            self?.logs.append(Log(status: $0, message: $1, event: $2, fields: $3, paymentId: $4))
        }

        // Then
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual(logs.first?.status, .warn)
        XCTAssertEqual(logs.first?.message, "Checkout initialization failed")
        XCTAssertEqual(logs.first?.event, "checkout-init-failed")
        XCTAssertEqual(logs.first?.fields["diagnostics_id"] as? String, "diag_1")
    }

    func test_initFailureLogFields_invalidClientToken_sendsCodeOriginAndDiagnosticsIdOnly() {
        // When
        let fields = CheckoutAnalyticsTracker.initFailureLogFields(.invalidClientToken(reason: "expired", diagnosticsId: "diag_1"))

        // Then
        XCTAssertEqual(Set(fields.keys), ["error_code", "error_origin", "diagnostics_id"])
        XCTAssertEqual(fields["error_code"] as? String, "INVALID_CLIENT_TOKEN")
        XCTAssertEqual(fields["error_origin"] as? String, "integration")
        XCTAssertEqual(fields["diagnostics_id"] as? String, "diag_1")
    }

    func test_initFailureLogFields_underlyingErrors_fallsBackToTheErrorId() {
        // When
        let fields = CheckoutAnalyticsTracker.initFailureLogFields(.underlyingErrors(errors: [NSError(domain: "test", code: 1)]))

        // Then
        XCTAssertEqual(fields["error_code"] as? String, "GENERIC_UNDERLYING_ERRORS")
        XCTAssertEqual(fields["error_origin"] as? String, "primer")
    }

    func test_trackStateChange_ready_sendsTheInitDurationOnceAndNotOnARefresh() async {
        // Given
        await LoggingSessionContext.shared.recordInitStartTime()

        // When — the second `.ready` is a refresh.
        await sut.trackStateChange(.ready(clientSession: makeClientSession()))
        await sut.trackStateChange(.ready(clientSession: makeClientSession()))

        // Then
        XCTAssertEqual(logs.map(\.event), ["checkout-initialized", "checkout-initialized"])
        XCTAssertEqual(logs.map(\.status), [.info, .info])
        XCTAssertNotNil(logs.first?.fields["init_duration_ms"] as? Int)
        XCTAssertNil(logs.last?.fields["init_duration_ms"])
    }

    // MARK: - Nil interactor

    func test_trackStateChange_nilInteractor_doesNotCrash() async {
        // Given
        let tracker = CheckoutAnalyticsTracker(analyticsInteractor: nil)

        // When / Then — should not crash
        await tracker.trackStateChange(.ready(clientSession: makeClientSession()))
        await tracker.trackStateChange(.success(makePaymentResult()))
        await tracker.trackStateChange(.failure(makeError(message: "Error")))
        await tracker.trackStateChange(.dismissed)
    }
}

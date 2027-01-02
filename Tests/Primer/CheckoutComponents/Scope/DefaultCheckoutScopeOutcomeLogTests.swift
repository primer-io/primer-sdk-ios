//
//  DefaultCheckoutScopeOutcomeLogTests.swift
//
//  Copyright © 2027 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

/// The 'Payment complete' and 'Payment failed' logs the scope sends per payment attempt.
@available(iOS 15.0, *)
@MainActor
final class DefaultCheckoutScopeOutcomeLogTests: XCTestCase {

    private var sut: DefaultCheckoutScope!
    private var navigator: CheckoutNavigator!
    private var cardScope: MockPaymentMethodScope!
    private var qrScope: MockPaymentMethodScope!
    private var selection: MockSelectionScopeInternal!
    private var logs: [Log] = []
    private let card = InternalPaymentMethod(id: "card", type: TestData.PaymentMethodTypes.card, name: "Card")
    private let qrMethod = InternalPaymentMethod(id: "qr", type: PrimerPaymentMethodType.xenditOvo.rawValue, name: "OVO")

    // `DefaultCheckoutScope` writes into `DIContainer.shared`, so this class resets it on both sides.
    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        navigator = CheckoutNavigator(coordinator: CheckoutCoordinator())
        cardScope = MockPaymentMethodScope()
        qrScope = MockPaymentMethodScope()
        selection = MockSelectionScopeInternal()
        // The scope builds its tracker once its setup found a container.
        await DIContainer.setContainer(try await ContainerTestHelpers.createTestContainer())
        sut = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            navigator: navigator,
            reportInitFailure: { _ in },
            // Only the outcome logs; a `.ready` from the scope's own load must not shift the counts.
            sendLog: { [weak self] status, _, event, fields, paymentId in
                if event != "checkout-initialized" { self?.logs.append(Log(status: status, fields: fields, paymentId: paymentId)) }
            }
        )
        _ = try await awaitValue(sut.state, matching: { $0 != .initializing })
        sut.cachedPaymentMethodSelection = selection
        sut.availablePaymentMethods = [qrMethod, card]
        sut.paymentMethodScopeCache = [qrMethod.type: qrScope, card.type: cardScope]
    }

    override func tearDown() async throws {
        sut = nil
        navigator = nil
        cardScope = nil
        qrScope = nil
        selection = nil
        logs = []
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_handlePaymentSuccess_logsOnce() {
        sut.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success, paymentMethodType: card.type))

        XCTAssertEqual(logs.map(\.status), [.info])
    }

    func test_handlePaymentError_logsOnce() {
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        XCTAssertEqual(logs.map(\.status), [.warn])
    }

    // Redirect and Apple Pay failures carry the status from when the payment was created, often PENDING.
    func test_failureAfterAPendingPaymentWasCreated_logsACheckoutFailure() {
        let pending = PrimerCheckoutData(
            payment: PrimerCheckoutDataPayment(id: TestData.PaymentIds.pending, orderId: nil, paymentFailureReason: nil, status: "PENDING")
        )

        sut.handlePaymentError(PrimerError.unknown(message: "redirect expired"), checkoutData: pending)

        XCTAssertEqual(logs.last?.fields["checkout_outcome"] as? String, "CHECKOUT_FAILURE")
        XCTAssertEqual(logs.last?.paymentId, TestData.PaymentIds.pending)
        XCTAssertEqual(logs.last?.fields["payment_status"] as? String, "PENDING")
    }

    // MARK: - Cancel after a created payment

    func test_cancelAfterTheCardSubmit_logsACheckoutFailure() {
        sut.handlePaymentMethodSelection(card)
        sut.startProcessing(payingWith: cardScope)

        sut.handlePaymentError(.cancelled(paymentMethodType: card.type), checkoutData: pendingPayment)

        XCTAssertEqual(logs.last?.fields["checkout_outcome"] as? String, "CHECKOUT_FAILURE")
        XCTAssertEqual(logs.last?.paymentId, TestData.PaymentIds.pending)
    }

    func test_cancelAfterASavedMethodSubmit_logsACheckoutFailure() {
        sut.setSelectedVaultedPaymentMethod(makeVaultedCard())
        sut.startProcessing(payingWith: nil)

        sut.handlePaymentError(.cancelled(paymentMethodType: card.type), checkoutData: pendingPayment)

        XCTAssertEqual(logs.last?.fields["checkout_outcome"] as? String, "CHECKOUT_FAILURE")
    }

    func test_cancelBeforeTheCardSubmit_logsNoCheckoutFailure() {
        sut.handlePaymentMethodSelection(card)

        sut.handlePaymentError(.cancelled(paymentMethodType: card.type), checkoutData: pendingPayment)

        XCTAssertNil(logs.last?.fields["checkout_outcome"])
        XCTAssertEqual(logs.last?.fields["payment_status"] as? String, "PENDING")
        XCTAssertEqual(logs.last?.paymentId, TestData.PaymentIds.pending)
    }

    // Android counts only a card or saved-method submit; the shopper leaving another method's own screen is a cancel.
    func test_cancelOfAnotherMethodAfterItStarted_logsNoCheckoutFailure() {
        sut.handlePaymentMethodSelection(qrMethod)
        sut.startProcessing(payingWith: qrScope)

        sut.handlePaymentError(.cancelled(paymentMethodType: qrMethod.type), checkoutData: pendingPayment)

        XCTAssertNil(logs.last?.fields["checkout_outcome"])
    }

    // Another method is on screen, so the open card attempt is not the one that was cancelled.
    func test_cancelWhileAnotherMethodIsOnScreen_logsNoCheckoutFailure() {
        sut.handlePaymentMethodSelection(card)
        sut.startProcessing(payingWith: cardScope)

        sut.handlePaymentError(.cancelled(paymentMethodType: qrMethod.type), checkoutData: pendingPayment, keepsScreen: true)

        XCTAssertNil(logs.last?.fields["checkout_outcome"])
    }

    func test_failureThenRetryThenSuccess_logsAWarnThenAnInfo() {
        sut.handlePaymentMethodSelection(card)
        sut.startProcessing(payingWith: cardScope)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))
        sut.retryPayment()
        sut.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success, paymentMethodType: card.type))

        XCTAssertEqual(logs.map(\.status), [.warn, .info])
    }

    func test_failureThenRetryThenFailure_logsTwoWarns() {
        sut.handlePaymentMethodSelection(card)
        sut.startProcessing(payingWith: cardScope)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))
        sut.retryPayment()
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        XCTAssertEqual(logs.map(\.status), [.warn, .warn])
    }

    func test_failureBeforeTheMerchantGate_logsTheSelectedMethod() {
        sut.handlePaymentMethodSelection(qrMethod)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        XCTAssertEqual(logs.last?.fields["payment_method"] as? String, qrMethod.type)
    }

    func test_failureWhileProcessing_logsTheProcessingMethod() {
        sut.handlePaymentMethodSelection(card)
        sut.startProcessing(payingWith: cardScope)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        XCTAssertEqual(logs.last?.fields["payment_method"] as? String, card.type)
    }

    // Saved methods never open a method screen, so the selected saved method is their only source of the method.
    func test_failureOfASavedMethod_logsItsType() {
        sut.setSelectedVaultedPaymentMethod(makeVaultedCard())
        sut.startProcessing(payingWith: nil)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        XCTAssertEqual(logs.last?.fields["payment_method"] as? String, card.type)
    }

    func test_failureAfterASuccess_doesNotLogTheSucceededMethod() {
        sut.handlePaymentMethodSelection(card)
        sut.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        XCTAssertEqual(logs.map(\.status), [.info, .warn])
        XCTAssertNil(logs.last?.fields["payment_method"])
    }

    // A cancelled method logs no outcome, so its method must not leak into the next one.
    func test_failureAfterCancellingAMethod_doesNotLogThatMethod() {
        sut.handlePaymentMethodSelection(card)
        sut.cancelActivePaymentMethod(returnToSelection: true)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        XCTAssertEqual(logs.map(\.status), [.warn])
        XCTAssertNil(logs.last?.fields["payment_method"])
    }

    // The back button reaches the scope as a navigator route, not through cancelActivePaymentMethod.
    func test_failureAfterGoingBackFromAMethod_doesNotLogThatMethod() {
        sut.handlePaymentMethodSelection(card)
        sut.updateNavigationState(.paymentMethodSelection, syncToNavigator: false)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        XCTAssertEqual(logs.map(\.status), [.warn])
        XCTAssertNil(logs.last?.fields["payment_method"])
    }

    func test_failureInTheNextMethodAfterACancel_logsTheNextMethod() {
        sut.handlePaymentMethodSelection(card)
        sut.cancelActivePaymentMethod(returnToSelection: true)
        sut.handlePaymentMethodSelection(qrMethod)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        XCTAssertEqual(logs.last?.fields["payment_method"] as? String, qrMethod.type)
    }

    private struct Log {
        let status: DatadogLogStatus
        let fields: [String: Any]
        let paymentId: String?
    }

    private var pendingPayment: PrimerCheckoutData {
        PrimerCheckoutData(
            payment: PrimerCheckoutDataPayment(id: TestData.PaymentIds.pending, orderId: nil, paymentFailureReason: nil, status: "PENDING")
        )
    }

    private func makeVaultedCard() -> PrimerHeadlessUniversalCheckout.VaultedPaymentMethod {
        let data = try! JSONSerialization.data(withJSONObject: ["last4Digits": "4242"]) // swiftlint:disable:this force_try
        let instrumentData = try! JSONDecoder().decode( // swiftlint:disable:this force_try
            Response.Body.Tokenization.PaymentInstrumentData.self,
            from: data
        )
        return PrimerHeadlessUniversalCheckout.VaultedPaymentMethod(
            id: "vault_1",
            paymentMethodType: card.type,
            paymentInstrumentType: .paymentCard,
            paymentInstrumentData: instrumentData,
            analyticsId: "analytics_vault_1"
        )
    }
}

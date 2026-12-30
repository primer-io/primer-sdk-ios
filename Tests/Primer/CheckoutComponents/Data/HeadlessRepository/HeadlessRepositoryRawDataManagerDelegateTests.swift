//
//  HeadlessRepositoryRawDataManagerDelegateTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

// MARK: - Update Card Number Stream Behavior

@available(iOS 15.0, *)
@MainActor
final class UpdateCardNumberStreamTests: XCTestCase {

    private var sut: HeadlessRepositoryImpl!

    override func setUp() {
        super.setUp()
        sut = HeadlessRepositoryImpl()
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    func test_selectCardNetwork_updatesRawCardData() async throws {
        // Given
        let mockClientSessionActions = MockClientSessionActionsModule()
        let sut = HeadlessRepositoryImpl(
            clientSessionActionsFactory: { mockClientSessionActions }
        )

        // When
        await sut.selectCardNetwork(.visa)

        // Then - network stored internally via an async select-payment-method call
        try await withTimeout(2.0) {
            while mockClientSessionActions.selectPaymentMethodCalls.isEmpty {
                await Task.yield()
            }
        }
        XCTAssertEqual(mockClientSessionActions.selectPaymentMethodCalls.count, 1)
    }
}

// MARK: - Payment Completion Handler Tests

@available(iOS 15.0, *)
@MainActor
final class PaymentCompletionHandlerTests: XCTestCase {

    private var mockRawDataManager: MockRawDataManager!
    private var mockRawDataManagerFactory: MockRawDataManagerFactory!
    private var sut: HeadlessRepositoryImpl!

    override func setUp() {
        super.setUp()
        mockRawDataManager = MockRawDataManager()
        mockRawDataManagerFactory = MockRawDataManagerFactory()
        mockRawDataManagerFactory.mockRawDataManager = mockRawDataManager
        sut = HeadlessRepositoryImpl(
            rawDataManagerFactory: mockRawDataManagerFactory
        )
    }

    override func tearDown() {
        mockRawDataManager = nil
        mockRawDataManagerFactory = nil
        sut = nil
        PrimerHeadlessUniversalCheckout.current.delegate = nil
        super.tearDown()
    }

    func test_processCardPayment_setsCheckoutDelegate() async {
        // Given
        let factoryExpectation = XCTestExpectation(description: "Factory called")

        mockRawDataManagerFactory.createMockHandler = { _, _ in
            factoryExpectation.fulfill()
            let mock = MockRawDataManager()
            mock.configureError = NSError(domain: "test", code: 1)
            return mock
        }

        // When
        _ = try? await sut.processCardPayment(
            cardNumber: "4242424242424242",
            cvv: "123",
            expiryMonth: "12",
            expiryYear: "25",
            cardholderName: "Test",
            selectedNetwork: nil
        )

        // Then
        await fulfillment(of: [factoryExpectation], timeout: 2.0)
        XCTAssertEqual(mockRawDataManagerFactory.createCallCount, 1)
    }

    func test_processCardPayment_withConfigureSuccess_setsRawData() async {
        // Given
        let rawDataExpectation = XCTestExpectation(description: "Raw data set")
        mockRawDataManager.onRawDataSet = { _ in
            rawDataExpectation.fulfill()
        }

        // When
        let task = Task { [self] in
            _ = try? await sut.processCardPayment(
                cardNumber: "4242424242424242",
                cvv: "123",
                expiryMonth: "12",
                expiryYear: "25",
                cardholderName: "Test",
                selectedNetwork: nil
            )
        }

        await fulfillment(of: [rawDataExpectation], timeout: 3.0)
        task.cancel()

        // Then
        XCTAssertTrue(mockRawDataManager.rawDataSetCount >= 1)
    }
}

// MARK: - Payment Creation Decision

@available(iOS 15.0, *)
@MainActor
final class PaymentCompletionHandlerDecisionTests: XCTestCase {

    override func tearDown() {
        PrimerInternal.shared.currentIdempotencyKey = nil
        super.tearDown()
    }

    func test_willCreatePayment_keepsTheMerchantIdempotencyKey() {
        // Given — the scope stored the merchant's key before submit
        PrimerInternal.shared.currentIdempotencyKey = "merchant-key"
        let sut = PaymentCompletionHandler { _ in }
        var decision: PrimerPaymentCreationDecision?

        // When
        sut.primerHeadlessUniversalCheckoutWillCreatePaymentWithData(
            PrimerCheckoutPaymentMethodData(type: PrimerCheckoutPaymentMethodType(type: "PAYMENT_CARD"))
        ) { decision = $0 }

        // Then
        guard case let .continue(key) = decision?.type else { return XCTFail("Expected .continue") }
        XCTAssertEqual(key, "merchant-key")
    }
}

// MARK: - Payment Status

@available(iOS 15.0, *)
@MainActor
final class PaymentCompletionHandlerStatusTests: XCTestCase {

    private func completedStatus(forPaymentStatus status: String) -> PaymentStatus? {
        var result: PaymentResult?
        let sut = PaymentCompletionHandler { result = try? $0.get() }
        sut.primerHeadlessUniversalCheckoutDidCompleteCheckoutWithData(
            PrimerCheckoutData(
                payment: PrimerCheckoutDataPayment(id: "pay_1", orderId: nil, paymentFailureReason: nil, status: status)
            )
        )
        return result?.status
    }

    func test_didComplete_declinedPaymentUnderCheckoutComplete_reportsFailed() {
        XCTAssertEqual(completedStatus(forPaymentStatus: "FAILED"), .failed)
        XCTAssertEqual(completedStatus(forPaymentStatus: "DECLINED"), .failed)
    }

    func test_didComplete_pendingPayment_reportsPending() {
        XCTAssertEqual(completedStatus(forPaymentStatus: "PENDING"), .pending)
    }

    func test_didComplete_successfulPayment_reportsSuccess() {
        XCTAssertEqual(completedStatus(forPaymentStatus: "SUCCESS"), .success)
    }
}

// MARK: - Voucher Completion

@available(iOS 15.0, *)
@MainActor
final class PaymentCompletionHandlerVoucherTests: XCTestCase {

    func test_didCompleteCheckout_withXenditVoucher_reportsPendingResultWithVoucher() throws {
        var result: Result<PaymentResult, Error>?
        let sut = PaymentCompletionHandler(paymentMethodType: "XENDIT_RETAIL_OUTLETS") { result = $0 }
        let voucher = XenditCheckoutVoucherAdditionalInfo(expiresAt: "Jan 1, 2050", couponCode: "ABC123", retailerName: "Alfamart")

        sut.primerHeadlessUniversalCheckoutDidCompleteCheckoutWithData(PrimerCheckoutData(
            payment: PrimerCheckoutDataPayment(id: "pay_1", orderId: nil, paymentFailureReason: nil, status: "PENDING"),
            additionalInfo: voucher
        ))

        let payment = try XCTUnwrap(result).get()
        XCTAssertEqual(payment.status, .pending)
        XCTAssertEqual((payment.additionalInfo as? XenditCheckoutVoucherAdditionalInfo)?.couponCode, "ABC123")
        XCTAssertEqual(payment.paymentId, "pay_1")
        XCTAssertEqual(payment.paymentMethodType, "XENDIT_RETAIL_OUTLETS")
    }

    func test_didCompleteCheckout_withCard_staysSuccessWithoutAdditionalInfo() throws {
        var result: Result<PaymentResult, Error>?
        let sut = PaymentCompletionHandler { result = $0 }

        sut.primerHeadlessUniversalCheckoutDidCompleteCheckoutWithData(PrimerCheckoutData(
            payment: PrimerCheckoutDataPayment(id: "pay_1", orderId: nil, paymentFailureReason: nil, status: "SUCCESS")
        ))

        let payment = try XCTUnwrap(result).get()
        XCTAssertEqual(payment.status, .success)
        XCTAssertNil(payment.additionalInfo)
    }
}

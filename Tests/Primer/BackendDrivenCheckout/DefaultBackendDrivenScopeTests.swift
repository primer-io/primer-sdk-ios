//
//  DefaultBackendDrivenScopeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable @_spi(PrimerInternal) import PrimerBDCCore
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerSDK
import XCTest

@available(iOS 16.0, *)
@MainActor
final class DefaultBackendDrivenScopeTests: XCTestCase {
    private let payment = PaymentInfo(id: "pay_1", orderId: "ord_1", status: "SUCCESS")
    private let config = PrimerPaymentMethod(
        id: "mock_bdc_id", implementationType: .nativeSdk,
        type: "MOCK_BDC", name: "Mock BDC",
        processorConfigId: "pid", surcharge: nil, options: nil, displayMetadata: nil
    )
    private var checkoutScope: DefaultCheckoutScope!

    override func setUp() async throws {
        try await super.setUp()
        SDKSessionHelper.setUp(withPaymentMethods: [config])
        checkoutScope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        let checkoutScope = checkoutScope!
        try await withTimeout(3.0) {
            while checkoutScope.navigationState == .loading { await Task.yield() }
        }
    }

    override func tearDown() async throws {
        checkoutScope = nil
        SDKSessionHelper.tearDown()
        try await super.tearDown()
    }

    func testACompletedFlowReportsSuccessToTheCheckout() async throws {
        let sut = makeSUT(MockBDCInstructionProvider([.end(outcome: .complete, payment: payment)]))

        sut.start()

        let result = try await awaitSuccess()
        XCTAssertEqual(result.paymentId, "pay_1")
        XCTAssertEqual(result.status, .success)
        XCTAssertEqual(result.paymentMethodType, "MOCK_BDC")
    }

    func testACompletedFlowReportsAPendingPaymentAsPending() async throws {
        let status = try await completedStatus(PaymentInfo(id: "pay_1", orderId: "ord_1", status: "PENDING"))
        XCTAssertEqual(status, .pending)
    }

    func testACompletedFlowReportsADeclinedPaymentAsFailed() async throws {
        let status = try await completedStatus(PaymentInfo(id: "pay_1", orderId: "ord_1", status: "DECLINED"))
        XCTAssertEqual(status, .failed)
    }

    func testACompletedFlowWithoutAPaymentReportsSuccess() async throws {
        let status = try await completedStatus(nil)
        XCTAssertEqual(status, .success)
    }

    func testAFailedFlowReportsTheFailureToTheCheckout() async throws {
        let failed = PaymentInfo(id: "pay_1", orderId: "ord_1", status: "FAILED")
        let sut = makeSUT(MockBDCInstructionProvider([.end(outcome: .failure, payment: failed)]))

        sut.start()

        let checkoutScope = checkoutScope!
        try await withTimeout(3.0) {
            while true {
                if case .failure = checkoutScope.navigationState { return }
                await Task.yield()
            }
        }
    }

    func testASavedMethodPaysWithItsTokenAndSkipsSetup() async throws {
        let provider = MockBDCInstructionProvider([.end(outcome: .complete, payment: payment)])
        let sut = makeSUT(provider)

        sut.start(paymentInstrumentTokenId: "tok_1")

        _ = try await awaitSuccess()
        XCTAssertEqual(provider.paidWithTokenIds, ["tok_once"])
        XCTAssertEqual(provider.setupFlowFetches, 0)
    }

    // The payment may already exist, so the flow follows it to its end. A close before the pay request does stop the flow,
    // see BackendDrivenCloseOutcomeTests.
    func testDismissingTheCheckoutKeepsAFlowPastItsPayRequestRunning() async throws {
        let provider = MockBDCInstructionProvider([])
        let sut = makeSUT(provider)
        checkoutScope.paymentMethodScopeCache[config.type] = sut
        sut.start()
        try await withTimeout(3.0) {
            while provider.fetchCount < 2 { await Task.yield() }
        }

        checkoutScope.onDismiss()
        let fetchesAtDismiss = provider.fetchCount

        try await withTimeout(3.0) {
            while provider.fetchCount < fetchesAtDismiss + 3 { await Task.yield() }
        }
        provider.error = CancellationError()
        try await withTimeout(3.0) {
            while sut.internalState != .idle { await Task.yield() }
        }
        XCTAssertEqual(checkoutScope.navigationState, .dismissed)
    }

    // A refused payment is not the shopper leaving, which would take the running one off the screen.
    func testAPaymentRefusedForARunningOneKeepsItsScreenAndStartsAgainLater() async throws {
        let sut = makeSUT(MockBDCInstructionProvider([.end(outcome: .complete, payment: payment)]))
        checkoutScope.updateNavigationState(.processing)

        sut.start()
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(checkoutScope.navigationState, .processing)

        checkoutScope.updateNavigationState(.paymentMethodSelection)
        sut.start()
        _ = try await awaitSuccess()
    }

    private func makeSUT(_ provider: MockBDCInstructionProvider) -> DefaultBackendDrivenScope {
        DefaultBackendDrivenScope(
            paymentMethodType: config.type,
            checkoutScope: checkoutScope,
            makeFlow: { config in
                BackendDrivenCheckoutFlow(
                    config: config,
                    makeOrchestrator: { _ in BackendDrivenCheckoutOrchestrator(stepOrchestrator: MockBDCStepOrchestrator()) },
                    makeInstructionProvider: { _ in provider },
                    tokenizationService: MockTokenizationService.exchanging(["tok_1": "tok_once"])
                )
            }
        )
    }

    private func completedStatus(_ payment: PaymentInfo?) async throws -> PaymentStatus {
        let sut = makeSUT(MockBDCInstructionProvider([.end(outcome: .complete, payment: payment)]))
        sut.start()
        return try await awaitSuccess().status
    }

    private func awaitSuccess() async throws -> PaymentResult {
        let checkoutScope = checkoutScope!
        return try await withTimeout(3.0) {
            while true {
                if case let .success(result) = checkoutScope.navigationState { return result }
                await Task.yield()
            }
        }
    }
}

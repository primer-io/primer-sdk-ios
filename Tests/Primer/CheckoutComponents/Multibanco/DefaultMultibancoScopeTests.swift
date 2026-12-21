//
//  DefaultMultibancoScopeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class DefaultMultibancoScopeTests: XCTestCase {

    private var repository: MockMultibancoRepository!
    private var checkoutScope: DefaultCheckoutScope!
    private var sut: DefaultMultibancoScope!

    override func setUp() {
        super.setUp()
        repository = MockMultibancoRepository()
        checkoutScope = DefaultCheckoutScope(clientToken: TestData.Tokens.valid, settings: PrimerSettings(), navigator: CheckoutNavigator())
        sut = DefaultMultibancoScope(checkoutScope: checkoutScope, repository: repository)
    }

    override func tearDown() {
        sut = nil
        checkoutScope = nil
        repository = nil
        SDKSessionHelper.tearDown()
        super.tearDown()
    }

    // A checkout with Multibanco alone opens it through start(), and the Drop-in waits for the confirm tap.
    func test_start_waitsForTheConfirmTap() async throws {
        sut.start()
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(repository.payCallCount, 0)
        let state = try await awaitFirst(sut.state)
        XCTAssertEqual(state.status, .ready)
    }

    func test_submit_paysAndShowsTheVoucherOnTheSuccessRoute() async throws {
        // The checkout's own load ends first, so it cannot replace the success route afterwards.
        try await withTimeout(2.0) { [self] in
            while case .initializing = checkoutScope.currentState { await Task.yield() }
        }
        sut.start()

        sut.submit()

        _ = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(repository.payCallCount, 1)
        guard case let .success(result) = checkoutScope.navigationState else {
            return XCTFail("Expected the success route, got \(checkoutScope.navigationState)")
        }
        XCTAssertEqual(result.status, .pending)
        XCTAssertEqual((result.additionalInfo as? MultibancoCheckoutAdditionalInfo)?.reference, "123 456 789")
    }

    func test_submit_paymentCompletedAtCreation_endsOnTheSuccessRouteWithoutAVoucher() async throws {
        try await withTimeout(2.0) { [self] in
            while case .initializing = checkoutScope.currentState { await Task.yield() }
        }
        repository.payResults = [.success(.completed(MockMultibancoRepository.completedResult))]

        sut.submit()

        _ = try await awaitValue(sut.state, matching: { $0.status == .success })
        guard case let .success(result) = checkoutScope.navigationState else {
            return XCTFail("Expected the success route, got \(checkoutScope.navigationState)")
        }
        XCTAssertEqual(result.paymentId, "pay_2")
        XCTAssertNil(result.additionalInfo)
    }

    func test_submit_failureWithAPayment_reportsThePaymentToTheMerchant() async throws {
        try await withTimeout(2.0) { [self] in
            while case .initializing = checkoutScope.currentState { await Task.yield() }
        }
        let payment = PrimerCheckoutData(payment: PrimerCheckoutDataPayment(id: "pay_1", orderId: nil, paymentFailureReason: nil, status: "PENDING"))
        repository.payResults = [.failure(PaymentFailure(error: .invalidValue(key: "decodedJWTToken.intent"), checkoutData: payment))]

        sut.submit()

        _ = try await awaitValue(sut.state, matching: { if case .failure = $0.status { true } else { false } })
        guard case let .failure(_, checkoutData) = checkoutScope.navigationState else {
            return XCTFail("Expected the failure route, got \(checkoutScope.navigationState)")
        }
        XCTAssertEqual(checkoutData?.payment?.id, "pay_1")
    }

    func test_submit_twiceWhilePaying_paysOnce() async throws {
        sut.submit()
        sut.submit()

        _ = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(repository.payCallCount, 1)
    }

    func test_submit_afterAFailure_paysAgain() async throws {
        repository.payResults = [.failure(PrimerError.unknown(message: "declined")), .success(.requiresAction(MockMultibancoRepository.voucherResult))]
        sut.submit()
        _ = try await awaitValue(sut.state, matching: { if case .failure = $0.status { true } else { false } })

        sut.submit()

        _ = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(repository.payCallCount, 2)
    }

    func test_submit_failure_letsRetryPayAgain() async throws {
        repository.payResults = [.failure(PrimerError.unknown(message: "declined")), .success(.requiresAction(MockMultibancoRepository.voucherResult))]
        sut.submit()
        _ = try await awaitValue(sut.state, matching: { if case .failure = $0.status { true } else { false } })

        XCTAssertTrue(checkoutScope.canRetryPayment)
        checkoutScope.retryPayment()

        _ = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(repository.payCallCount, 2)
    }

    // MARK: - Back while the merchant decides

    func test_onBack_whileTheMerchantDecides_startsNoPaymentWhenTheMerchantContinues() async throws {
        try await backWhileTheMerchantDecides(answer: .continuePaymentCreation())
    }

    func test_onBack_whileTheMerchantDecides_showsNoErrorWhenTheMerchantAborts() async throws {
        try await backWhileTheMerchantDecides(answer: .abortPaymentCreation())
    }

    func test_submit_whenTheMerchantContinues_pays() async throws {
        let decide = try await submitAndWaitForTheMerchant()

        decide?(.continuePaymentCreation())

        _ = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(repository.payCallCount, 1)
    }

    // MARK: - Helpers

    /// Back returns to the list at once, and whatever the merchant answers later starts no payment and reports no outcome.
    private func backWhileTheMerchantDecides(answer: PrimerPaymentCreationDecision) async throws {
        let decide = try await submitAndWaitForTheMerchant()
        let outcome = checkoutScope.currentState

        sut.onBack()
        decide?(answer)

        _ = try await awaitValue(sut.state, matching: { $0.status != .submitting })
        let status = try await awaitFirst(sut.state).status
        XCTAssertEqual(status, .ready)
        XCTAssertEqual(repository.payCallCount, 0)
        XCTAssertEqual(checkoutScope.checkoutNavigator.checkoutCoordinator.navigationStack, [.paymentMethodSelection])
        XCTAssertEqual(checkoutScope.currentNavigationState, .paymentMethodSelection)
        XCTAssertEqual(checkoutScope.currentState, outcome)
    }

    /// Opens Multibanco from the list, taps Confirm and returns once the merchant is asked.
    private func submitAndWaitForTheMerchant() async throws -> ((PrimerPaymentCreationDecision) -> Void)? {
        checkoutScope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator()
        )
        _ = try await awaitValue(checkoutScope.state, matching: { if case .initializing = $0 { false } else { true } })
        sut = DefaultMultibancoScope(checkoutScope: checkoutScope, repository: repository)
        let coordinator = checkoutScope.checkoutNavigator.checkoutCoordinator
        let methodScreen = CheckoutNavigationState.paymentMethod(sut.paymentMethodType)
        coordinator.navigate(to: .paymentMethodSelection)
        coordinator.navigate(to: .paymentMethod(sut.paymentMethodType, .fromPaymentSelection))
        // The checkout sees the route later, and a route change drops a decision the merchant is still making.
        _ = try await awaitValue(checkoutScope.navigationStateStream, matching: { $0 == methodScreen })

        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        checkoutScope.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        sut.submit()
        _ = try await awaitValue(checkoutScope.isAwaitingPaymentDecisionStream, equalTo: true)
        return decide
    }
}

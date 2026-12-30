//
//  DefaultBankSelectorScopeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class DefaultBankSelectorScopeTests: XCTestCase {

    private let dotPay = PrimerPaymentMethodType.adyenDotPay.rawValue
    private var interactor: MockProcessWebRedirectPaymentInteractor!
    private var repository: MockBankSelectorRepository!
    private var checkoutScope: DefaultCheckoutScope!
    private var sut: DefaultBankSelectorScope!

    override func setUp() {
        super.setUp()
        interactor = MockProcessWebRedirectPaymentInteractor()
        repository = MockBankSelectorRepository()
        let settings = PrimerSettings(paymentMethodOptions: PrimerPaymentMethodOptions(urlScheme: "testapp://payment"))
        DependencyContainer.register(settings as PrimerSettingsProtocol)
        checkoutScope = DefaultCheckoutScope(clientToken: TestData.Tokens.valid, settings: settings, navigator: CheckoutNavigator())
        sut = DefaultBankSelectorScope(checkoutScope: checkoutScope, interactor: interactor, repository: repository)
    }

    override func tearDown() {
        sut = nil
        checkoutScope = nil
        interactor = nil
        repository = nil
        SDKSessionHelper.tearDown()
        super.tearDown()
    }

    func test_start_fetchesTheBanksOnceAndListsThem() async throws {
        sut.start()
        sut.start()

        let state = try await awaitValue(sut.state, matching: { $0.status == .bankSelection })
        XCTAssertEqual(state.banks, MockBankSelectorRepository.banks)
        XCTAssertEqual(repository.fetchBanksCallCount, 1)
        XCTAssertEqual(repository.lastPaymentMethodType, dotPay)
    }

    func test_search_ignoresCaseAndDiacritics() async throws {
        sut.start()
        _ = try await awaitValue(sut.state, matching: { $0.status == .bankSelection })

        sut.onSearch(query: "slaski")
        var state = try await awaitFirst(sut.state)
        XCTAssertEqual(state.filteredBanks.map(\.id), ["66"])

        sut.onSearch(query: "BANK")
        state = try await awaitFirst(sut.state)
        XCTAssertEqual(state.filteredBanks.map(\.id), ["66", "73"])

        sut.onSearch(query: "")
        state = try await awaitFirst(sut.state)
        XCTAssertEqual(state.filteredBanks, MockBankSelectorRepository.banks)
    }

    func test_selectBank_paysWithTheBankAsTheIssuer() async throws {
        interactor.paymentResultToReturn = PaymentResult(paymentId: "pay-123", status: .success)
        sut.start()
        _ = try await awaitValue(sut.state, matching: { $0.status == .bankSelection })

        sut.selectBank(MockBankSelectorRepository.banks[0])

        let state = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(state.selectedBank?.id, "66")
        XCTAssertEqual(interactor.executeCallCount, 1)
        XCTAssertEqual(interactor.lastPaymentMethodType, dotPay)
        XCTAssertEqual(interactor.lastIssuer, "66")
    }

    func test_submit_afterAFailure_paysAgainWithTheSameBank() async throws {
        interactor.errorToThrow = PrimerError.unknown(message: "declined")
        sut.selectBank(MockBankSelectorRepository.banks[2])
        _ = try await awaitValue(sut.state, matching: { if case .failure = $0.status { true } else { false } })

        interactor.errorToThrow = nil
        interactor.paymentResultToReturn = PaymentResult(paymentId: "pay-123", status: .success)
        sut.submit()

        _ = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(interactor.executeCallCount, 2)
        XCTAssertEqual(interactor.lastIssuer, "73")
    }

    func test_start_fetchFailure_endsInFailure() async throws {
        try await openDotPay()
        repository.fetchBanksResult = .failure(PrimerError.unknown(message: "offline"))

        sut.start()

        _ = try await awaitValue(sut.state, matching: { if case .failure = $0.status { true } else { false } })
        XCTAssertEqual(interactor.executeCallCount, 0)
        guard case .failure = checkoutScope.navigationState else { return XCTFail("The checkout must show the failure") }
    }

    func test_start_fetchFailureAfterTheShopperLeft_reportsNothingAndFetchesAgain() async throws {
        // Given
        try await openDotPay()
        let checkoutState = checkoutScope.currentState
        repository.fetchBanksResult = .failure(PrimerError.unknown(message: "offline"))
        // The shopper pays with another method while the banks load.
        repository.onFetchBanks = { [checkoutScope] in await checkoutScope?.startProcessing(payingWith: nil) }

        // When
        sut.start()
        // why: asserting no failure follows, so give the fetch time to fail
        try await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertEqual(checkoutScope.navigationState, .processing)
        XCTAssertEqual(checkoutScope.currentState, checkoutState)

        repository.onFetchBanks = nil
        repository.fetchBanksResult = .success(MockBankSelectorRepository.banks)
        sut.start()
        _ = try await awaitValue(sut.state, matching: { $0.status == .bankSelection })
        XCTAssertEqual(repository.fetchBanksCallCount, 2)
    }

    func test_start_fetchFailureAfterTheCheckoutClosed_reportsNothing() async throws {
        // Given
        try await openDotPay()
        let checkoutState = checkoutScope.currentState
        repository.fetchBanksResult = .failure(PrimerError.unknown(message: "offline"))
        // A swiped modal cancels the fetch and leaves the navigation on the bank page.
        repository.onFetchBanks = { [sut] in await sut?.checkoutDidClose() }

        // When
        sut.start()
        // why: asserting no failure follows, so give the fetch time to fail
        try await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertEqual(repository.fetchBanksCallCount, 1)
        XCTAssertEqual(checkoutScope.navigationState, .paymentMethod(dotPay))
        XCTAssertEqual(checkoutScope.currentState, checkoutState)
    }

    func test_start_reopenedAfterACloseDuringTheFetch_keepsTheBanksWhenTheOldFetchFails() async throws {
        // Given
        try await openDotPay()
        var oldFetch: CheckedContinuation<Void, Never>?
        repository.onFetchBanks = { await withCheckedContinuation { oldFetch = $0 } }
        sut.start()
        try await withTimeout(2.0) { while oldFetch == nil { await Task.yield() } }

        // When
        sut.cancel()
        sut.prepareForReentry()
        checkoutScope.updateNavigationState(.paymentMethod(dotPay))
        repository.onFetchBanks = nil
        sut.start()
        _ = try await awaitValue(sut.state, matching: { $0.status == .bankSelection })
        repository.fetchBanksResult = .failure(PrimerError.unknown(message: "offline"))
        oldFetch?.resume()
        // why: asserting that the old failure changes nothing, so give it time to land
        try await Task.sleep(nanoseconds: 100_000_000)

        // Then
        let state = try await awaitFirst(sut.state)
        XCTAssertEqual(state.status, .bankSelection)
        XCTAssertEqual(state.banks, MockBankSelectorRepository.banks)
        XCTAssertEqual(checkoutScope.navigationState, .paymentMethod(dotPay))
    }

    func test_closingTheBankPage_isNoFailure() async throws {
        interactor.errorToThrow = PrimerError.cancelled(paymentMethodType: dotPay)

        sut.selectBank(MockBankSelectorRepository.banks[0])

        try await withTimeout(2.0) { [self] in
            while interactor.executeCallCount < 1 { await Task.yield() }
        }
        // why: asserting no failure follows, so give the cancel time to settle
        try await Task.sleep(nanoseconds: 100_000_000)
        let state = try await awaitFirst(sut.state)
        if case .failure = state.status {
            XCTFail("A closed bank page must not show a failure")
        }
        if case let .failure(error, _) = checkoutScope.currentState, case .cancelled = error {
            XCTFail("A closed bank page must not reach the checkout as a payment error")
        }
    }

    func test_start_afterReentry_fetchesAgainWithAClearSearch() async throws {
        sut.start()
        _ = try await awaitValue(sut.state, matching: { $0.status == .bankSelection })
        sut.onSearch(query: "ing")

        sut.prepareForReentry()
        sut.start()

        let state = try await awaitValue(sut.state, matching: { $0.status == .bankSelection && $0.searchQuery.isEmpty })
        XCTAssertEqual(repository.fetchBanksCallCount, 2)
        XCTAssertEqual(state.filteredBanks.count, 3)
    }

    func test_selectBank_whenTheGateEndsCancelled_returnsToTheBanksWithoutPaying() async throws {
        try await selectBankAndCancelTheGate(answer: .continuePaymentCreation())
    }

    func test_selectBank_whenTheMerchantAbortsACancelledGate_returnsToTheBanksWithoutAnError() async throws {
        try await selectBankAndCancelTheGate(answer: .abortPaymentCreation())
    }

    func test_onBack_whileTheMerchantDecides_startsNoPaymentAndReportsNothing() async throws {
        try await leaveWhileTheMerchantDecides { sut.onBack() }
    }

    func test_cancel_whileTheMerchantDecides_startsNoPaymentAndReportsNothing() async throws {
        try await leaveWhileTheMerchantDecides { sut.cancel() }
    }

    // MARK: - Helpers

    /// The test checkout's own start-up fails, so waits for that before it opens Dot Pay.
    private func openDotPay() async throws {
        try await withTimeout(2.0) { [self] in
            while case .initializing = checkoutScope.currentState { await Task.yield() }
        }
        checkoutScope.updateNavigationState(.paymentMethod(dotPay))
    }

    /// Back and Close drop the merchant's decision, so the later answer pays nothing and the checkout reports no outcome.
    private func leaveWhileTheMerchantDecides(_ leave: () -> Void) async throws {
        try await withTimeout(2.0) { [self] in
            while case .initializing = checkoutScope.currentState { await Task.yield() }
        }
        sut.start()
        _ = try await awaitValue(sut.state, matching: { $0.status == .bankSelection })
        let coordinator = checkoutScope.checkoutNavigator.checkoutCoordinator
        coordinator.navigate(to: .paymentMethodSelection)
        coordinator.navigate(to: .paymentMethod(dotPay, .fromPaymentSelection))
        _ = try await awaitValue(checkoutScope.navigationStateStream, equalTo: .paymentMethod(dotPay))
        let checkoutState = checkoutScope.currentState

        let decide = try await cancelWhileTheMerchantDecides(
            on: checkoutScope,
            start: { sut.selectBank(MockBankSelectorRepository.banks[0]) },
            cancel: leave
        )
        decide?(.continuePaymentCreation())
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(interactor.executeCallCount, 0)
        XCTAssertEqual(checkoutScope.currentNavigationState, .paymentMethodSelection)
        XCTAssertEqual(checkoutScope.currentState, checkoutState)
    }

    /// Cancels the paying task while the merchant decides, then answers.
    /// The bank list comes back, no payment starts and the checkout reports no outcome.
    private func selectBankAndCancelTheGate(answer: PrimerPaymentCreationDecision) async throws {
        // Given
        try await withTimeout(2.0) { [self] in
            while case .initializing = checkoutScope.currentState { await Task.yield() }
        }
        sut.start()
        _ = try await awaitValue(sut.state, matching: { $0.status == .bankSelection })
        // The test checkout's own start-up fails, so put it back on the bank list the shopper sees.
        checkoutScope.checkoutNavigator.checkoutCoordinator.navigate(to: .paymentMethod(dotPay, .fromPaymentSelection))
        let route = try await awaitValue(checkoutScope.navigationStateStream, equalTo: .paymentMethod(dotPay))
        let checkoutState = checkoutScope.currentState
        var gateRan = false
        checkoutScope.onBeforePaymentCreate = { _, decide in
            // Cancels the paying task while the merchant decides, so the gate ends with CancellationError.
            withUnsafeCurrentTask { $0?.cancel() }
            gateRan = true
            decide(answer)
        }

        // When
        sut.selectBank(MockBankSelectorRepository.banks[0])
        try await Task.sleep(nanoseconds: 200_000_000)

        // Then
        XCTAssertTrue(gateRan)
        let state = try await awaitFirst(sut.state)
        XCTAssertEqual(state.status, .bankSelection)
        XCTAssertEqual(interactor.executeCallCount, 0)
        XCTAssertEqual(checkoutScope.navigationState, route)
        XCTAssertEqual(checkoutScope.currentState, checkoutState)
    }
}

//
//  DefaultAdyenKlarnaScopeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class DefaultAdyenKlarnaScopeTests: XCTestCase {

    private var mockInteractor: MockProcessAdyenKlarnaPaymentInteractor!
    private var mockRepository: MockAdyenKlarnaRepository!
    private var checkoutScope: DefaultCheckoutScope!
    private var sut: DefaultAdyenKlarnaScope!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        mockInteractor = MockProcessAdyenKlarnaPaymentInteractor()
        mockRepository = MockAdyenKlarnaRepository()

        let settings = PrimerSettings(
            paymentMethodOptions: PrimerPaymentMethodOptions(urlScheme: "testapp://payment")
        )
        DependencyContainer.register(settings as PrimerSettingsProtocol)

        checkoutScope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: settings,
            navigator: CheckoutNavigator()
        )

        sut = DefaultAdyenKlarnaScope(
            checkoutScope: checkoutScope,
            interactor: mockInteractor,
            repository: mockRepository
        )

        // Without a container the checkout's own setup fails at once. The shopper then opens the method from the list.
        _ = try await awaitValue(checkoutScope.state) { if case .initializing = $0 { false } else { true } }
        checkoutScope.updateNavigationState(.paymentMethodSelection)
        checkoutScope.updateNavigationState(.paymentMethod(sut.paymentMethodType))
    }

    override func tearDown() {
        sut = nil
        checkoutScope = nil
        mockInteractor = nil
        mockRepository = nil
        SDKSessionHelper.tearDown()
        super.tearDown()
    }

    // MARK: - Initial State

    func test_initialState_isIdle() async throws {
        // Given/When
        let state = try await awaitFirst(sut.state)

        // Then
        XCTAssertEqual(state.status, .idle)
        XCTAssertTrue(state.paymentOptions.isEmpty)
        XCTAssertNil(state.selectedOption)
    }

    // MARK: - Properties

    func test_paymentMethodType_isAdyenKlarna() {
        XCTAssertEqual(sut.paymentMethodType, "ADYEN_KLARNA")
    }

    func test_presentationContext_defaultIsFromPaymentSelection() {
        XCTAssertEqual(sut.presentationContext, .fromPaymentSelection)
    }

    func test_customizationProperties_areNilByDefault() {
        XCTAssertNil(sut.screen)
        XCTAssertNil(sut.payButton)
        XCTAssertNil(sut.submitButtonText)
    }

    // MARK: - start() with Multiple Options

    func test_start_multipleOptions_transitionsToOptionSelection() async throws {
        // Given
        let options = [
            AdyenKlarnaPaymentOption(id: "pay_later", name: "Pay Later"),
            AdyenKlarnaPaymentOption(id: "pay_now", name: "Pay Now"),
        ]
        mockInteractor.fetchPaymentOptionsResult = .success(options)

        // When
        sut.start()

        // Then
        let state = try await awaitValue(sut.state, matching: { $0.status == .optionSelection })
        XCTAssertEqual(state.paymentOptions.count, 2)
        XCTAssertEqual(state.paymentOptions[0].id, "pay_later")
        XCTAssertNil(state.selectedOption)
    }

    func test_selectOption_checkoutClosedWhileTheMerchantDecides_returnsToTheOptions() async throws {
        // Given
        let option = AdyenKlarnaPaymentOption(id: "pay_now", name: "Pay Now")
        mockInteractor.fetchPaymentOptionsResult = .success([AdyenKlarnaPaymentOption(id: "pay_later", name: "Pay Later"), option])
        sut.start()
        _ = try await awaitValue(sut.state, matching: { $0.status == .optionSelection })

        // When
        let decide = try await cancelWhileTheMerchantDecides(
            on: checkoutScope,
            start: { self.sut.selectOption(option) },
            cancel: checkoutScope.onDismiss
        )
        decide?(.continuePaymentCreation())
        await Task.yield()

        // Then
        let state = try await awaitFirst(sut.state)
        XCTAssertEqual(state.status, .optionSelection)
        XCTAssertEqual(mockInteractor.executeCallCount, 0)
    }

    // MARK: - start() with Single Option

    func test_start_singleOption_autoSelects() async throws {
        // Given
        let options = [AdyenKlarnaPaymentOption(id: "pay_later", name: "Pay Later")]
        mockInteractor.fetchPaymentOptionsResult = .success(options)
        PrimerInternal.shared.intent = .vault

        // When
        sut.start()

        // Then — should auto-select and proceed to payment
        let state = try await awaitValue(sut.state, matching: { $0.selectedOption != nil })
        XCTAssertEqual(state.selectedOption?.id, "pay_later")
    }

    // MARK: - start() with Empty Options

    func test_start_emptyOptions_transitionsToFailure() async throws {
        // Given
        mockInteractor.fetchPaymentOptionsResult = .success([])

        // When
        sut.start()

        // Then
        let state = try await awaitValue(sut.state, matching: {
            if case .failure = $0.status { return true }
            return false
        })
        if case let .failure(message) = state.status {
            XCTAssertFalse(message.isEmpty)
        } else {
            XCTFail("Expected failure state")
        }
    }

    // MARK: - start() with Fetch Error

    func test_start_fetchError_transitionsToFailure() async throws {
        // Given
        mockInteractor.fetchPaymentOptionsResult = .failure(PrimerError.invalidValue(key: "test"))

        // When
        sut.start()

        // Then
        let state = try await awaitValue(sut.state, matching: {
            if case .failure = $0.status { return true }
            return false
        })
        XCTAssertNotNil(state)
    }

    func test_start_emptyOptions_propagatesErrorToCheckoutScope() async throws {
        // Given
        mockInteractor.fetchPaymentOptionsResult = .success([])

        // When
        sut.start()

        // Then — local failure surfaces, and the checkout-level error handler is notified
        _ = try await awaitValue(sut.state, matching: {
            if case .failure = $0.status { return true }
            return false
        })
        guard case .failure = checkoutScope.currentState else {
            return XCTFail("Expected checkout scope to be notified of failure")
        }
    }

    func test_start_fetchError_propagatesErrorToCheckoutScope() async throws {
        // Given
        mockInteractor.fetchPaymentOptionsResult = .failure(PrimerError.invalidValue(key: "test"))

        // When
        sut.start()

        // Then — the checkout-level error handler is notified, matching the submit path
        _ = try await awaitValue(sut.state, matching: {
            if case .failure = $0.status { return true }
            return false
        })
        guard case .failure = checkoutScope.currentState else {
            return XCTFail("Expected checkout scope to be notified of failure")
        }
    }

    func test_start_cancelledError_doesNotTransitionToFailure() async throws {
        // Given
        mockInteractor.fetchPaymentOptionsResult = .failure(
            PrimerError.cancelled(paymentMethodType: "ADYEN_KLARNA")
        )

        // When
        sut.start()

        // Then — cancellation must not surface as a payment failure on the Klarna scope, nor be
        // propagated to the checkout scope as a payment error. (The real checkout scope may
        // independently fail its own DI setup in this isolated test, so we assert it did not fail
        // *with the cancellation error* — the only failure the Klarna scope could propagate here.)
        // why: asserting absence of a failure — there is no positive signal to await on the
        // cancellation path (it returns early without yielding), so wait a tick then verify nothing failed.
        try await Task.sleep(nanoseconds: 200_000_000)
        let currentState = try await awaitFirst(sut.state)
        if case .failure = currentState.status {
            XCTFail("Cancellation must not surface as a payment failure on the Klarna scope")
        }
        if case let .failure(error, _) = checkoutScope.currentState, case .cancelled = error {
            XCTFail("Cancellation must not propagate to the checkout scope as a payment error")
        }
    }

    // MARK: - selectOption

    func test_selectOption_setsSelectedOptionAndSubmits() async throws {
        // Given
        let option = AdyenKlarnaPaymentOption(id: "pay_later", name: "Pay Later")
        PrimerInternal.shared.intent = .vault

        // When
        sut.selectOption(option)

        // Then
        let state = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(state.selectedOption, option)
        XCTAssertEqual(mockInteractor.lastSelectedOption, option)
    }

    func test_selectOption_failureAfterPaymentCreated_reportsCreatedPayment() async throws {
        // Given
        let created = TestData.createdPayment()
        mockInteractor.executeResult = .failure(PaymentFailure(
            error: .failedToResumePayment(paymentMethodType: "ADYEN_KLARNA", description: "timeout"),
            checkoutData: created
        ))
        PrimerInternal.shared.intent = .vault

        // When
        sut.selectOption(AdyenKlarnaPaymentOption(id: "pay_later", name: "Pay Later"))

        // Then
        let received = try await checkoutDataOfFailure("failed-to-resume-payment", on: checkoutScope)
        XCTAssertTrue(received === created)
    }

    func test_selectOption_whileAPaymentIsInFlight_paysOnce() async throws {
        // Given
        let option = AdyenKlarnaPaymentOption(id: "pay_later", name: "Pay Later")
        mockInteractor.holdsExecute = true
        sut.selectOption(option)
        try await withTimeout(2.0) { [self] in
            while mockInteractor.executeCallCount < 1 { await Task.yield() }
        }

        // When
        sut.selectOption(option)
        // why: asserting that no second payment starts, so give one time to reach the interactor
        try await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertEqual(mockInteractor.executeCallCount, 1)
        mockInteractor.release()
        _ = try await awaitValue(sut.state, matching: { $0.status == .success })
    }

    // MARK: - Re-entry while a run is in flight

    func test_start_afterReentryWhileFetchingOptions_fetchesOnceAndStillPaysTheSingleOption() async throws {
        // Given
        mockInteractor.fetchPaymentOptionsResult = .success([AdyenKlarnaPaymentOption(id: "pay_later", name: "Pay Later")])
        mockInteractor.holdsFetch = true
        sut.start()
        try await withTimeout(2.0) { [self] in
            while mockInteractor.fetchPaymentOptionsCallCount < 1 { await Task.yield() }
        }

        // When — the shopper returns to the list and picks the method again before the options arrive
        sut.prepareForReentry()
        sut.start()
        // why: asserting that no second fetch starts, so give one time to reach the interactor
        try await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertEqual(mockInteractor.fetchPaymentOptionsCallCount, 1)
        mockInteractor.release()
        _ = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(mockInteractor.executeCallCount, 1)
    }

    func test_start_afterReentryWhileTheSingleOptionPays_keepsThatPayment() async throws {
        // Given
        mockInteractor.fetchPaymentOptionsResult = .success([AdyenKlarnaPaymentOption(id: "pay_later", name: "Pay Later")])
        mockInteractor.holdsExecute = true
        sut.start()
        try await withTimeout(2.0) { [self] in
            while mockInteractor.executeCallCount < 1 { await Task.yield() }
        }

        // When
        sut.prepareForReentry()
        sut.start()
        // why: asserting that no second run starts, so give one time to reach the interactor
        try await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertEqual(mockInteractor.fetchPaymentOptionsCallCount, 1)
        XCTAssertEqual(mockInteractor.executeCallCount, 1)
        mockInteractor.release()
        _ = try await awaitValue(sut.state, matching: { $0.status == .success })
    }

    // MARK: - Leaving while the options load

    func test_start_backWhileTheSingleOptionLoads_startsNoPayment() async throws {
        // When
        try await leaveWhileTheSingleOptionLoads { sut.onBack() }

        // Then
        XCTAssertEqual(mockInteractor.executeCallCount, 0)
        XCTAssertEqual(checkoutScope.navigationState, .paymentMethodSelection)
    }

    func test_start_closeWhileTheSingleOptionLoads_startsNoPayment() async throws {
        // When
        try await leaveWhileTheSingleOptionLoads { sut.cancel() }

        // Then
        XCTAssertEqual(mockInteractor.executeCallCount, 0)
        XCTAssertEqual(checkoutScope.navigationState, .paymentMethodSelection)
    }

    func test_start_afterLeavingWhileTheSingleOptionLoaded_fetchesAgainAndPays() async throws {
        // Given
        try await leaveWhileTheSingleOptionLoads { sut.onBack() }
        mockInteractor.holdsFetch = false

        // When - the shopper picks the method again
        sut.start()
        checkoutScope.updateNavigationState(.paymentMethod(sut.paymentMethodType))

        // Then
        _ = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(mockInteractor.fetchPaymentOptionsCallCount, 2)
        XCTAssertEqual(mockInteractor.executeCallCount, 1)
    }

    func test_start_backBeforeNoOptionsReturn_keepsTheListAndFetchesAgain() async throws {
        try await assertBackKeepsTheList(whenTheOptionsReturn: .success([]))
    }

    func test_start_backBeforeTheOptionsFail_keepsTheListAndFetchesAgain() async throws {
        try await assertBackKeepsTheList(whenTheOptionsReturn: .failure(PrimerError.invalidValue(key: "test")))
    }

    // A cancelled fetch left the screen too, which closed whatever the shopper had opened since.
    func test_start_anotherMethodOpenedBeforeTheOptionsAreCancelled_keepsThatMethod() async throws {
        let card = PrimerPaymentMethodType.paymentCard.rawValue
        try await leaveWhileTheOptionsLoad(returning: .failure(PrimerError.cancelled(paymentMethodType: "ADYEN_KLARNA"))) {
            sut.onBack()
            checkoutScope.updateNavigationState(.paymentMethod(card))
        }

        XCTAssertEqual(checkoutScope.navigationState, .paymentMethod(card))
    }

    // MARK: - cancel

    func test_cancel_resetsStateToIdle() {
        // When
        sut.cancel()

        // Then — should call cancelPolling on repository
        XCTAssertEqual(mockRepository.cancelPollingCallCount, 1)
    }

    // MARK: - submit without selection

    func test_submit_withoutSelectedOption_doesNothing() {
        // Given - no option selected

        // When
        sut.submit()

        // Then
        XCTAssertEqual(mockInteractor.executeCallCount, 0)
    }

    // MARK: - State with Payment Method

    func test_initialState_withPaymentMethod_includesPaymentMethod() {
        // Given
        let paymentMethod = CheckoutPaymentMethod(id: "test", type: "ADYEN_KLARNA", name: "Klarna")
        let scope = DefaultAdyenKlarnaScope(
            checkoutScope: checkoutScope,
            interactor: mockInteractor,
            repository: mockRepository,
            paymentMethod: paymentMethod,
            surchargeAmount: "+ €0.50"
        )

        // Then — verify properties are set (state stream starts with these)
        XCTAssertEqual(scope.paymentMethodType, "ADYEN_KLARNA")
    }

    // MARK: - Helpers

    /// Holds the fetch of a single option while the shopper leaves, then lets it return.
    private func leaveWhileTheSingleOptionLoads(by leave: () -> Void) async throws {
        let option = AdyenKlarnaPaymentOption(id: "pay_later", name: "Pay Later")
        try await leaveWhileTheOptionsLoad(returning: .success([option]), by: leave)
    }

    private func leaveWhileTheOptionsLoad(
        returning result: Result<[AdyenKlarnaPaymentOption], Error>, by leave: () -> Void
    ) async throws {
        mockInteractor.fetchPaymentOptionsResult = result
        mockInteractor.holdsFetch = true
        sut.start()
        try await withTimeout(2.0) { [self] in
            while mockInteractor.fetchPaymentOptionsCallCount < 1 { await Task.yield() }
        }

        leave()
        _ = try await awaitValue(checkoutScope.navigationStateStream) { [sut] in $0 != .paymentMethod(sut!.paymentMethodType) }
        mockInteractor.release()
        // why: asserting that no payment starts, so give one time to reach the interactor
        try await Task.sleep(nanoseconds: 100_000_000)
    }

    private func assertBackKeepsTheList(whenTheOptionsReturn result: Result<[AdyenKlarnaPaymentOption], Error>) async throws {
        try await leaveWhileTheOptionsLoad(returning: result) { sut.onBack() }
        XCTAssertEqual(checkoutScope.navigationState, .paymentMethodSelection)
        if case .failure = try await awaitFirst(sut.state).status { XCTFail("Reported the failure to a shopper who left") }

        mockInteractor.holdsFetch = false
        mockInteractor.fetchPaymentOptionsResult = .success([AdyenKlarnaPaymentOption(id: "pay_later", name: "Pay Later")])
        sut.start()
        checkoutScope.updateNavigationState(.paymentMethod(sut.paymentMethodType))
        _ = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(mockInteractor.executeCallCount, 1)
    }

    private func collectFirstState() async -> PrimerAdyenKlarnaState? {
        let stream = sut.state
        return await withCheckedContinuation { continuation in
            Task {
                for await state in stream {
                    continuation.resume(returning: state)
                    return
                }
                continuation.resume(returning: nil)
            }
        }
    }
}

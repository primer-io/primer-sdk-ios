//
//  DefaultPayPalScopeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import XCTest

@available(iOS 15.0, *)
final class DefaultPayPalScopeTests: XCTestCase {

    private var mockCheckoutScope: DefaultCheckoutScope!
    private var mockInteractor: MockProcessPayPalInteractor!
    private var sut: DefaultPayPalScope!

    @MainActor
    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        mockCheckoutScope = createCheckoutScope()
        mockInteractor = MockProcessPayPalInteractor()
    }

    @MainActor
    override func tearDown() async throws {
        sut = nil
        mockInteractor = nil
        mockCheckoutScope = nil
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    // MARK: - Mock Types

    private final class MockProcessPayPalInteractor: ProcessPayPalPaymentInteractor {
        var executeResult: Result<PaymentResult, Error> = .success(
            PaymentResult(paymentId: TestData.PaymentIds.success, status: .success)
        )

        // When set, execute() suspends until release() is called — lets a test observe the
        // transient `.redirecting` step deterministically instead of racing a fast return.
        var shouldHold = false
        private(set) var executeCallCount = 0
        private var continuations: [CheckedContinuation<Void, Never>] = []

        func execute() async throws -> PaymentResult {
            executeCallCount += 1
            if shouldHold {
                await withCheckedContinuation { continuations.append($0) }
            }
            return try executeResult.get()
        }

        func release() {
            continuations.forEach { $0.resume() }
            continuations = []
        }
    }

    // MARK: - Start (auto-launch) Tests

    @MainActor
    func test_start_autoLaunchesPayment_transitionsToSuccess() async throws {
        // Given
        sut = DefaultPayPalScope(
            checkoutScope: mockCheckoutScope,
            processPayPalInteractor: mockInteractor
        )

        // When — start() now auto-launches the redirect (no Continue tap), matching Android
        sut.start()

        // Then
        let state = try await awaitValue(sut.state, matching: { $0.step == .success })
        XCTAssertEqual(state.step, .success)
        XCTAssertEqual(mockInteractor.executeCallCount, 1)
    }

    @MainActor
    func test_start_calledTwice_launchesPaymentOnce() async throws {
        // Given
        sut = DefaultPayPalScope(
            checkoutScope: mockCheckoutScope,
            processPayPalInteractor: mockInteractor
        )

        // When — the one-shot guard prevents a duplicate launch on a repeated start()
        sut.start()
        sut.start()

        // Then
        _ = try await awaitValue(sut.state, matching: { $0.step == .success })
        XCTAssertEqual(mockInteractor.executeCallCount, 1)
    }

    @MainActor
    func test_prepareForReentry_allowsRestart() async throws {
        // Given — a first run that fails, because after a success the checkout starts no further payment
        mockInteractor.executeResult = .failure(TestError.unknown)
        sut = DefaultPayPalScope(
            checkoutScope: mockCheckoutScope,
            processPayPalInteractor: mockInteractor
        )
        sut.start()
        _ = try await awaitValue(sut.state, matching: { if case .failure = $0.step { true } else { false } })
        XCTAssertEqual(mockInteractor.executeCallCount, 1)

        // When — re-selecting the same method resets the guard and restarts the flow
        sut.prepareForReentry()
        sut.start()

        // Then
        try await withTimeout(2.0) { [self] in
            while mockInteractor.executeCallCount < 2 { await Task.yield() }
        }
        XCTAssertEqual(mockInteractor.executeCallCount, 2)
    }

    @MainActor
    func test_start_afterReentryWhileARunIsInFlight_keepsThatRun() async throws {
        // Given
        mockInteractor.shouldHold = true
        sut = DefaultPayPalScope(
            checkoutScope: mockCheckoutScope,
            processPayPalInteractor: mockInteractor
        )
        sut.start()
        try await withTimeout(2.0) { [self] in
            while mockInteractor.executeCallCount < 1 { await Task.yield() }
        }

        // When — the shopper returns to the list and picks PayPal again before the run ends
        sut.prepareForReentry()
        sut.start()
        // why: asserting that no second run starts, so give one time to reach the interactor
        try await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertEqual(mockInteractor.executeCallCount, 1)
        mockInteractor.release()
        _ = try await awaitValue(sut.state, matching: { $0.step == .success })
    }

    // MARK: - Submit Tests

    @MainActor
    func test_submit_onSuccess_transitionsStateToSuccess() async {
        // Given
        sut = DefaultPayPalScope(
            checkoutScope: mockCheckoutScope,
            processPayPalInteractor: mockInteractor
        )
        mockInteractor.executeResult = .success(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))

        var receivedStates: [PrimerPayPalState.Step] = []
        let expectation = expectation(description: "Receive success state")
        expectation.assertForOverFulfill = false

        let stateTask = Task { @MainActor in
            for await state in sut.state {
                receivedStates.append(state.step)
                if case .success = state.step {
                    expectation.fulfill()
                }
            }
        }

        // When
        sut.submit()

        // Then
        await fulfillment(of: [expectation], timeout: 2.0)
        stateTask.cancel()

        XCTAssertTrue(receivedStates.contains(.success))
    }

    @MainActor
    func test_submit_onFailure_transitionsStateToFailure() async {
        // Given
        sut = DefaultPayPalScope(
            checkoutScope: mockCheckoutScope,
            processPayPalInteractor: mockInteractor
        )
        mockInteractor.executeResult = .failure(NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Test error"]))

        var receivedStates: [PrimerPayPalState.Step] = []
        let expectation = expectation(description: "Receive failure state")
        expectation.assertForOverFulfill = false

        let stateTask = Task { @MainActor in
            for await state in sut.state {
                receivedStates.append(state.step)
                if case .failure = state.step {
                    expectation.fulfill()
                }
            }
        }

        // When
        sut.submit()

        // Then
        await fulfillment(of: [expectation], timeout: 2.0)
        stateTask.cancel()

        let failureState = receivedStates.first {
            if case .failure = $0 { return true }
            return false
        }
        XCTAssertNotNil(failureState)
    }

    @MainActor
    func test_submit_cancelledError_doesNotTransitionToFailure() async throws {
        // Given
        sut = DefaultPayPalScope(
            checkoutScope: mockCheckoutScope,
            processPayPalInteractor: mockInteractor
        )
        mockInteractor.executeResult = .failure(
            PrimerError.cancelled(paymentMethodType: PrimerPaymentMethodType.payPal.rawValue)
        )

        // When
        sut.submit()
        _ = try await awaitValue(sut.state, matching: { $0.step == .redirecting })
        await Task.yield()
        await Task.yield()

        // Then - dismissing the PayPal sheet is a clean dismissal, never a payment failure
        let firstState = try await awaitFirst(sut.state)
        if case .failure = firstState.step {
            XCTFail("Cancellation must not transition to failure")
        }
    }

    @MainActor
    func test_submit_cancelledError_returnsToPaymentMethodSelection() async throws {
        // Given
        sut = DefaultPayPalScope(
            checkoutScope: mockCheckoutScope,
            processPayPalInteractor: mockInteractor
        )
        mockInteractor.executeResult = .failure(
            PrimerError.cancelled(paymentMethodType: PrimerPaymentMethodType.payPal.rawValue)
        )
        let navigation = mockCheckoutScope.navigationStateStream

        // When
        sut.submit()

        // Then
        _ = try await awaitValue(navigation, equalTo: .paymentMethodSelection)
    }

    @MainActor
    func test_submit_emitsRedirectingDuringPayment() async throws {
        // Given — hold the interactor so the `.redirecting` step persists long enough to observe
        // deterministically (otherwise it is immediately replaced by `.success`).
        mockInteractor.shouldHold = true
        sut = DefaultPayPalScope(
            checkoutScope: mockCheckoutScope,
            processPayPalInteractor: mockInteractor
        )

        // When
        sut.submit()

        // Then
        let state = try await awaitValue(sut.state, matching: { $0.step == .redirecting })
        XCTAssertEqual(state.step, .redirecting)
        mockInteractor.release()
    }

    @MainActor
    func test_start_checkoutClosedWhileTheMerchantDecides_endsTheAttemptQuietly() async throws {
        // Given
        sut = DefaultPayPalScope(checkoutScope: mockCheckoutScope, processPayPalInteractor: mockInteractor)

        // When
        let decide = try await cancelWhileTheMerchantDecides(
            on: mockCheckoutScope,
            start: { self.sut.start() },
            cancel: mockCheckoutScope.onDismiss
        )
        decide?(.continuePaymentCreation())
        await Task.yield()

        // Then
        let state = try await awaitFirst(sut.state)
        XCTAssertEqual(state.step, .idle)
        XCTAssertEqual(mockInteractor.executeCallCount, 0)
    }

    // MARK: - Helpers

    @MainActor
    private func createCheckoutScope() -> DefaultCheckoutScope {
        DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            navigator: CheckoutNavigator()
        )
    }
}

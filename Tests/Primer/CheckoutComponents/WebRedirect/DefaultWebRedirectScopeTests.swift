//
//  DefaultWebRedirectScopeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import AuthenticationServices
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import XCTest

@available(iOS 15.0, *)
final class DefaultWebRedirectScopeTests: XCTestCase {

    private var mockInteractor: MockProcessWebRedirectPaymentInteractor!
    private var mockRepository: MockWebRedirectRepository!
    private var mockAnalytics: MockTrackingAnalyticsInteractor!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        mockInteractor = MockProcessWebRedirectPaymentInteractor()
        mockRepository = MockWebRedirectRepository()
        mockAnalytics = MockTrackingAnalyticsInteractor()
    }

    override func tearDown() async throws {
        mockInteractor = nil
        mockRepository = nil
        mockAnalytics = nil
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    // MARK: - Initialization Tests

    @MainActor
    func test_init_defaultPresentationContext_isFromPaymentSelection() {
        // Given / When
        let scope = createScope()

        // Then
        XCTAssertEqual(scope.presentationContext, .fromPaymentSelection)
    }

    @MainActor
    func test_init_directPresentationContext_isDirect() {
        // Given / When
        let scope = createScope(presentationContext: .direct)

        // Then
        XCTAssertEqual(scope.presentationContext, .direct)
    }

    @MainActor
    func test_init_paymentMethodType_isSet() {
        // Given / When
        let scope = createScope(paymentMethodType: "TWINT")

        // Then
        XCTAssertEqual(scope.paymentMethodType, "TWINT")
    }

    @MainActor
    func test_init_customizationPropertiesAreNil() {
        // Given / When
        let scope = createScope()

        // Then
        XCTAssertNil(scope.screen)
        XCTAssertNil(scope.payButton)
        XCTAssertNil(scope.submitButtonText)
    }

    @MainActor
    func test_init_stateIsIdle() async throws {
        // Given
        let scope = createScope()

        // When
        let firstState = try await awaitFirst(scope.state)

        // Then
        XCTAssertEqual(firstState.status, .idle)
    }

    @MainActor
    func test_init_withPaymentMethod_stateContainsPaymentMethod() async throws {
        // Given
        let paymentMethod = CheckoutPaymentMethod(
            id: "twint-1",
            type: "TWINT",
            name: "Twint"
        )

        // When
        let scope = createScope(paymentMethod: paymentMethod)
        let firstState = try await awaitFirst(scope.state)

        // Then
        XCTAssertEqual(firstState.paymentMethod, paymentMethod)
    }

    @MainActor
    func test_init_withSurcharge_stateContainsSurcharge() async throws {
        // Given / When
        let scope = createScope(surchargeAmount: "+ $0.50")
        let firstState = try await awaitFirst(scope.state)

        // Then
        XCTAssertEqual(firstState.surchargeAmount, "+ $0.50")
    }

    // MARK: - UI Customization Tests

    @MainActor
    func test_submitButtonText_canBeSet() {
        // Given
        let scope = createScope()

        // When
        scope.submitButtonText = "Pay with Twint"

        // Then
        XCTAssertEqual(scope.submitButtonText, "Pay with Twint")
    }

    // MARK: - start (auto-launch) Tests

    @MainActor
    func test_start_autoLaunchesPayment_callsInteractorExecute() async throws {
        // Given
        mockInteractor.paymentResultToReturn = PaymentResult(
            paymentId: TestData.PaymentIds.success,
            status: .success,
            paymentMethodType: "ADYEN_SOFORT"
        )
        let scope = createScope(paymentMethodType: "ADYEN_SOFORT")

        // When — start() now auto-launches the redirect (no Continue tap), matching Android
        scope.start()

        // Then
        _ = try await awaitValue(scope.state, matching: { $0.status == .success })
        XCTAssertEqual(mockInteractor.executeCallCount, 1)
        XCTAssertEqual(mockInteractor.lastPaymentMethodType, "ADYEN_SOFORT")
    }

    @MainActor
    func test_start_calledTwice_launchesPaymentOnce() async throws {
        // Given
        mockInteractor.paymentResultToReturn = PaymentResult(
            paymentId: TestData.PaymentIds.success,
            status: .success,
            paymentMethodType: "ADYEN_SOFORT"
        )
        let scope = createScope()

        // When — the one-shot guard prevents a duplicate launch on a repeated start()
        scope.start()
        scope.start()

        // Then
        _ = try await awaitValue(scope.state, matching: { $0.status == .success })
        XCTAssertEqual(mockInteractor.executeCallCount, 1)
    }

    @MainActor
    func test_prepareForReentry_allowsRestart() async throws {
        // Given — a first run that fails, because after a success the checkout starts no further payment
        mockInteractor.errorToThrow = TestError.unknown
        let scope = createScope()
        scope.start()
        _ = try await awaitValue(scope.state, matching: { if case .failure = $0.status { true } else { false } })
        XCTAssertEqual(mockInteractor.executeCallCount, 1)

        // When — re-selecting the same method resets the guard and restarts the flow
        scope.prepareForReentry()
        scope.start()

        // Then
        try await withTimeout(2.0) { [self] in
            while mockInteractor.executeCallCount < 2 { await Task.yield() }
        }
        XCTAssertEqual(mockInteractor.executeCallCount, 2)
    }

    @MainActor
    func test_start_afterReentryWhileARunIsInFlight_keepsThatRun() async throws {
        // Given
        mockInteractor.paymentResultToReturn = PaymentResult(
            paymentId: TestData.PaymentIds.success,
            status: .success,
            paymentMethodType: "ADYEN_SOFORT"
        )
        mockInteractor.shouldHold = true
        let scope = createScope()
        scope.start()
        try await withTimeout(2.0) { [self] in
            while mockInteractor.executeCallCount < 1 { await Task.yield() }
        }

        // When — the shopper returns to the list and picks the method again before the run ends
        scope.prepareForReentry()
        scope.start()
        // why: asserting that no second run starts, so give one time to reach the interactor
        try await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertEqual(mockInteractor.executeCallCount, 1)
        mockInteractor.release()
        _ = try await awaitValue(scope.state, matching: { $0.status == .success })
    }

    // MARK: - State AsyncStream Tests

    @MainActor
    func test_state_emitsInitialState() async throws {
        // Given
        let scope = createScope()

        // When
        let firstState = try await awaitFirst(scope.state)

        // Then
        XCTAssertNotNil(firstState)
        XCTAssertEqual(firstState.status, .idle)
    }

    // MARK: - submit / performPayment Success Tests

    @MainActor
    func test_submit_successfulPayment_transitionsToSuccess() async throws {
        // Given
        let expectedResult = PaymentResult(
            paymentId: TestData.PaymentIds.success,
            status: .success,
            paymentMethodType: "ADYEN_SOFORT"
        )
        mockInteractor.paymentResultToReturn = expectedResult
        let scope = createScope()

        // When
        scope.submit()

        // Then
        let state = try await awaitValue(scope.state, matching: { $0.status == .success })
        XCTAssertEqual(state.status, .success)
    }

    @MainActor
    func test_submit_callsInteractorExecute() async throws {
        // Given
        mockInteractor.paymentResultToReturn = PaymentResult(
            paymentId: TestData.PaymentIds.success,
            status: .success,
            paymentMethodType: "ADYEN_SOFORT"
        )
        let scope = createScope(paymentMethodType: "ADYEN_SOFORT")

        // When
        scope.submit()
        _ = try await awaitValue(scope.state, matching: { $0.status == .success })

        // Then
        XCTAssertEqual(mockInteractor.executeCallCount, 1)
        XCTAssertEqual(mockInteractor.lastPaymentMethodType, "ADYEN_SOFORT")
    }

    // SUBMITTED and the redirect events come from the interactor, around the web session.
    @MainActor
    func test_submit_doesNotTrackSubmittedOrRedirectItself() async throws {
        // Given
        mockInteractor.paymentResultToReturn = PaymentResult(
            paymentId: TestData.PaymentIds.success,
            status: .success,
            paymentMethodType: "ADYEN_SOFORT"
        )
        let scope = createScope()

        // When
        scope.submit()
        _ = try await awaitValue(scope.state, matching: { $0.status == .success })

        // Then
        let hasTrackedSubmitted = await mockAnalytics.hasTracked(.paymentSubmitted)
        let hasTrackedRedirect = await mockAnalytics.hasTracked(.paymentRedirectToThirdParty)
        XCTAssertFalse(hasTrackedSubmitted)
        XCTAssertFalse(hasTrackedRedirect)
    }

    @MainActor
    func test_submit_tracksPaymentProcessingStartedAnalytics() async throws {
        // Given
        mockInteractor.paymentResultToReturn = PaymentResult(
            paymentId: TestData.PaymentIds.success,
            status: .success,
            paymentMethodType: "ADYEN_SOFORT"
        )
        let scope = createScope()

        // When
        scope.submit()
        _ = try await awaitValue(scope.state, matching: { $0.status == .success })

        // Then
        let hasTracked = await mockAnalytics.hasTracked(.paymentProcessingStarted)
        XCTAssertTrue(hasTracked)
    }

    // MARK: - submit / performPayment Error Tests

    @MainActor
    func test_submit_failure_transitionsToFailure() async throws {
        // Given
        mockInteractor.errorToThrow = TestError.networkFailure
        let scope = createScope()

        // When
        scope.submit()

        // Then
        let state = try await awaitValue(scope.state, matching: {
            if case .failure = $0.status { return true }
            return false
        })
        if case let .failure(message) = state.status {
            XCTAssertFalse(message.isEmpty)
        } else {
            XCTFail("Expected failure status")
        }
    }

    @MainActor
    func test_submit_primerError_usesLocalizedDescription() async throws {
        // Given
        let primerError = PrimerError.unknown(message: "Something went wrong")
        mockInteractor.errorToThrow = primerError
        let scope = createScope()

        // When
        scope.submit()

        // Then
        let state = try await awaitValue(scope.state, matching: {
            if case .failure = $0.status { return true }
            return false
        })
        if case let .failure(message) = state.status {
            XCTAssertEqual(message, primerError.localizedDescription)
        } else {
            XCTFail("Expected failure status")
        }
    }

    @MainActor
    func test_submit_genericError_usesLocalizedDescription() async throws {
        // Given
        mockInteractor.errorToThrow = TestError.networkFailure
        let scope = createScope()

        // When
        scope.submit()

        // Then
        let state = try await awaitValue(scope.state, matching: {
            if case .failure = $0.status { return true }
            return false
        })
        if case let .failure(message) = state.status {
            XCTAssertFalse(message.isEmpty)
        } else {
            XCTFail("Expected failure status")
        }
    }

    @MainActor
    func test_submit_cancelledError_doesNotTransitionToFailure() async throws {
        // Given
        mockInteractor.errorToThrow = PrimerError.cancelled(paymentMethodType: "ADYEN_SOFORT")
        let scope = createScope()

        // When
        scope.submit()
        _ = try await awaitValue(scope.state, matching: { $0.status == .redirecting })
        await Task.yield()
        await Task.yield()

        // Then - cancellation is a clean dismissal, never surfaced as a payment failure
        let firstState = try await awaitFirst(scope.state)
        if case .failure = firstState.status {
            XCTFail("Cancellation must not transition to failure")
        }
        XCTAssertEqual(mockInteractor.executeCallCount, 1)
    }

    @MainActor
    func test_submit_checkoutClosedWhileTheMerchantDecides_endsTheAttemptQuietly() async throws {
        // Given
        let checkoutScope = makeCheckoutScope()
        let scope = DefaultWebRedirectScope(
            paymentMethodType: "ADYEN_SOFORT",
            checkoutScope: checkoutScope,
            processWebRedirectInteractor: mockInteractor,
            repository: mockRepository
        )

        // When
        let decide = try await cancelWhileTheMerchantDecides(on: checkoutScope, start: scope.submit, cancel: checkoutScope.onDismiss)
        decide?(.continuePaymentCreation())
        await Task.yield()

        // Then
        let state = try await awaitFirst(scope.state)
        XCTAssertEqual(state.status, .idle)
        XCTAssertEqual(mockInteractor.executeCallCount, 0)
    }

    @MainActor
    func test_submit_failureAfterPaymentCreated_reportsCreatedPayment() async throws {
        // Given - the scope holds its checkout scope weakly, so the test keeps it
        let checkoutScope = makeCheckoutScope()
        let created = TestData.createdPayment()
        mockInteractor.errorToThrow = PaymentFailure(
            error: .failedToResumePayment(paymentMethodType: "ADYEN_IDEAL", description: "timeout"),
            checkoutData: created
        )
        let scope = DefaultWebRedirectScope(
            paymentMethodType: "ADYEN_IDEAL",
            checkoutScope: checkoutScope,
            processWebRedirectInteractor: mockInteractor,
            analyticsInteractor: mockAnalytics,
            repository: mockRepository
        )

        // When
        scope.submit()

        // Then
        let received = try await checkoutDataOfFailure("failed-to-resume-payment", on: checkoutScope)
        XCTAssertTrue(received === created)
    }

    @MainActor
    func test_submit_nonPrimerFailureAfterPaymentCreated_announcesTheOriginalText() async throws {
        // Given - the web authentication session fails after the payment exists
        let checkoutScope = makeCheckoutScope()
        let created = TestData.createdPayment()
        let original = ASWebAuthenticationSessionError(.presentationContextInvalid)
        do {
            try await PaymentFailure.attaching(created) { throw original }
        } catch {
            mockInteractor.errorToThrow = error
        }
        let accessibility = AnnouncementSpy()
        let scope = DefaultWebRedirectScope(
            paymentMethodType: "ADYEN_IDEAL",
            checkoutScope: checkoutScope,
            processWebRedirectInteractor: mockInteractor,
            accessibilityService: accessibility,
            analyticsInteractor: mockAnalytics,
            repository: mockRepository
        )

        // When
        scope.submit()

        // Then
        let received = try await checkoutDataOfFailure("unknown", on: checkoutScope)
        XCTAssertTrue(received === created)
        XCTAssertEqual(accessibility.errors, [CheckoutComponentsStrings.a11yWebRedirectFailure(original.localizedDescription)])
    }

    @MainActor
    func test_submit_primerFailureAfterPaymentCreated_announcesTheDiagnosticsForm() async throws {
        // Given
        let checkoutScope = makeCheckoutScope()
        let error = PrimerError.failedToResumePayment(paymentMethodType: "ADYEN_IDEAL", description: "timeout")
        mockInteractor.errorToThrow = PaymentFailure(error: error, checkoutData: TestData.createdPayment())
        let accessibility = AnnouncementSpy()
        let scope = DefaultWebRedirectScope(
            paymentMethodType: "ADYEN_IDEAL",
            checkoutScope: checkoutScope,
            processWebRedirectInteractor: mockInteractor,
            accessibilityService: accessibility,
            analyticsInteractor: mockAnalytics,
            repository: mockRepository
        )

        // When
        scope.submit()

        // Then
        _ = try await checkoutDataOfFailure("failed-to-resume-payment", on: checkoutScope)
        XCTAssertEqual(accessibility.errors, [CheckoutComponentsStrings.a11yWebRedirectFailure(error.localizedDescription)])
    }

    @MainActor
    func test_start_afterAPaymentRefusedForARunningOne_startsAgain() async throws {
        let interactor = mockInteractor!
        interactor.paymentResultToReturn = PaymentResult(paymentId: TestData.PaymentIds.success, status: .success)
        let checkoutScope = try await ContainerTestHelpers.createSettledCheckoutScope()
        let scope = DefaultWebRedirectScope(
            paymentMethodType: "ADYEN_SOFORT",
            checkoutScope: checkoutScope,
            processWebRedirectInteractor: interactor,
            repository: mockRepository
        )
        checkoutScope.updateNavigationState(.processing)
        scope.start()
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(interactor.executeCallCount, 0)

        checkoutScope.updateNavigationState(.paymentMethodSelection)
        scope.start()

        try await withTimeout(2.0) {
            while interactor.executeCallCount < 1 { await Task.yield() }
        }
    }

    // MARK: - cancel Tests

    @MainActor
    func test_cancel_resetsStatusToIdle() async throws {
        // Given
        let scope = createScope()

        // When
        scope.cancel()

        // Then
        let state = try await awaitValue(scope.state, matching: { $0.status == .idle })
        XCTAssertEqual(state.status, .idle)
    }

    @MainActor
    func test_cancel_callsCancelPollingOnRepository() {
        // Given
        let scope = createScope()

        // When
        scope.cancel()

        // Then
        XCTAssertEqual(mockRepository.cancelPollingCallCount, 1)
    }

    @MainActor
    func test_checkoutDidClose_stopsPollingWithoutNavigating() async throws {
        let checkoutScope = makeCheckoutScope()
        let scope = DefaultWebRedirectScope(
            paymentMethodType: "ADYEN_SOFORT",
            checkoutScope: checkoutScope,
            processWebRedirectInteractor: mockInteractor,
            repository: mockRepository
        )
        let navigation = checkoutScope.navigationState

        scope.checkoutDidClose()

        XCTAssertEqual(mockRepository.cancelPollingCallCount, 1)
        XCTAssertEqual(checkoutScope.navigationState, navigation)
    }

    @MainActor
    func test_cancel_doesNotCrash_withNilCheckoutScope() {
        // Given
        var checkoutScope: DefaultCheckoutScope? = makeCheckoutScope()
        let scope = DefaultWebRedirectScope(
            paymentMethodType: "ADYEN_SOFORT",
            checkoutScope: checkoutScope!,
            processWebRedirectInteractor: mockInteractor,
            analyticsInteractor: mockAnalytics,
            repository: mockRepository
        )

        // When
        checkoutScope = nil
        scope.cancel()

        // Then - no crash
        XCTAssertEqual(mockRepository.cancelPollingCallCount, 1)
    }

    // MARK: - onBack Tests

    @MainActor
    func test_onBack_fromPaymentSelection_doesNotCrash() {
        // Given
        let scope = createScope(presentationContext: .fromPaymentSelection)

        // When / Then - should not crash
        scope.onBack()
    }

    @MainActor
    func test_onBack_directContext_doesNotNavigateBack() {
        // Given
        let scope = createScope(presentationContext: .direct)

        // When
        scope.onBack()

        // Then - no crash; direct context doesn't navigate back
        XCTAssertFalse(scope.presentationContext.shouldShowBackButton)
    }

    @MainActor
    func test_onBack_fromPaymentSelection_shouldShowBackButton() {
        // Given
        let scope = createScope(presentationContext: .fromPaymentSelection)

        // Then
        XCTAssertTrue(scope.presentationContext.shouldShowBackButton)
    }

    // MARK: - Weak checkoutScope Lifecycle Tests

    @MainActor
    func test_submit_withDeallocatedCheckoutScope_doesNotCrash() async throws {
        // Given
        var checkoutScope: DefaultCheckoutScope? = makeCheckoutScope()
        let scope = DefaultWebRedirectScope(
            paymentMethodType: "ADYEN_SOFORT",
            checkoutScope: checkoutScope!,
            processWebRedirectInteractor: mockInteractor,
            analyticsInteractor: mockAnalytics,
            repository: mockRepository
        )
        mockInteractor.paymentResultToReturn = PaymentResult(
            paymentId: TestData.PaymentIds.success,
            status: .success
        )

        // When
        checkoutScope = nil
        scope.submit()
        await Task.yield()
        await Task.yield()

        // Then - no crash; guard returns early when checkoutScope is nil
        XCTAssertEqual(mockInteractor.executeCallCount, 0)
    }

    // MARK: - Helper

    @MainActor
    private func createScope(
        paymentMethodType: String = "ADYEN_SOFORT",
        presentationContext: PresentationContext = .fromPaymentSelection,
        paymentMethod: CheckoutPaymentMethod? = nil,
        surchargeAmount: String? = nil
    ) -> DefaultWebRedirectScope {
        let checkoutScope = makeCheckoutScope()
        return DefaultWebRedirectScope(
            paymentMethodType: paymentMethodType,
            checkoutScope: checkoutScope,
            presentationContext: presentationContext,
            processWebRedirectInteractor: mockInteractor,
            accessibilityService: nil,
            analyticsInteractor: mockAnalytics,
            repository: mockRepository,
            paymentMethod: paymentMethod,
            surchargeAmount: surchargeAmount
        )
    }

    @MainActor
    private func makeCheckoutScope() -> DefaultCheckoutScope {
        DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            navigator: CheckoutNavigator()
        )
    }
}

@available(iOS 15.0, *)
@MainActor
private final class AnnouncementSpy: AccessibilityAnnouncementService {
    private(set) var errors: [String] = []

    func announceError(_ message: String) { errors.append(message) }
    func announceStateChange(_ message: String) {}
    func announceLayoutChange(_ message: String) {}
    func announceScreenChange(_ message: String) {}
}

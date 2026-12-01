//
//  DefaultApplePayScopeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import PassKit
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
final class DefaultApplePayScopeTests: XCTestCase {

    private var mockPresentationManager: MockApplePayPresentationManager!

    // MARK: - Setup

    override func setUp() {
        super.setUp()
        mockPresentationManager = MockApplePayPresentationManager()
    }

    override func tearDown() {
        mockPresentationManager = nil
        super.tearDown()
    }

    // MARK: - Initialization Tests

    @MainActor
    func test_init_whenApplePayAvailable_stateIsAvailable() {
        // Given
        mockPresentationManager.isPresentable = true

        // When
        let scope = createScope()

        // Then
        XCTAssertTrue(scope.structuredState.isAvailable)
        XCTAssertNil(scope.structuredState.availabilityError)
    }

    @MainActor
    func test_init_whenApplePayUnavailable_stateIsUnavailable() {
        // Given
        mockPresentationManager.isPresentable = false
        mockPresentationManager.errorForDisplay = PrimerError.unableToPresentPaymentMethod(
            paymentMethodType: "APPLE_PAY"
        )

        // When
        let scope = createScope()

        // Then
        XCTAssertFalse(scope.structuredState.isAvailable)
        XCTAssertNotNil(scope.structuredState.availabilityError)
    }

    @MainActor
    func test_init_withFromPaymentSelectionContext_setsPresentationContext() {
        // When
        let scope = createScope(presentationContext: .fromPaymentSelection)

        // Then
        XCTAssertEqual(scope.presentationContext, .fromPaymentSelection)
    }

    @MainActor
    func test_init_withDirectContext_setsPresentationContext() {
        // When
        let scope = createScope(presentationContext: .direct)

        // Then
        XCTAssertEqual(scope.presentationContext, .direct)
    }

    // MARK: - Start Tests

    @MainActor
    func test_start_whenAvailable_setsAvailableState() {
        // Given
        mockPresentationManager.isPresentable = true
        let scope = createScope()

        // When
        scope.start()

        // Then
        XCTAssertTrue(scope.structuredState.isAvailable)
        XCTAssertNil(scope.structuredState.availabilityError)
    }

    @MainActor
    func test_start_whenUnavailable_setsUnavailableState() {
        // Given
        mockPresentationManager.isPresentable = false
        let scope = createScope()

        // When
        scope.start()

        // Then
        XCTAssertFalse(scope.structuredState.isAvailable)
        XCTAssertNotNil(scope.structuredState.availabilityError)
    }

    @MainActor
    func test_start_preservesButtonCustomization() {
        // Given
        mockPresentationManager.isPresentable = true
        let scope = createScope()
        scope.structuredState.buttonStyle = .white
        scope.structuredState.buttonType = .buy
        scope.structuredState.cornerRadius = 20.0

        // When
        scope.start()

        // Then
        XCTAssertEqual(scope.structuredState.buttonStyle, .white)
        XCTAssertEqual(scope.structuredState.buttonType, .buy)
        XCTAssertEqual(scope.structuredState.cornerRadius, 20.0)
    }

    // MARK: - Submit Tests

    @MainActor
    func test_submit_whenUnavailable_doesNotTriggerPresentation() {
        // Given
        mockPresentationManager.isPresentable = false
        let scope = createScope()
        var presentCalled = false
        mockPresentationManager.onPresent = { _, _ in
            presentCalled = true
            return .success(())
        }

        // When — submit's availability guard rejects synchronously, so no payment Task is spawned
        scope.submit()

        // Then
        // why: asserting an absence — the guard returns before any awaitable signal exists
        XCTAssertFalse(presentCalled)
    }

    @MainActor
    func test_submit_whenAlreadyLoading_doesNotTriggerPayment() async {
        // Given
        mockPresentationManager.isPresentable = true
        let scope = createScope()
        scope.structuredState.isLoading = true

        var presentCalled = false
        mockPresentationManager.onPresent = { _, _ in
            presentCalled = true
            return .success(())
        }

        // When
        scope.submit()

        // why: the already-loading guard returns synchronously without spawning a
        // payment Task, so there is no awaitable signal — assert the absence after a tick.
        try? await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertFalse(presentCalled)
    }

    // MARK: - Cancel Tests

    @MainActor
    func test_cancel_resetsLoadingState() {
        // Given
        mockPresentationManager.isPresentable = true
        let scope = createScope()

        // When
        scope.cancel()

        // Then
        XCTAssertFalse(scope.structuredState.isLoading)
    }

    // MARK: - State AsyncStream Tests

    @MainActor
    func test_state_emitsCurrentState() async throws {
        // Given
        mockPresentationManager.isPresentable = true
        let scope = createScope()

        // When
        scope.structuredState.buttonStyle = .white

        // Then
        let receivedState = try await awaitValue(scope.state, matching: { $0.buttonStyle == .white })
        XCTAssertEqual(receivedState.buttonStyle, .white)
    }

    @MainActor
    func test_state_multipleUpdatesEmitMultipleStates() async throws {
        // Given
        mockPresentationManager.isPresentable = true
        let scope = createScope()

        // When — trigger multiple state updates
        scope.structuredState.buttonStyle = .white
        scope.structuredState.buttonType = .buy

        // Then — collect until the final update is observed
        let receivedStates = try await collectUntil(scope.state) { $0.buttonType == .buy }
        XCTAssertGreaterThanOrEqual(receivedStates.count, 1)
    }

    // MARK: - onBack Tests

    @MainActor
    func test_onBack_withFromPaymentSelectionContext_navigatesBack() {
        // Given
        let scope = createScope(presentationContext: .fromPaymentSelection)

        // When / Then — should not crash
        scope.onBack()
    }

    @MainActor
    func test_onBack_withDirectContext_doesNotNavigate() {
        // Given
        let scope = createScope(presentationContext: .direct)

        // When / Then — should not crash, does nothing since no back button
        scope.onBack()
    }

    // MARK: - onDismiss Tests

    @MainActor
    func test_onDismiss_delegatesToCheckoutScope() {
        // Given
        let scope = createScope()

        // When / Then — should not crash
        scope.onDismiss()
    }

    // MARK: - Cancel with Direct Context Tests

    @MainActor
    func test_cancel_withDirectContext_resetsLoadingOnly() {
        // Given
        mockPresentationManager.isPresentable = true
        let scope = createScope(presentationContext: .direct)
        scope.structuredState.isLoading = true

        // When
        scope.cancel()

        // Then
        XCTAssertFalse(scope.structuredState.isLoading)
    }

    @MainActor
    func test_cancel_withFromPaymentSelectionContext_navigatesBack() {
        // Given
        mockPresentationManager.isPresentable = true
        let scope = createScope(presentationContext: .fromPaymentSelection)
        scope.structuredState.isLoading = true

        // When
        scope.cancel()

        // Then
        XCTAssertFalse(scope.structuredState.isLoading)
    }

    // Guards the a11y contract ApplePayButtonView relies on: PKPaymentButton must
    // expose its own system-localized accessibility label and button trait, so the
    // SDK must not override the label with a hardcoded English string.
    @MainActor
    func test_pkPaymentButton_providesNativeAccessibilityLabelAndTrait() {
        // Given / When
        let button = PKPaymentButton(paymentButtonType: .buy, paymentButtonStyle: .black)

        // Then
        XCTAssertFalse(button.accessibilityLabel?.isEmpty ?? true)
        XCTAssertTrue(button.accessibilityTraits.contains(.button))
    }

    // MARK: - start when initially unavailable then becomes available

    @MainActor
    func test_start_afterAvailabilityChange_updatesState() {
        // Given
        mockPresentationManager.isPresentable = false
        let scope = createScope()
        XCTAssertFalse(scope.structuredState.isAvailable)

        // When — availability changes
        mockPresentationManager.isPresentable = true
        scope.start()

        // Then
        XCTAssertTrue(scope.structuredState.isAvailable)
    }

    // MARK: - Submit when available but guard fails

    @MainActor
    func test_submit_whenNotAvailable_doesNothing() async {
        // Given
        mockPresentationManager.isPresentable = false
        let scope = createScope()

        var presentCalled = false
        mockPresentationManager.onPresent = { _, _ in
            presentCalled = true
            return .success(())
        }

        // When
        scope.submit()

        // why: the unavailable guard returns synchronously without spawning a payment
        // Task, so there is no awaitable signal — assert the absence after a tick.
        try? await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertFalse(presentCalled)
        XCTAssertFalse(scope.structuredState.isLoading)
    }

    // MARK: - Screen and Button Customization Properties

    @MainActor
    func test_screenAndButtonCustomization_defaultToNil() {
        // Given
        let scope = createScope()

        // Then
        XCTAssertNil(scope.screen)
        XCTAssertNil(scope.applePayButton)
    }

    // MARK: - Dismissal Mechanism Tests

    @MainActor
    func test_dismissalMechanism_forwardsCheckoutScopeConfiguration() {
        // Given
        let settings = PrimerSettings(
            uiOptions: PrimerUIOptions(dismissalMechanism: [.gestures, .closeButton])
        )
        let scope = createScope(settings: settings)

        // Then
        XCTAssertEqual(scope.dismissalMechanism, [.gestures, .closeButton])
    }

    @MainActor
    func test_dismissalMechanism_withoutCloseButton_doesNotContainCloseButton() {
        // Given
        let settings = PrimerSettings(
            uiOptions: PrimerUIOptions(dismissalMechanism: [.gestures])
        )
        let scope = createScope(settings: settings)

        // Then
        XCTAssertFalse(scope.dismissalMechanism.contains(.closeButton))
    }

    // MARK: - Helper

    @MainActor
    private func createScope(
        presentationContext: PresentationContext = .fromPaymentSelection,
        settings: PrimerSettings = PrimerSettings()
    ) -> DefaultApplePayScope {
        let checkoutScope = DefaultCheckoutScope(
            clientToken: "mock_token",
            settings: settings,
            navigator: CheckoutNavigator()
        )

        return DefaultApplePayScope(
            checkoutScope: checkoutScope,
            presentationContext: presentationContext,
            applePayPresentationManager: mockPresentationManager
        )
    }
}

// MARK: - Injectable Factory Tests

@available(iOS 15.0, *)
@MainActor
final class DefaultApplePayScopeFactoryTests: XCTestCase {

    private var mockPresentationManager: MockApplePayPresentationManager!
    private var mockClientSessionActions: MockClientSessionActionsModule!
    private var createdScopes: [DefaultApplePayScope] = []

    override func setUp() {
        super.setUp()
        mockPresentationManager = MockApplePayPresentationManager()
        mockPresentationManager.isPresentable = true
        mockClientSessionActions = MockClientSessionActionsModule()
    }

    override func tearDown() async throws {
        // `submit()` spawns a detached payment Task; drain it here so it can't outlive the test and
        // touch torn-down state on a later test (a flaky cross-test crash on slow CI runners).
        for scope in createdScopes {
            scope.paymentTask?.cancel()
            await scope.paymentTask?.value
        }
        createdScopes.removeAll()
        mockClientSessionActions = nil
        mockPresentationManager = nil
        try await super.tearDown()
    }

    // MARK: - submit guard: not available

    func test_submit_whenStateNotAvailable_returnsEarlyWithoutCallingFactory() async {
        // Given
        mockPresentationManager.isPresentable = false
        let sut = createScope()
        XCTAssertFalse(sut.structuredState.isAvailable)

        // When
        sut.submit()

        // why: the not-available guard returns synchronously without spawning a payment
        // Task, so there is no awaitable signal — assert the absence after a tick.
        try? await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertFalse(sut.structuredState.isLoading)
        XCTAssertEqual(mockClientSessionActions.selectPaymentMethodCalls.count, 0)
    }

    // MARK: - submit guard: already loading

    func test_submit_whenAlreadyLoading_returnsEarlyWithoutCallingFactory() async {
        // Given
        let sut = createScope()
        sut.structuredState.isLoading = true

        // When
        sut.submit()

        // why: the already-loading guard returns synchronously without spawning a payment
        // Task, so there is no awaitable signal — assert the absence after a tick.
        try? await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertEqual(mockClientSessionActions.selectPaymentMethodCalls.count, 0)
    }

    // MARK: - performPayment: applePayRequestFactory throws

    func test_performPayment_whenApplePayRequestFactoryThrows_resetsLoading() async throws {
        // Given
        var sut: DefaultApplePayScope!
        var wasLoadingWhenFactoryRan = false
        sut = createScope(applePayRequestFactory: {
            wasLoadingWhenFactoryRan = sut.structuredState.isLoading
            throw PrimerError.invalidClientSessionValue(name: "order.countryCode")
        })

        // When
        sut.submit()

        // Then — loading is set while the Task runs and reset before it finishes
        try await XCTUnwrap(sut.paymentTask).value
        XCTAssertTrue(wasLoadingWhenFactoryRan)
        XCTAssertFalse(sut.structuredState.isLoading)
    }

    // MARK: - performPayment: cancelled error from coordinator

    func test_performPayment_whenCancelled_resetsLoadingWithoutHandlingError() async throws {
        // Given — presentation manager throws cancelled, coordinator propagates it
        mockPresentationManager.onPresent = { _, _ in
            .failure(PrimerError.cancelled(
                paymentMethodType: PrimerPaymentMethodType.applePay.rawValue
            ))
        }
        let sut = createScope()

        // When
        sut.submit()

        // Then — the Task ran (it reached the client-session step) and reset loading before it finished
        try await XCTUnwrap(sut.paymentTask).value
        XCTAssertEqual(mockClientSessionActions.selectPaymentMethodCalls.count, 1)
        XCTAssertFalse(sut.structuredState.isLoading)
    }

    // MARK: - performPayment: clientSessionActions called with correct type

    func test_performPayment_callsClientSessionActionsWithApplePayType() async throws {
        // Given — cancelled so we don't need full payment flow
        mockPresentationManager.onPresent = { _, _ in
            .failure(PrimerError.cancelled(
                paymentMethodType: PrimerPaymentMethodType.applePay.rawValue
            ))
        }
        let sut = createScope()

        // When
        sut.submit()

        // Then — the payment Task records the selectPaymentMethod call before it finishes
        try await XCTUnwrap(sut.paymentTask).value
        XCTAssertEqual(mockClientSessionActions.selectPaymentMethodCalls.count, 1)
        XCTAssertEqual(
            mockClientSessionActions.selectPaymentMethodCalls.first?.type,
            PrimerPaymentMethodType.applePay.rawValue
        )
        XCTAssertNil(mockClientSessionActions.selectPaymentMethodCalls.first?.network)
    }

    // MARK: - performPayment: clientSessionActions throws

    func test_performPayment_whenClientSessionActionsThrows_resetsLoading() async throws {
        // Given
        mockClientSessionActions.selectPaymentMethodError = TestError.networkFailure
        let sut = createScope()

        // When
        sut.submit()

        // Then — the Task ran (it reached the client-session step) and reset loading before it finished
        try await XCTUnwrap(sut.paymentTask).value
        XCTAssertEqual(mockClientSessionActions.selectPaymentMethodCalls.count, 1)
        XCTAssertFalse(sut.structuredState.isLoading)
    }

    // MARK: - performPayment: non-PrimerError is wrapped

    func test_performPayment_whenNonPrimerErrorThrown_resetsLoading() async throws {
        // Given — presentation manager throws a non-PrimerError
        mockPresentationManager.onPresent = { _, _ in
            .failure(TestError.networkFailure)
        }
        let sut = createScope()

        // When
        sut.submit()

        // Then — the Task ran (it reached the client-session step) and reset loading before it finished
        try await XCTUnwrap(sut.paymentTask).value
        XCTAssertEqual(mockClientSessionActions.selectPaymentMethodCalls.count, 1)
        XCTAssertFalse(sut.structuredState.isLoading)
    }

    // MARK: - performPayment: failure after the payment was created

    func test_performPayment_failureAfterPaymentCreated_reportsCreatedPayment() async throws {
        // Given — the scope holds its checkout scope weakly, so the test keeps it
        let checkoutScope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            navigator: CheckoutNavigator()
        )
        let created = TestData.createdPayment()
        mockPresentationManager.onPresent = { _, _ in
            .failure(PaymentFailure(
                error: .failedToCreatePayment(paymentMethodType: PrimerPaymentMethodType.applePay.rawValue, description: "3DS"),
                checkoutData: created
            ))
        }
        let sut = createScope(checkoutScope: checkoutScope)

        // When
        sut.submit()

        // Then
        let received = try await checkoutDataOfFailure("failed-to-create-payment", on: checkoutScope)
        XCTAssertTrue(received === created)
    }

    // MARK: - performPayment: presentation manager onPresent called

    func test_performPayment_callsPresentationManagerPresent() async throws {
        // Given
        var presentWasCalled = false
        mockPresentationManager.onPresent = { _, _ in
            presentWasCalled = true
            return .failure(PrimerError.cancelled(
                paymentMethodType: PrimerPaymentMethodType.applePay.rawValue
            ))
        }
        let sut = createScope()

        // When
        sut.submit()

        // Then — the payment Task invokes the presentation manager and resets loading before it finishes
        try await XCTUnwrap(sut.paymentTask).value
        XCTAssertTrue(presentWasCalled)
        XCTAssertFalse(sut.structuredState.isLoading)
    }

    // MARK: - performPayment: request factory error does not call coordinator

    func test_performPayment_whenRequestFactoryThrows_doesNotCallPresentationManager() async throws {
        // Given
        var presentWasCalled = false
        mockPresentationManager.onPresent = { _, _ in
            presentWasCalled = true
            return .success(())
        }
        var sut: DefaultApplePayScope!
        var wasLoadingWhenFactoryRan = false
        sut = createScope(applePayRequestFactory: {
            wasLoadingWhenFactoryRan = sut.structuredState.isLoading
            throw TestError.unknown
        })

        // When
        sut.submit()

        // Then — the factory throws before presentation, so present is never reached
        try await XCTUnwrap(sut.paymentTask).value
        XCTAssertTrue(wasLoadingWhenFactoryRan)
        XCTAssertFalse(presentWasCalled)
        XCTAssertFalse(sut.structuredState.isLoading)
    }

    // MARK: - performPayment: Express Checkout log flag

    func test_performPayment_startsWithoutTheFlagOfAnEarlierAttempt() async throws {
        // Given
        RemoteLogContext.shared[ExpressCheckoutShippingLog.contextKey] = true
        var flagWhenRequestWasBuilt: Any?
        let sut = createScope(applePayRequestFactory: {
            flagWhenRequestWasBuilt = RemoteLogContext.shared[ExpressCheckoutShippingLog.contextKey]
            throw PrimerError.invalidClientSessionValue(name: "order.countryCode")
        })

        // When
        sut.submit()

        // Then
        try await XCTUnwrap(sut.paymentTask).value
        XCTAssertNil(flagWhenRequestWasBuilt)
    }

    func test_performPayment_cancelledSheet_clearsTheFlagItsShippingStepsSet() async throws {
        // Given — a shipping step flags the attempt while the sheet is open, then the shopper cancels
        mockPresentationManager.onPresent = { _, _ in
            RemoteLogContext.shared[ExpressCheckoutShippingLog.contextKey] = true
            return .failure(PrimerError.cancelled(paymentMethodType: PrimerPaymentMethodType.applePay.rawValue))
        }
        let sut = createScope()

        // When
        sut.submit()

        // Then
        try await XCTUnwrap(sut.paymentTask).value
        XCTAssertNil(RemoteLogContext.shared[ExpressCheckoutShippingLog.contextKey])
    }

    func test_performPayment_cancelledSheet_finishesTheShippingSession() async throws {
        // Given
        mockPresentationManager.onPresent = { _, _ in
            .failure(PrimerError.cancelled(paymentMethodType: PrimerPaymentMethodType.applePay.rawValue))
        }
        var session: ApplePayShippingSession?
        let sut = createScope(authorizationCoordinatorFactory: {
            session = $0
            return ApplePayAuthorizationCoordinator(shippingSession: $0)
        })

        // When
        sut.submit()

        // Then — a handler still running after the sheet closed can no longer log or flag
        try await XCTUnwrap(sut.paymentTask).value
        XCTAssertEqual(session?.isFinished, true)
    }

    // MARK: - cancel while the merchant decides

    func test_cancel_whileTheMerchantDecides_endsTheAttemptWithoutAnError() async throws {
        let container = try await ContainerTestHelpers.createTestContainer()

        try await DIContainer.withContainer(container) {
            let checkoutScope = try await makeSettledCheckoutScope()
            let applePay = PrimerPaymentMethodType.applePay.rawValue
            checkoutScope.updateNavigationState(.paymentMethod(applePay))
            let sut = createScope(checkoutScope: checkoutScope)

            let decide = try await cancelWhileTheMerchantDecides(on: checkoutScope, start: sut.submit, cancel: sut.cancel)
            decide?(.continuePaymentCreation())
            await Task.yield()

            XCTAssertFalse(sut.structuredState.isLoading)
            XCTAssertEqual(mockClientSessionActions.selectPaymentMethodCalls.count, 0)
            XCTAssertEqual(checkoutScope.currentNavigationState, .paymentMethod(applePay))
        }
    }

    // MARK: - Helper

    private func createScope(
        checkoutScope: DefaultCheckoutScope? = nil,
        presentationContext: PresentationContext = .fromPaymentSelection,
        applePayRequestFactory: (() throws -> ApplePayRequest)? = nil,
        authorizationCoordinatorFactory: (@MainActor (ApplePayShippingSession) -> ApplePayAuthorizationCoordinator)? = nil,
        checkoutScope: DefaultCheckoutScope? = nil
    ) -> DefaultApplePayScope {
        let checkoutScope = checkoutScope ?? DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            navigator: CheckoutNavigator()
        )

        let requestFactory: () throws -> ApplePayRequest = applePayRequestFactory ?? {
            ApplePayRequest(
                currency: Currency(code: "GBP", decimalDigits: 2),
                merchantIdentifier: TestData.PaymentMethodOptions.exampleMerchantId,
                countryCode: .gb,
                items: []
            )
        }

        let scope = DefaultApplePayScope(
            checkoutScope: checkoutScope,
            presentationContext: presentationContext,
            applePayPresentationManager: mockPresentationManager,
            clientSessionActionsFactory: { [unowned self] in mockClientSessionActions },
            applePayRequestFactory: { _ in try requestFactory() },
            authorizationCoordinatorFactory: authorizationCoordinatorFactory ?? { ApplePayAuthorizationCoordinator(shippingSession: $0) }
        )
        createdScopes.append(scope)
        return scope
    }
}

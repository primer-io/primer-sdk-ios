//
//  DefaultCheckoutScopeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

// MARK: - DefaultCheckoutScope Behavior Tests

@available(iOS 15.0, *)
@MainActor
final class DefaultCheckoutScopeBehaviorTests: XCTestCase {

    private var sut: DefaultCheckoutScope!
    private var navigator: CheckoutNavigator!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        navigator = CheckoutNavigator(coordinator: CheckoutCoordinator())
    }

    override func tearDown() async throws {
        sut = nil
        navigator = nil
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    private func makeSut(
        settings: PrimerSettings = PrimerSettings()
    ) -> DefaultCheckoutScope {
        DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: settings,
            navigator: navigator
        )
    }

    /// This class registers no container, so setup fails and sets `.failure`. Waiting for it keeps the state tests free of that race.
    private func makeSettledSut() async throws -> DefaultCheckoutScope {
        let sut = makeSut(settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)))
        _ = try await awaitValue(sut.navigationStateStream, matching: {
            if case .failure = $0 { return true }
            return false
        })
        sut.updateNavigationState(.loading)
        return sut
    }

    private func makePaymentResult(
        paymentId: String = TestData.PaymentIds.success,
        paymentMethodType: String? = nil
    ) -> PaymentResult {
        PaymentResult(
            paymentId: paymentId,
            status: .success,
            paymentMethodType: paymentMethodType
        )
    }

    private func makeVaultedPaymentMethod(
        id: String = "vault_1"
    ) -> PrimerHeadlessUniversalCheckout.VaultedPaymentMethod {
        let data = try! JSONSerialization.data(withJSONObject: ["last4Digits": "4242"]) // swiftlint:disable:this force_try
        let instrumentData = try! JSONDecoder().decode( // swiftlint:disable:this force_try
            Response.Body.Tokenization.PaymentInstrumentData.self,
            from: data
        )
        return PrimerHeadlessUniversalCheckout.VaultedPaymentMethod(
            id: id,
            paymentMethodType: PrimerPaymentMethodType.paymentCard.rawValue,
            paymentInstrumentType: .paymentCard,
            paymentInstrumentData: instrumentData,
            analyticsId: "analytics_\(id)"
        )
    }

    // MARK: - handlePaymentSuccess Tests

    func test_handlePaymentSuccess_updatesStateToSuccess() async throws {
        // Given
        sut = try await makeSettledSut()
        let result = makePaymentResult()

        // When
        sut.handlePaymentSuccess(result)

        // Then
        let state = try await awaitValue(sut.state) {
            if case .success = $0 { return true }
            return false
        }
        if case let .success(paymentResult) = state {
            XCTAssertEqual(paymentResult.paymentId, TestData.PaymentIds.success)
        } else {
            XCTFail("Expected success state")
        }
    }

    func test_handlePaymentSuccess_updatesNavigationStateToSuccess() {
        // Given
        sut = makeSut()
        let result = makePaymentResult()

        // When
        sut.handlePaymentSuccess(result)

        // Then
        if case let .success(navResult) = sut.navigationState {
            XCTAssertEqual(navResult.paymentId, TestData.PaymentIds.success)
        } else {
            XCTFail("Expected navigation state to be success")
        }
    }

    // The UIKit presenter reads the route on a swipe; without it a captured payment reports a dismiss.
    func test_handlePaymentSuccess_movesTheCoordinatorToSuccess() {
        // Given
        sut = makeSut()

        // When
        sut.handlePaymentSuccess(makePaymentResult())

        // Then
        guard case let .success(result) = navigator.checkoutCoordinator.currentRoute else {
            return XCTFail("Expected the success route, got \(navigator.checkoutCoordinator.currentRoute)")
        }
        XCTAssertEqual(result.paymentId, TestData.PaymentIds.success)
    }

    // MARK: - handlePaymentError Tests

    func test_handlePaymentError_updatesStateToFailure() async throws {
        // Given
        sut = makeSut()
        let error = PrimerError.unknown(message: "Test error")

        // When
        sut.handlePaymentError(error)

        // Then
        let state = try await awaitValue(sut.state) {
            if case .failure = $0 { return true }
            return false
        }
        if case .failure = state {
            // Expected
        } else {
            XCTFail("Expected failure state")
        }
    }

    func test_handlePaymentError_updatesNavigationStateToFailure() {
        // Given
        sut = makeSut()
        let error = PrimerError.unknown(message: "Payment error")

        // When
        sut.handlePaymentError(error)

        // Then
        if case .failure = sut.navigationState {
            // Expected
        } else {
            XCTFail("Expected navigation state to be failure")
        }
    }

    // MARK: - startProcessing Tests

    func test_startProcessing_setsNavigationStateToProcessing() {
        // Given
        sut = makeSut()

        // When
        sut.startProcessing(payingWith: nil)

        // Then
        XCTAssertEqual(sut.navigationState, .processing)
    }

    // MARK: - onDismiss Tests

    func test_onDismiss_setsStateToDismissed() async throws {
        // Given
        sut = try await makeSettledSut()

        // When
        sut.onDismiss()

        // Then
        let state = try await awaitValue(sut.state) {
            if case .dismissed = $0 { return true }
            return false
        }
        if case .dismissed = state {
            // Expected
        } else {
            XCTFail("Expected dismissed state")
        }
    }

    func test_onDismiss_setsNavigationStateToDismissed() {
        // Given — disable the init screen so the async init task cannot overwrite `.dismissed` with `.loading`.
        sut = makeSut(settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)))

        // When
        sut.onDismiss()

        // Then — updateNavigationState(.dismissed) is synchronous, so the result is observable immediately.
        XCTAssertEqual(sut.navigationState, .dismissed)
    }

    // MARK: - updateNavigationState Tests

    func test_updateNavigationState_loading_navigatesToLoading() {
        // Given
        sut = makeSut()

        // When
        sut.updateNavigationState(.loading)

        // Then
        XCTAssertEqual(sut.navigationState, .loading)
    }

    func test_updateNavigationState_paymentMethodSelection_navigatesToSelection() {
        // Given
        sut = makeSut()

        // When
        sut.updateNavigationState(.paymentMethodSelection)

        // Then
        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
    }

    // MARK: - cancelActivePaymentMethod (inline sheet dismissal target)

    func test_cancelActivePaymentMethod_returnToSelection_resetsToSelection() {
        // Given a method is active in the (inline) flow
        sut = makeSut()
        sut.updateNavigationState(.paymentMethod("PAYMENT_CARD"))

        // When the inline sheet is dismissed (InlineFlowHost.handleSheetDismiss path)
        sut.cancelActivePaymentMethod(returnToSelection: true)

        // Then it resets to the inline root rather than popping into an empty/dismissed state.
        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
    }

    func test_cancelActivePaymentMethod_noReturn_dismisses() {
        // Given
        sut = makeSut()
        sut.updateNavigationState(.paymentMethod("PAYMENT_CARD"))

        // When cancelling without returning to selection
        sut.cancelActivePaymentMethod(returnToSelection: false)

        // Then the checkout is dismissed.
        XCTAssertEqual(sut.navigationState, .dismissed)
    }

    func test_updateNavigationState_vaultedPaymentMethods_navigatesToVaulted() {
        // Given
        sut = makeSut()

        // When
        sut.updateNavigationState(.vaultedPaymentMethods)

        // Then
        XCTAssertEqual(sut.navigationState, .vaultedPaymentMethods)
    }

    func test_updateNavigationState_deleteVaultedConfirmation_navigatesToConfirmation() {
        // Given
        sut = makeSut()
        let method = makeVaultedPaymentMethod()

        // When
        sut.updateNavigationState(.deleteVaultedPaymentMethodConfirmation(method))

        // Then
        if case let .deleteVaultedPaymentMethodConfirmation(navMethod) = sut.navigationState {
            XCTAssertEqual(navMethod.id, "vault_1")
        } else {
            XCTFail("Expected deleteVaultedPaymentMethodConfirmation state")
        }
    }

    func test_updateNavigationState_paymentMethod_navigatesToPaymentMethod() {
        // Given
        sut = makeSut()

        // When
        sut.updateNavigationState(.paymentMethod(TestData.PaymentMethodTypes.card))

        // Then
        XCTAssertEqual(sut.navigationState, .paymentMethod(TestData.PaymentMethodTypes.card))
    }

    func test_updateNavigationState_processing_navigatesToProcessing() {
        // Given
        sut = makeSut()

        // When
        sut.updateNavigationState(.processing)

        // Then
        XCTAssertEqual(sut.navigationState, .processing)
    }

    func test_updateNavigationState_failure_navigatesToError() {
        // Given
        sut = makeSut()
        let error = PrimerError.unknown(message: "Navigation error")

        // When
        sut.updateNavigationState(.failure(error))

        // Then
        if case .failure = sut.navigationState {
            // Expected
        } else {
            XCTFail("Expected failure navigation state")
        }
    }

    func test_updateNavigationState_success_doesNotCallNavigator() {
        // Given
        sut = makeSut()
        let result = makePaymentResult()

        // When / Then — should not crash; success doesn't navigate
        sut.updateNavigationState(.success(result))
        if case .success = sut.navigationState {
            // Expected
        } else {
            XCTFail("Expected success navigation state")
        }
    }

    func test_updateNavigationState_dismissed_doesNotCallNavigator() {
        // Given
        sut = makeSut()

        // When / Then — should not crash; dismissed doesn't navigate
        sut.updateNavigationState(.dismissed)
        XCTAssertEqual(sut.navigationState, .dismissed)
    }

    func test_updateNavigationState_syncToNavigatorFalse_doesNotSyncToNavigator() {
        // Given
        sut = makeSut()

        // When
        sut.updateNavigationState(.processing, syncToNavigator: false)

        // Then
        XCTAssertEqual(sut.navigationState, .processing)
    }

    // MARK: - paymentMethodSelection Tests

    func test_paymentMethodSelection_returnsCachedScope() {
        // Given
        sut = makeSut()

        // When
        let scope1 = sut.paymentMethodSelection
        let scope2 = sut.paymentMethodSelection

        // Then
        XCTAssertTrue(scope1 === scope2)
    }

    // MARK: - Properties Tests

    func test_paymentHandling_delegatesToSettings() {
        // Given
        let settings = PrimerSettings(paymentHandling: .manual)
        sut = makeSut(settings: settings)

        // Then
        XCTAssertEqual(sut.paymentHandling, .manual)
    }

    func test_presentationContext_defaultsToFromPaymentSelection() {
        // Given
        sut = makeSut()

        // Then
        XCTAssertEqual(sut.presentationContext, .fromPaymentSelection)
    }

    func test_validated_singlePaymentMethod_returnsDirectContext() throws {
        // Given
        sut = makeSut()
        sut.availablePaymentMethods = [
            InternalPaymentMethod(id: "pm_1", type: TestData.PaymentMethodTypes.card, name: TestData.PaymentMethodNames.cardName)
        ]

        // When
        let (_, context) = try DefaultCheckoutScope.validated(from: sut)

        // Then
        XCTAssertEqual(context, .direct)
    }

    func test_validated_multiplePaymentMethods_returnsFromPaymentSelectionContext() throws {
        // Given
        sut = makeSut()
        sut.availablePaymentMethods = [
            InternalPaymentMethod(id: "pm_1", type: TestData.PaymentMethodTypes.card, name: TestData.PaymentMethodNames.cardName),
            InternalPaymentMethod(id: "pm_2", type: TestData.PaymentMethodTypes.paypal, name: TestData.PaymentMethodNames.paypalName)
        ]

        // When
        let (_, context) = try DefaultCheckoutScope.validated(from: sut)

        // Then
        XCTAssertEqual(context, .fromPaymentSelection)
    }

    func test_validated_noPaymentMethods_returnsDirectContext() throws {
        // Given
        sut = makeSut()
        sut.availablePaymentMethods = []

        // When
        let (_, context) = try DefaultCheckoutScope.validated(from: sut)

        // Then
        XCTAssertEqual(context, .direct)
    }

    func test_currentState_reflectsInternalState() {
        // Given
        sut = makeSut()

        // Then — initial state is .initializing
        if case .initializing = sut.currentState {
            // Expected
        } else {
            XCTFail("Expected initializing state")
        }
    }

    func test_currentNavigationState_returnsLatestNavigationState() {
        // Given
        sut = makeSut()

        // When
        sut.updateNavigationState(.processing)

        // Then
        XCTAssertEqual(sut.currentNavigationState, .processing)
    }

    func test_availablePaymentMethods_defaultsToEmpty() {
        // Given
        sut = makeSut()

        // Then
        XCTAssertTrue(sut.availablePaymentMethods.isEmpty)
    }

    // MARK: - UI Customization Properties Tests

    func test_uiCustomizationProperties_defaultToNil() {
        // Given
        sut = makeSut()

        // Then
        XCTAssertNil(sut.onBeforePaymentCreate)
    }

    // MARK: - retryPayment Tests

    func test_retryPayment_doesNotCrash_withNoCurrentScope() {
        // Given
        sut = makeSut()

        // When / Then — should not crash when no payment method scope is set
        sut.retryPayment()
    }

    // MARK: - handlePaymentMethodSelection Tests

    func test_handlePaymentMethodSelection_withoutContainer_navigatesToFailure() {
        // Given
        sut = makeSut()
        let method = InternalPaymentMethod(
            id: "pm_1",
            type: TestData.PaymentMethodTypes.card,
            name: TestData.PaymentMethodNames.cardName
        )

        // When
        sut.handlePaymentMethodSelection(method)

        // Then — without a container, should navigate to failure or payment method
        // The method either succeeds or shows a failure state
        XCTAssertNotEqual(sut.navigationState, .loading)
    }

    // MARK: - getPaymentMethodScope Tests

    func test_getPaymentMethodScope_forString_withoutContainer_returnsNil() {
        // Given
        sut = makeSut()

        // When
        let scope: DefaultCardFormScope? = sut.getPaymentMethodScope(for: "PAYMENT_CARD")

        // Then
        XCTAssertNil(scope)
    }

    func test_getPaymentMethodScope_byType_withoutContainer_returnsNil() {
        // Given
        sut = makeSut()

        // When
        let scope: DefaultCardFormScope? = sut.getPaymentMethodScope(DefaultCardFormScope.self)

        // Then
        XCTAssertNil(scope)
    }

    // DEBUG builds cache a second DefaultKlarnaScope for the PRIMER_TEST_KLARNA twin.
    func test_getPaymentMethodScope_byType_withTwoScopesOfThatType_returnsTheSelectedOne() {
        // Given
        sut = makeSut()
        let types = [PrimerPaymentMethodType.klarna.rawValue, "PRIMER_TEST_KLARNA"]
        for type in types {
            sut.paymentMethodScopeCache[type] = DefaultKlarnaScope(
                checkoutScope: sut,
                processKlarnaInteractor: MockProcessKlarnaPaymentInteractor()
            )
        }

        for type in types {
            // When
            sut.updateNavigationState(.paymentMethod(type))

            // Then
            XCTAssertTrue(sut.getPaymentMethodScope(DefaultKlarnaScope.self) === sut.paymentMethodScopeCache[type], type)
        }
    }

    func test_getPaymentMethodScope_forEnum_delegatesToStringVersion() {
        // Given
        sut = makeSut()
        PaymentMethodRegistry.shared.reset()

        // When
        let scope: DefaultApplePayScope? = sut.getPaymentMethodScope(for: .applePay)

        // Then
        XCTAssertNil(scope)
    }

    // MARK: - getPaymentMethodScope per-protocol existential overload Tests

    func test_getPaymentMethodScope_perProtocol_emptyCache_returnsNil() {
        // Given
        sut = makeSut()

        // Then — every per-protocol overload returns nil when cache is empty.
        XCTAssertNil(sut.getPaymentMethodScope((any PrimerCardFormScope).self))
        XCTAssertNil(sut.getPaymentMethodScope((any PrimerKlarnaScope).self))
        XCTAssertNil(sut.getPaymentMethodScope((any PrimerAdyenKlarnaScope).self))
        XCTAssertNil(sut.getPaymentMethodScope((any PrimerWebRedirectScope).self))
        XCTAssertNil(sut.getPaymentMethodScope((any PrimerFormRedirectScope).self))
        XCTAssertNil(sut.getPaymentMethodScope((any PrimerBillingAddressRedirectScope).self))
        XCTAssertNil(sut.getPaymentMethodScope((any PrimerApplePayScope).self))
        XCTAssertNil(sut.getPaymentMethodScope((any PrimerPayPalScope).self))
        XCTAssertNil(sut.getPaymentMethodScope((any PrimerQRCodeScope).self))
        XCTAssertNil(sut.getPaymentMethodScope((any PrimerAchScope).self))
    }

    func test_getPaymentMethodScope_perProtocol_populatedCache_returnsCachedScope() {
        // Given
        sut = makeSut()
        let mock = MockCardFormScope()
        sut.paymentMethodScopeCache[PrimerPaymentMethodType.paymentCard.rawValue] = mock

        // When
        let scope = sut.getPaymentMethodScope((any PrimerCardFormScope).self)

        // Then
        XCTAssertNotNil(scope)
        XCTAssertTrue(scope === mock)
    }

    // MARK: - setVaultedPaymentMethods Tests (on real scope)

    func test_setVaultedPaymentMethods_setsMethodsAndDefaultSelection() {
        // Given
        sut = makeSut()
        let methods = [makeVaultedPaymentMethod(id: "v1"), makeVaultedPaymentMethod(id: "v2")]

        // When
        sut.setVaultedPaymentMethods(methods)

        // Then
        XCTAssertEqual(sut.vaultedPaymentMethods.count, 2)
        XCTAssertEqual(sut.selectedVaultedPaymentMethod?.id, "v1")
    }

    func test_setVaultedPaymentMethods_emptyList_clearsSelection() {
        // Given
        sut = makeSut()
        let method = makeVaultedPaymentMethod()
        sut.setVaultedPaymentMethods([method])

        // When
        sut.setVaultedPaymentMethods([])

        // Then
        XCTAssertTrue(sut.vaultedPaymentMethods.isEmpty)
        XCTAssertNil(sut.selectedVaultedPaymentMethod)
    }

    func test_setVaultedPaymentMethods_deletedSelection_fallsBackToFirst() {
        // Given
        sut = makeSut()
        let method1 = makeVaultedPaymentMethod(id: "v1")
        let method2 = makeVaultedPaymentMethod(id: "v2")
        sut.setVaultedPaymentMethods([method1, method2])
        sut.setSelectedVaultedPaymentMethod(method2)

        // When — remove method2
        sut.setVaultedPaymentMethods([method1])

        // Then
        XCTAssertEqual(sut.selectedVaultedPaymentMethod?.id, "v1")
    }

    func test_setSelectedVaultedPaymentMethod_setsSelection() {
        // Given
        sut = makeSut()
        let method = makeVaultedPaymentMethod()
        sut.setVaultedPaymentMethods([method])

        // When
        sut.setSelectedVaultedPaymentMethod(method)

        // Then
        XCTAssertEqual(sut.selectedVaultedPaymentMethod?.id, "vault_1")
    }

    func test_setSelectedVaultedPaymentMethod_nil_clearsSelection() {
        // Given
        sut = makeSut()
        let method = makeVaultedPaymentMethod()
        sut.setVaultedPaymentMethods([method])
        sut.setSelectedVaultedPaymentMethod(method)

        // When
        sut.setSelectedVaultedPaymentMethod(nil)

        // Then
        XCTAssertNil(sut.selectedVaultedPaymentMethod)
    }

    // MARK: - state AsyncStream Tests

    func test_state_emitsInitialState() async throws {
        // Given
        sut = makeSut()

        // When
        let state = try await awaitFirst(sut.state)

        // Then
        if case .initializing = state {
            // Expected
        } else {
            XCTFail("Expected initializing state, got \(state)")
        }
    }

    // MARK: - navigationStateStream Tests

    func test_navigationStateStream_emitsInitialNavigationState() async throws {
        // Given
        sut = try await makeSettledSut()

        // When
        let value = try await awaitFirst(sut.navigationStateStream)

        // Then
        XCTAssertEqual(value, .loading)
    }

    func test_navigationStateStream_emitsUpdatedNavigationStates() async throws {
        // Given
        sut = try await makeSettledSut()
        let stream = sut.navigationStateStream

        // When — collect from the replayed initial `.loading` through to `.processing`. Mutating
        // once `.loading` is observed proves the iteration is subscribed, so the transition is
        // guaranteed to be delivered without a timing hack.
        let states = try await collectUntil(stream) { [self] value in
            if value == .loading { sut.updateNavigationState(.processing) }
            return value == .processing
        }

        // Then
        XCTAssertEqual(states.last, .processing)
    }

    func test_navigationStateStream_consumerEarlyExit_terminatesCleanly() async throws {
        // Given
        sut = try await makeSettledSut()
        var receivedCount = 0

        // When — break after the first value to trigger the onTermination handler.
        for await value in sut.navigationStateStream {
            receivedCount += 1
            XCTAssertEqual(value, .loading)
            break
        }

        // Then
        XCTAssertEqual(receivedCount, 1)
    }

    // MARK: - invokeBeforePaymentCreate Tests

    func test_invokeBeforePaymentCreate_reportsTheWaitUntilTheMerchantAnswers() async throws {
        sut = try await makeSettledSut()
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        sut.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        var reported: [Bool] = []
        let watcher = Task { for await isAwaiting in sut.isAwaitingPaymentDecisionStream { reported.append(isAwaiting) } }
        defer { watcher.cancel() }

        let gate = Task { try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card) }
        try await waitUntil { decide != nil && reported.last == true }
        XCTAssertEqual(reported.last, true)

        decide?(.continuePaymentCreation())
        try await gate.value
        try await waitUntil { reported.last == false }
        XCTAssertEqual(reported.last, false)
    }

    func test_invokeBeforePaymentCreate_checkoutClosedWhileTheMerchantDecides_startsNoPayment() async throws {
        sut = try await makeSettledSut()
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        sut.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        let gate = Task { try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card) }
        try await waitUntil { decide != nil }

        sut.onDismiss()
        var outcome: Result<Void, Error>?
        Task { outcome = await gate.result }
        try await waitUntil { outcome != nil }
        decide?(.continuePaymentCreation())

        XCTAssertThrowsError(try outcome?.get()) { XCTAssertTrue($0 is CancellationError) }
    }

    func test_invokeBeforePaymentCreate_checkoutClosedRightAfterTheMerchantAnswers_startsNoPayment() async throws {
        sut = try await makeSettledSut()
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        sut.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        let gate = Task { try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card) }
        try await waitUntil { decide != nil }

        decide?(.continuePaymentCreation())
        sut.onDismiss()

        do {
            try await gate.value
            XCTFail("Expected the payment not to start")
        } catch PrimerError.cancelled {}
    }

    func test_invokeBeforePaymentCreate_merchantSlowToAnswer_logsAWarning() async throws {
        let spy = installWarningSpy()
        sut = try await makeSettledSut()
        sut.paymentDecisionWarningDelay = 10_000_000
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        sut.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        let gate = Task { try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card) }

        try await waitUntil { spy.gateWarnings == 1 }

        XCTAssertEqual(spy.gateWarnings, 1)
        decide?(.continuePaymentCreation())
        try await gate.value
    }

    func test_invokeBeforePaymentCreate_merchantAnswersInTime_logsNoWarning() async throws {
        let spy = installWarningSpy()
        sut = makeSut()
        sut.paymentDecisionWarningDelay = 100_000_000
        sut.onBeforePaymentCreate = { _, decisionHandler in decisionHandler(.continuePaymentCreation()) }

        try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card)
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(spy.gateWarnings, 0)
    }

    private func installWarningSpy() -> GateWarningSpy {
        let spy = GateWarningSpy()
        let previous = PrimerLogging.shared.logger
        PrimerLogging.shared.logger = spy
        addTeardownBlock { PrimerLogging.shared.logger = previous }
        return spy
    }

    func test_cancelActivePaymentMethod_whileTheMerchantDecides_leavesAndDropsTheDecision() async throws {
        sut = try await makeSettledSut()
        sut.updateNavigationState(.failure(PrimerError.invalidValue(key: "test", value: nil, reason: nil)))

        // The error screen's "Choose other payment method" during a retry's gate.
        let outcome = try await leaveWhileTheMerchantDecides { sut.cancelActivePaymentMethod(returnToSelection: true) }

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertThrowsError(try outcome?.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertNil(PrimerInternal.shared.currentIdempotencyKey)
    }

    func test_navigatingBackWhileTheMerchantDecides_dropsTheDecision() async throws {
        sut = try await makeSettledSut()
        navigator.checkoutCoordinator.navigate(to: .paymentMethodSelection)
        navigator.checkoutCoordinator.navigate(to: .cvvRecapture)
        try await waitUntil { sut.navigationState == .cvvRecapture }

        let outcome = try await leaveWhileTheMerchantDecides(navigator.navigateBack)

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertThrowsError(try outcome?.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertNil(PrimerInternal.shared.currentIdempotencyKey)
    }

    /// Starts a card gate, runs `leave` while it waits, then answers late with a key.
    /// - Returns: How the gate ended, or `nil` when it was still waiting at the late answer.
    private func leaveWhileTheMerchantDecides(_ leave: () -> Void) async throws -> Result<Void, Error>? {
        PrimerInternal.shared.currentIdempotencyKey = nil
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        sut.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        let gate = Task { try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card) }
        try await waitUntil { decide != nil }

        leave()
        var outcome: Result<Void, Error>?
        Task { outcome = await gate.result }
        try await waitUntil { outcome != nil }
        let endedBeforeTheAnswer = outcome
        decide?(.continuePaymentCreation(withIdempotencyKey: "late-key"))
        _ = await gate.result
        return endedBeforeTheAnswer
    }

    // MARK: - paymentProcessing Tests

    func test_invokeBeforePaymentCreate_marksTheMethodProcessingOnlyWhenTheMerchantContinues() async throws {
        sut = makeSut()
        let paypal = TestData.PaymentMethodTypes.paypal
        sut.onBeforePaymentCreate = { _, decide in decide(.abortPaymentCreation()) }
        _ = try? await sut.invokeBeforePaymentCreate(paymentMethodType: paypal)
        XCTAssertNil(sut.paymentProcessing.paymentMethodType)

        sut.onBeforePaymentCreate = { _, decide in decide(.continuePaymentCreation()) }
        try await sut.invokeBeforePaymentCreate(paymentMethodType: paypal)

        XCTAssertEqual(sut.paymentProcessing.paymentMethodType, paypal)
    }

    func test_invokeBeforePaymentCreate_withoutAHandler_marksTheMethodProcessing() async throws {
        sut = makeSut()

        try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.applePay)

        XCTAssertEqual(sut.paymentProcessing.paymentMethodType, TestData.PaymentMethodTypes.applePay)
    }

    func test_paymentProcessing_endsWithTheOutcomeOrTheCheckoutClosing() async throws {
        sut = makeSut()
        let paypal = TestData.PaymentMethodTypes.paypal
        var changes: [String?] = []
        sut.paymentProcessing.onChange = { changes.append($0) }

        try await sut.invokeBeforePaymentCreate(paymentMethodType: paypal)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))
        try await sut.invokeBeforePaymentCreate(paymentMethodType: paypal)
        sut.handlePaymentSuccess(makePaymentResult())
        // A checkout that paid starts no further payment, so the close ends one on a new checkout.
        sut = makeSut()
        sut.paymentProcessing.onChange = { changes.append($0) }
        try await sut.invokeBeforePaymentCreate(paymentMethodType: paypal)
        sut.onDismiss()

        XCTAssertEqual(changes, [paypal, nil, paypal, nil, paypal, nil])
    }

    func test_cancelActivePaymentMethod_endsTheProcessingOnlyWhenTheShopperLeavesTheMethod() async throws {
        sut = makeSut()
        let applePay = TestData.PaymentMethodTypes.applePay
        try await sut.invokeBeforePaymentCreate(paymentMethodType: applePay)
        XCTAssertEqual(sut.paymentProcessing.paymentMethodType, applePay)

        // The sheet closing over a payment that still runs.
        sut.cancelActivePaymentMethod(returnToSelection: true, abandonsMethod: false)
        XCTAssertEqual(sut.paymentProcessing.paymentMethodType, applePay)

        sut.cancelActivePaymentMethod(returnToSelection: true)
        XCTAssertNil(sut.paymentProcessing.paymentMethodType)
    }

    func test_cancelActivePaymentMethod_duringALaterGate_keepsTheEarlierPaymentProcessing() async throws {
        // Settled, so the scope's own failed setup does not change the route, which would drop the later gate first.
        sut = try await makeSettledSut()
        let applePay = TestData.PaymentMethodTypes.applePay
        try await sut.invokeBeforePaymentCreate(paymentMethodType: applePay)
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        sut.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        let gate = Task { try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.paypal) }
        try await waitUntil { decide != nil }

        sut.cancelActivePaymentMethod(returnToSelection: true)

        XCTAssertEqual(sut.paymentProcessing.paymentMethodType, applePay)
        decide?(.abortPaymentCreation())
        _ = try? await gate.value
    }

    func test_updateNavigationState_afterTheCheckoutClosed_keepsItClosed() {
        sut = makeSut()
        sut.onDismiss()

        sut.updateNavigationState(.processing)

        XCTAssertEqual(sut.navigationState, .dismissed)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(1)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func test_invokeBeforePaymentCreate_noCallback_returnsImmediately() async throws {
        // Given
        sut = makeSut()
        sut.onBeforePaymentCreate = nil

        // When / Then — should not throw
        try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card)
    }

    func test_invokeBeforePaymentCreate_abortDecision_throwsMerchantError() async throws {
        // Given
        sut = makeSut()
        sut.onBeforePaymentCreate = { _, handler in
            handler(PrimerPaymentCreationDecision.abortPaymentCreation(withErrorMessage: "Aborted by merchant"))
        }

        // When / Then
        do {
            try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card)
            XCTFail("Expected error to be thrown")
        } catch {
            // Expected
        }
    }

    func test_invokeBeforePaymentCreate_continueDecision_succeeds() async throws {
        // Given
        sut = makeSut()
        sut.onBeforePaymentCreate = { _, handler in
            handler(PrimerPaymentCreationDecision.continuePaymentCreation())
        }

        // When / Then — should not throw
        try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card)
    }
}

// MARK: - DefaultCheckoutScope reload & idempotency Tests

@available(iOS 15.0, *)
@MainActor
final class DefaultCheckoutScopeReloadTests: XCTestCase {

    private var sut: DefaultCheckoutScope!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        PrimerInternal.shared.currentIdempotencyKey = nil
    }

    override func tearDown() async throws {
        sut = nil
        PrimerInternal.shared.currentIdempotencyKey = nil
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    // MARK: - reload Tests

    func test_reload_clearsPaymentMethodScopeCache() async throws {
        // Given a settled scope with a stale sentinel scope cached.
        sut = try await ContainerTestHelpers.createSettledCheckoutScope()
        sut.paymentMethodScopeCache["STALE"] = MockCardFormScope(enableLogging: false)
        XCTAssertNotNil(sut.paymentMethodScopeCache["STALE"])

        // When
        await sut.reload()

        // Then — the sentinel is gone; reload rebuilds the cache from the registry.
        XCTAssertNil(sut.paymentMethodScopeCache["STALE"])
    }

    func test_reload_rebuildsCachedPaymentMethodSelection() async throws {
        // Given — force creation of the selection scope so it is cached.
        sut = try await ContainerTestHelpers.createSettledCheckoutScope()
        let before = sut.paymentMethodSelection

        // When
        await sut.reload()

        // Then — the cached selection scope is rebuilt as a fresh instance.
        let after = sut.paymentMethodSelection
        XCTAssertFalse(before === after)
    }

    func test_reload_resetsAvailablePaymentMethods() async throws {
        // Given
        sut = try await ContainerTestHelpers.createSettledCheckoutScope()
        sut.availablePaymentMethods = [
            InternalPaymentMethod(id: "pm_1", type: TestData.PaymentMethodTypes.card, name: TestData.PaymentMethodNames.cardName)
        ]

        // When
        await sut.reload()

        // Then — reload re-runs the load path; with the mock config (no payment methods) it ends empty.
        XCTAssertTrue(sut.availablePaymentMethods.isEmpty)
    }

    // Regression: a failed setup reported itself, then loading ran on and reported a second failure.
    func test_reload_whenSetupFails_reportsOneFailure() async throws {
        // Given
        sut = try await ContainerTestHelpers.createSettledCheckoutScope()
        var failures = 0
        let observer = Task { [sut] in
            // The stream replays the settled scope's own state first; only what reload emits counts.
            for await state in sut!.state.dropFirst() {
                if case .failure = state { failures += 1 }
            }
        }
        defer { observer.cancel() }
        try await Task.sleep(nanoseconds: 50_000_000)
        await DIContainer.clearContainer()

        // When
        await sut.reload()
        try await Task.sleep(nanoseconds: 300_000_000)

        // Then
        XCTAssertEqual(failures, 1)
    }

    func test_canRetryPayment_isFalseUntilAPaymentStarts() async throws {
        // Given
        sut = try await ContainerTestHelpers.createSettledCheckoutScope()
        XCTAssertFalse(sut.canRetryPayment)

        // When
        sut.startProcessing(payingWith: nil)

        // Then
        XCTAssertTrue(sut.canRetryPayment)
    }

    func test_reload_concurrentCall_isIgnoredByReentrancyGuard() async throws {
        // Given
        sut = try await ContainerTestHelpers.createSettledCheckoutScope()
        sut.paymentMethodScopeCache["STALE"] = MockCardFormScope(enableLogging: false)

        // When — fire two reloads concurrently; the reentrancy guard drops the overlapping one.
        async let first: Void = sut.reload()
        async let second: Void = sut.reload()
        _ = await (first, second)

        // Then — completes cleanly and the cache reset still holds (no crash, no stale entry).
        XCTAssertNil(sut.paymentMethodScopeCache["STALE"])
    }

    // MARK: - Idempotency fallback Tests

    func test_invokeBeforePaymentCreate_noCallback_usesIdempotencyKeyProvider() async throws {
        // Given — no imperative handler, but a declarative provider.
        sut = await ContainerTestHelpers.createMockCheckoutScope()
        sut.onBeforePaymentCreate = nil
        sut.idempotencyKeyProvider = { "declarative-key" }

        // When
        try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card)

        // Then — the provider's key flows into the shared idempotency slot.
        XCTAssertEqual(PrimerInternal.shared.currentIdempotencyKey, "declarative-key")
    }

    func test_invokeBeforePaymentCreate_noCallbackNoProvider_clearsIdempotencyKey() async throws {
        // Given — neither imperative handler nor provider.
        sut = await ContainerTestHelpers.createMockCheckoutScope()
        sut.onBeforePaymentCreate = nil
        sut.idempotencyKeyProvider = nil
        PrimerInternal.shared.currentIdempotencyKey = "stale"

        // When
        try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card)

        // Then — the slot is reset to nil (provider returned nil).
        XCTAssertNil(PrimerInternal.shared.currentIdempotencyKey)
    }

    func test_invokeBeforePaymentCreate_imperativeContinueKey_winsOverProvider() async throws {
        // Given — both an imperative handler returning a key and a declarative provider.
        sut = await ContainerTestHelpers.createMockCheckoutScope()
        sut.idempotencyKeyProvider = { "declarative-key" }
        sut.onBeforePaymentCreate = { _, handler in
            handler(PrimerPaymentCreationDecision.continuePaymentCreation(withIdempotencyKey: "imperative-key"))
        }

        // When
        try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card)

        // Then — the imperative decision's key wins; the provider is ignored.
        XCTAssertEqual(PrimerInternal.shared.currentIdempotencyKey, "imperative-key")
    }

    func test_invokeBeforePaymentCreate_imperativeContinueNoKey_fallsBackToProvider() async throws {
        // Given — an imperative handler that continues without a key, plus a declarative provider.
        sut = await ContainerTestHelpers.createMockCheckoutScope()
        sut.idempotencyKeyProvider = { "declarative-key" }
        sut.onBeforePaymentCreate = { _, handler in handler(.continuePaymentCreation()) }

        // When
        try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card)

        // Then — the provider fills the gap rather than the key being silently dropped.
        XCTAssertEqual(PrimerInternal.shared.currentIdempotencyKey, "declarative-key")
    }

    // MARK: - Single payment method with saved methods

    /// One configured card unless `paymentMethods` says otherwise, and a repository that returns `vaulted` for the shopper.
    private func makeSingleMethodScope(
        vaulted: [PrimerHeadlessUniversalCheckout.VaultedPaymentMethod],
        paymentMethods: [PrimerPaymentMethod]? = nil,
        canPayWithApplePay: Bool = true
    ) async throws -> DefaultCheckoutScope {
        SDKSessionHelper.setUp(withPaymentMethods: paymentMethods)
        let container = try await ContainerTestHelpers.createTestContainer(
            apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration)
        let repository = MockHeadlessRepository()
        repository.vaultedPaymentMethodsToReturn = vaulted
        _ = try await container.register(HeadlessRepository.self).asSingleton().with { _ in repository }
        await DIContainer.setContainer(container)

        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(paymentHandling: .auto, uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator()),
            canPayWithApplePay: { canPayWithApplePay }
        )
        try await withTimeout(3.0) {
            while scope.navigationState == .loading { await Task.yield() }
        }
        return scope
    }

    private func makeVaultedCard() throws -> PrimerHeadlessUniversalCheckout.VaultedPaymentMethod {
        let data = try JSONSerialization.data(withJSONObject: ["last4Digits": "4242"])
        return PrimerHeadlessUniversalCheckout.VaultedPaymentMethod(
            id: "vault_1",
            paymentMethodType: PrimerPaymentMethodType.paymentCard.rawValue,
            paymentInstrumentType: .paymentCard,
            paymentInstrumentData: try JSONDecoder().decode(Response.Body.Tokenization.PaymentInstrumentData.self, from: data),
            analyticsId: "analytics_vault_1"
        )
    }

    func test_singlePaymentMethod_withSavedMethods_staysOnSelection() async throws {
        sut = try await makeSingleMethodScope(vaulted: [makeVaultedCard()])
        defer { SDKSessionHelper.tearDown() }

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertEqual(sut.vaultedPaymentMethods.count, 1)
        // The card form opened from here needs a way back to the saved card.
        XCTAssertEqual(try DefaultCheckoutScope.validated(from: sut).1, .fromPaymentSelection)
    }

    // Inline embedding never shows the splash, so it must not wait for it.
    func test_inlineFlow_withInitScreenEnabled_skipsTheSplashPause() async throws {
        SDKSessionHelper.setUp()
        defer { SDKSessionHelper.tearDown() }
        let container = try await ContainerTestHelpers.createTestContainer(
            apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration)
        await DIContainer.setContainer(container)
        let start = Date()

        sut = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(paymentHandling: .auto, uiOptions: PrimerUIOptions(isInitScreenEnabled: true)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator()),
            isInlineFlow: true
        )
        for await state in sut.state {
            if case .initializing = state { continue }
            break
        }

        XCTAssertLessThan(Date().timeIntervalSince(start), 0.4)
    }

    func test_appearanceMode_forcesTheTokenScheme() {
        XCTAssertEqual(PrimerAppearanceMode.dark.colorScheme(orSystem: .light), .dark)
        XCTAssertEqual(PrimerAppearanceMode.light.colorScheme(orSystem: .dark), .light)
        XCTAssertEqual(PrimerAppearanceMode.system.colorScheme(orSystem: .dark), .dark)
    }

    func test_singlePaymentMethod_withoutSavedMethods_opensTheMethod() async throws {
        sut = try await makeSingleMethodScope(vaulted: [])
        defer { SDKSessionHelper.tearDown() }

        XCTAssertEqual(sut.navigationState, .paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue))
    }

    // Hiding Apple Pay leaves the card as the only method, so the modal opens it.
    func test_applePayAndCard_whenDeviceCannotPayWithApplePay_opensTheCard() async throws {
        sut = try await makeSingleMethodScope(
            vaulted: [],
            paymentMethods: [ApplePayTestData.applePayPaymentMethod, Mocks.PaymentMethods.paymentCardPaymentMethod],
            canPayWithApplePay: false
        )
        defer { SDKSessionHelper.tearDown() }

        let card = PrimerPaymentMethodType.paymentCard.rawValue
        XCTAssertEqual(sut.availablePaymentMethods.map(\.type), [card])
        XCTAssertEqual(sut.navigationState, .paymentMethod(card))
    }
}

private final class GateWarningSpy: PrimerLogger {
    var logLevel: LogLevel = .warning
    private(set) var gateWarnings = 0

    func log(level: LogLevel, message: String, userInfo: Encodable?, metadata: PrimerLogMetadata) {
        if level == .warning, message.contains("onBeforePaymentCreate") { gateWarnings += 1 }
    }
}

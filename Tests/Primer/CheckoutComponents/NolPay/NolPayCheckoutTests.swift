//
//  NolPayCheckoutTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// Nol Pay inside a running checkout, which opens it directly when it is the only method.
@available(iOS 15.0, *)
@MainActor
final class NolPayCheckoutTests: XCTestCase {

    private let card = "0011223344"
    private let repository = MockNolPayRepository()
    private var sut: DefaultCheckoutScope!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
    }

    override func tearDown() async throws {
        sut = nil
        PaymentMethodRegistry.shared.reset()
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_launch_withOnlyNolPay_opensThePhoneNumberScreen() async throws {
        sut = try await makeSettledScope()

        let step = try await openedStep()

        XCTAssertEqual(step, .phoneNumber)
    }

    func test_launch_withOnlyNolPay_onADeviceWithoutNFC_opensTheMessage() async throws {
        repository.isNFCAvailable = false
        sut = try await makeSettledScope()

        let step = try await openedStep()

        XCTAssertEqual(step, .nfcUnavailable)
        XCTAssertTrue(repository.calls.isEmpty)
    }

    func test_closingTheCheckoutWhileThePaymentIsCreated_stopsWithoutAnOutcome() async throws {
        sut = try await makeSettledScope()
        let scope = try await showCards()
        repository.whileCreatingPayment = { [unowned self] in sut.onDismiss() }

        scope.selectCard(card)

        try await settle(after: "createPayment")
        XCTAssertEqual(repository.calls.last, "createPayment")
        let state = try await awaitFirst(scope.state)
        XCTAssertEqual(state.step, .paying)
        XCTAssertEqual(sut.navigationState, .dismissed)
    }

    func test_closingTheCheckoutBeforeTheTap_stopsThePollingAndNeitherTapsNorResumes() async throws {
        sut = try await makeSettledScope()
        let scope = try await showCards()
        repository.whileCreatingPayment = { [unowned self] in sut.checkoutDidClose() }

        scope.selectCard(card)

        try await settle(after: "createPayment")
        XCTAssertEqual(repository.calls.last, "createPayment")
        XCTAssertGreaterThan(repository.cancelPollingCallCount, 0)
    }

    // A close the checkout does not own, such as the presenter's, leaves the route as it is, so the stopped run must leave it.
    func test_closingTheCheckoutBeforeTheTap_leavesTheProcessingRouteWithoutAnOutcome() async throws {
        sut = try await makeSettledScope()
        let scope = try await showCards()
        repository.whileCreatingPayment = { [unowned self] in sut.checkoutDidClose() }

        scope.selectCard(card)

        try await settle(after: "createPayment")
        XCTAssertNotEqual(sut.navigationState, .processing)
        switch sut.currentState {
        case .success, .failure: XCTFail("Expected no outcome, got \(sut.currentState)")
        default: break
        }
    }

    func test_cancelledPollingAfterTheClose_leavesTheProcessingRoute() async throws {
        let step = try await closeWhileCompleting(with: .failure(PrimerError.cancelled(paymentMethodType: "NOL_PAY")))

        XCTAssertEqual(step, .paying)
        XCTAssertNotEqual(sut.navigationState, .processing)
    }

    func test_closingTheCheckoutAfterTheTap_stillReportsTheSuccess() async throws {
        let step = try await closeWhileCompleting(with: .success(PaymentResult(paymentId: "pay_nol", status: .success)))

        XCTAssertEqual(step, .success)
        guard case let .success(result) = sut.currentState else { return XCTFail("Expected the success, got \(sut.currentState)") }
        XCTAssertEqual(result.paymentId, "pay_nol")
    }

    func test_closingTheCheckoutAfterTheTap_stillReportsTheFailure() async throws {
        let step = try await closeWhileCompleting(with: .failure(PrimerError.nolError(code: "1", message: "declined")))

        guard case .failure = step else { return XCTFail("Expected the failure step, got \(step)") }
        guard case .failure = sut.currentState else { return XCTFail("Expected the failure, got \(sut.currentState)") }
    }

    func test_selectCard_whenTheGateEndsCancelled_returnsToTheCardsWithoutPaying() async throws {
        // Given
        sut = try await makeSettledScope()
        let scope = try await showCards()
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        sut.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        scope.selectCard(card)
        _ = try await awaitValue(sut.isAwaitingPaymentDecisionStream, equalTo: true)

        // When the paying task is cancelled while the merchant decides
        scope.checkoutDidClose()
        decide?(.continuePaymentCreation())
        try await Task.sleep(nanoseconds: 200_000_000)

        // Then
        let step = try await awaitFirst(scope.state).step
        XCTAssertEqual(step, .cards)
        XCTAssertFalse(repository.calls.contains("createPayment"))
        XCTAssertEqual(sut.navigationState, .paymentMethod("NOL_PAY"))
        guard case .ready = sut.currentState else { return XCTFail("Expected no outcome, got \(sut.currentState)") }
    }

    // The error screen stays when the shopper drags the sheet back, so its Retry has to pay again.
    func test_retry_afterASwipeDroppedTheRetrysDecision_paysAgain() async throws {
        sut = try await makeSettledScope()
        let scope = try await showCards()
        repository.requestPaymentError = PrimerError.nolError(code: "1", message: "declined")
        scope.selectCard(card)
        await waitUntil { if case .failure = self.sut.navigationState { true } else { false } }
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        sut.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        sut.retryPayment()
        _ = try await awaitValue(sut.isAwaitingPaymentDecisionStream, equalTo: true)
        sut.checkoutWillClose()
        _ = try await awaitValue(scope.state, matching: { $0.step == .cards })
        sut.checkoutDidStay()
        decide = nil

        sut.retryPayment()
        await waitUntil { decide != nil }
        repository.requestPaymentError = nil
        decide?(.continuePaymentCreation())

        await waitUntil { if case .success = self.sut.currentState { true } else { false } }
        XCTAssertEqual(repository.paidCards, [card, card])
    }

    func test_cancel_beforeTheMerchantIsAsked_returnsToTheListWithoutPaying() async throws {
        let step = try await leaveBeforeTheMerchantIsAsked { $0.cancel() }

        XCTAssertEqual(step, .cards)
    }

    func test_back_beforeTheMerchantIsAsked_returnsToTheListWithoutPaying() async throws {
        let step = try await leaveBeforeTheMerchantIsAsked { $0.onBack() }

        XCTAssertEqual(step, .cards)
    }

    func test_cancel_whileTheMerchantDecides_startsNoPaymentWhenTheMerchantContinues() async throws {
        let step = try await cancelWhileTheMerchantDecides(answer: .continuePaymentCreation())

        XCTAssertEqual(step, .cards)
    }

    func test_cancel_whileTheMerchantDecides_returnsToTheCardsWhenTheMerchantAborts() async throws {
        let step = try await cancelWhileTheMerchantDecides(answer: .abortPaymentCreation())

        XCTAssertEqual(step, .cards)
    }

    // MARK: - Helpers

    /// Leaves while the checkout tracks the selection, the step before it asks the merchant, so it lets the shopper go.
    private func leaveBeforeTheMerchantIsAsked(
        _ leave: @escaping @MainActor @Sendable (DefaultNolPayScope) -> Void
    ) async throws -> PrimerNolPayState.Step {
        let analytics = SelectionHookAnalytics()
        sut = try await makeSettledScope(withCard: true, analytics: analytics)
        let scope = try await openFromTheList()
        await analytics.onSelection { leave(scope) }

        scope.selectCard(card)

        await waitUntil { self.repository.calls.contains("createPayment") || self.sut.navigationState == .paymentMethodSelection }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertFalse(repository.calls.contains("createPayment"))
        return try await awaitFirst(scope.state).step
    }

    /// Cancel leaves in one tap while the merchant decides, and the late answer starts nothing.
    private func cancelWhileTheMerchantDecides(answer: PrimerPaymentCreationDecision) async throws -> PrimerNolPayState.Step {
        sut = try await makeSettledScope(withCard: true)
        let scope = try await openFromTheList()
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        sut.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        scope.selectCard(card)
        _ = try await awaitValue(sut.isAwaitingPaymentDecisionStream, equalTo: true)

        scope.cancel()
        decide?(answer)

        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertFalse(repository.calls.contains("createPayment"))
        if case .failure = sut.currentState { XCTFail("Expected no outcome, got \(sut.currentState)") }
        return try await awaitFirst(scope.state).step
    }

    private func openFromTheList() async throws -> DefaultNolPayScope {
        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        sut.handlePaymentMethodSelection(try XCTUnwrap(sut.availablePaymentMethods.first { $0.type == "NOL_PAY" }))
        let scope = try await showCards()
        XCTAssertTrue(scope.presentationContext.shouldShowBackButton)
        return scope
    }

    private func openedStep() async throws -> PrimerNolPayState.Step {
        XCTAssertEqual(sut.navigationState, .paymentMethod("NOL_PAY"))
        let scope = try XCTUnwrap(sut.getPaymentMethodScope(DefaultNolPayScope.self))
        return try await awaitFirst(scope.state).step
    }

    private func closeWhileCompleting(with result: Result<PaymentResult, Error>) async throws -> PrimerNolPayState.Step {
        sut = try await makeSettledScope()
        let scope = try await showCards()
        repository.completePaymentResult = result
        // The presenter's dismiss() and a closed modal reach the method through this, and leave the checkout state as it is.
        repository.whileCompletingPayment = { [unowned self] in sut.checkoutDidClose() }

        scope.selectCard(card)

        try await settle(after: "completePayment")
        XCTAssertEqual(repository.cancelPollingCallCount, 0)
        return try await awaitFirst(scope.state).step
    }

    private func showCards() async throws -> DefaultNolPayScope {
        let scope = try XCTUnwrap(sut.getPaymentMethodScope(DefaultNolPayScope.self))
        scope.updatePhoneNumber("+971501234567")
        scope.submit()
        _ = try await awaitValue(scope.state, matching: { $0.step == .cards })
        return scope
    }

    /// Mocks answer at once, so a flow that ignored the close would tap and report within this wait.
    private func settle(after call: String) async throws {
        await waitUntil { self.repository.calls.contains(call) }
        try await Task.sleep(nanoseconds: 200_000_000)
    }

    /// - Parameter withCard: a second method keeps the list, so leaving Nol Pay returns to it.
    private func makeSettledScope(
        withCard: Bool = false,
        analytics: (any CheckoutComponentsAnalyticsInteractorProtocol)? = nil
    ) async throws -> DefaultCheckoutScope {
        SDKSessionHelper.setUp(
            withPaymentMethods: [Mocks.PaymentMethods.nolPaymentMethod] + (withCard ? [Mocks.PaymentMethods.paymentCardPaymentMethod] : [])
        )
        let container = try await ContainerTestHelpers.createTestContainer(
            apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration,
            analyticsInteractor: analytics
        )
        _ = try await container.register(NolPayRepository.self)
            .asSingleton()
            .with { [repository] _ in repository }
        await DIContainer.setContainer(container)

        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        // The init registers NOL_PAY only when PrimerNolPaySDK is linked, and the load runs after this line.
        NolPayPaymentMethod.register()
        await waitUntil { if case .initializing = scope.currentState { false } else { true } }
        return scope
    }

    private func waitUntil(
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async {
        for _ in 0 ..< 200 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out waiting for the condition", file: file, line: line)
    }
}

/// Runs a hook when the checkout tracks a method selection, which a payment does just before it asks the merchant.
@available(iOS 15.0, *)
private actor SelectionHookAnalytics: CheckoutComponentsAnalyticsInteractorProtocol {

    private var hook: (@MainActor @Sendable () -> Void)?

    func onSelection(_ hook: @escaping @MainActor @Sendable () -> Void) {
        self.hook = hook
    }

    func trackEvent(_ eventType: AnalyticsEventType, metadata: AnalyticsEventMetadata?) async {
        guard eventType == .paymentMethodSelection, let hook else { return }
        self.hook = nil
        await hook()
    }

    func recordThreeDSOutcome(_ outcome: AnalyticsFunnelState.ThreeDSOutcome) async {}
}

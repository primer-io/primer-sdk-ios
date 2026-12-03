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

    func test_closingTheCheckoutWhileThePaymentCompletes_reportsNoSuccess() async throws {
        let step = try await closeWhileCompleting(with: .success(PaymentResult(paymentId: "pay_nol", status: .success)))

        XCTAssertEqual(step, .paying)
    }

    func test_closingTheCheckoutWhileThePaymentCompletes_reportsNoFailure() async throws {
        let step = try await closeWhileCompleting(with: .failure(PrimerError.nolError(code: "1", message: "declined")))

        XCTAssertEqual(step, .paying)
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

    // MARK: - Helpers

    private func openedStep() async throws -> PrimerNolPayState.Step {
        XCTAssertEqual(sut.navigationState, .paymentMethod("NOL_PAY"))
        let scope = try XCTUnwrap(sut.getPaymentMethodScope(DefaultNolPayScope.self))
        return try await awaitFirst(scope.state).step
    }

    private func closeWhileCompleting(with result: Result<PaymentResult, Error>) async throws -> PrimerNolPayState.Step {
        sut = try await makeSettledScope()
        let scope = try await showCards()
        repository.completePaymentResult = result
        repository.whileCompletingPayment = { [unowned self] in sut.onDismiss() }

        scope.selectCard(card)

        try await settle(after: "completePayment")
        XCTAssertEqual(sut.navigationState, .dismissed)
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

    private func makeSettledScope() async throws -> DefaultCheckoutScope {
        SDKSessionHelper.setUp(withPaymentMethods: [Mocks.PaymentMethods.nolPaymentMethod])
        let container = try await ContainerTestHelpers.createTestContainer(
            apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration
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

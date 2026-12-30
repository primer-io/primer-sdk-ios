//
//  BackendDrivenRelayTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable @_spi(PrimerInternal) import PrimerBDCCore
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerSDK
import XCTest

/// A cancelled session can leave two payments behind: a backend-driven one and a card in front of it. The app hears of both.
@available(iOS 16.0, *)
@MainActor
final class BackendDrivenRelayTests: XCTestCase {
    private let config = PrimerPaymentMethod(
        id: "mock_bdc_id", implementationType: .nativeSdk,
        type: "MOCK_BDC", name: "Mock BDC",
        processorConfigId: "pid", surcharge: nil, options: nil, displayMetadata: nil
    )
    private let paid = ClientInstruction.end(outcome: .complete, payment: PaymentInfo(id: "pay_1", orderId: "ord_1", status: "SUCCESS"))
    private let declined = ClientInstruction.end(outcome: .failure, payment: PaymentInfo(id: "pay_1", orderId: "ord_1", status: "DECLINED"))
    private let provider = HeldPayInstructionProvider()
    private let engine = EngineGate()
    private var outcomes: [String] = []
    private var observation: Task<Void, Never>?

    override func tearDown() async throws {
        engine.open()
        provider.answer(with: .failure(CancellationError()))
        observation?.cancel()
        // A cancelled session clears the container from a task of its own, so let it run before the next test.
        try await Task.sleep(nanoseconds: 100_000_000)
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    // MARK: - A card declined after the cancel, in front of the held payment

    func test_cardDeclinedAfterTheCancel_thenTheHeldPaymentSucceeds_reportsBoth() async throws {
        try await declineACardAfterTheCancel()

        provider.answer(with: .success(paid))

        try await assertOutcomes(["failure", "success"])
    }

    func test_cardDeclinedAfterTheCancel_thenTheHeldPaymentIsDeclined_reportsBothFailuresAndNoDismissal() async throws {
        try await declineACardAfterTheCancel()

        provider.answer(with: .success(declined))

        try await assertOutcomes(["failure", "failure"])
    }

    func test_cardDeclinedAfterTheCancel_thenTheHeldPaymentIsCancelled_reportsTheFailureThenTheDismissal() async throws {
        try await declineACardAfterTheCancel()

        provider.answer(with: .failure(BackendDrivenCheckoutCancellation()))

        try await assertOutcomes(["failure", "dismissed"])
    }

    // MARK: - Release

    func test_sessionCancel_duringAPayment_releasesTheCheckoutAfterItsOutcome() async throws {
        weak var released: DefaultCheckoutScope?
        do {
            let scope = try await startFlow()
            try await waitUntil { self.provider.isWaiting }
            try await makeSession(for: scope).cancel()
            observation?.cancel()
            observation = nil
            released = scope
        }
        XCTAssertNotNil(released, "The payment lost its checkout")

        provider.answer(with: .success(paid))

        try await assertOutcomes(["success"])
        try await waitUntil { released == nil }
        XCTAssertNil(released, "The closed checkout was never released")
    }

    // MARK: - Refresh

    func test_refresh_whileARunLoadsItsEngine_keepsItsScope() async throws {
        engine.close()
        let scope = try await startFlow()
        try await waitUntil { self.engine.isWaiting }
        let session = try await makeSession(for: scope)

        let refresh = Task { await session.refresh() }
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(session.phase, .ready, "The reload drops the scope of the running method")
        XCTAssertNotNil(scope.paymentMethodScopeCache[config.type])
        session.cancel()
        refresh.cancel()
    }

    // MARK: - Helpers

    /// The shopper swiped the inline sheet of a held payment away, paid by card and left the page, and then the card was declined.
    private func declineACardAfterTheCancel() async throws {
        let scope = try await startFlow()
        try await waitUntil { self.provider.isWaiting }
        scope.cancelActivePaymentMethod(returnToSelection: true)
        scope.startProcessing(payingWith: nil)
        let session = try await makeSession(for: scope)

        session.cancel()
        scope.handlePaymentError(.unknown(message: "The card was declined"))

        try await assertOutcomes(["failure"])
    }

    /// Waits a little longer, so an outcome too many shows as well.
    private func assertOutcomes(_ expected: [String], file: StaticString = #filePath, line: UInt = #line) async throws {
        try await waitUntil { self.outcomes.count >= expected.count }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(outcomes, expected, file: file, line: line)
    }

    private func startFlow() async throws -> DefaultCheckoutScope {
        let scope = try await ContainerTestHelpers.createReadyCheckoutScope()
        SDKSessionHelper.setUp(withPaymentMethods: [config])
        try await waitUntil { scope.navigationState != .loading }
        let backendDriven = DefaultBackendDrivenScope(
            paymentMethodType: config.type,
            checkoutScope: scope,
            makeFlow: { [provider, engine] config in
                BackendDrivenCheckoutFlow(
                    config: config,
                    makeOrchestrator: { _ in
                        await engine.load()
                        return await BackendDrivenCheckoutOrchestrator(stepOrchestrator: MockBDCStepOrchestrator())
                    },
                    makeInstructionProvider: { _ in provider },
                    remoteLog: BDCRemoteLog(service: MockRemoteLoggingService())
                )
            }
        )
        scope.availablePaymentMethods = [InternalPaymentMethod(id: "mock_bdc_id", type: config.type, name: "Mock BDC")]
        scope.paymentMethodScopeCache[config.type] = backendDriven
        scope.updateNavigationState(.paymentMethod(config.type))
        backendDriven.start()
        return scope
    }

    /// A session that observes `scope` as `start()` does.
    private func makeSession(for scope: DefaultCheckoutScope) async throws -> PrimerCheckoutSession {
        let session = PrimerCheckoutSession(clientToken: MockAppState.mockClientToken)
        session.initializer = CheckoutSDKInitializer(
            clientToken: MockAppState.mockClientToken,
            primerSettings: PrimerSettings(),
            navigator: scope.checkoutNavigator,
            presentationContext: .fromPaymentSelection
        )
        session.setCompletionHandler { [weak self] state in
            switch state {
            case .success: self?.outcomes.append("success")
            case .failure: self?.outcomes.append("failure")
            case .dismissed: self?.outcomes.append("dismissed")
            default: break
            }
        }
        AppState.current.clientToken = MockAppState.mockClientToken
        observation = Task { await session.observeCheckoutState(scope) }
        try await waitUntil { session.phase == .ready }
        return session
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}

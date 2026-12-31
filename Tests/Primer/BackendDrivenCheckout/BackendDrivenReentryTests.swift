//
//  BackendDrivenReentryTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable @_spi(PrimerInternal) import PrimerBDCCore
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerSDK
import XCTest

/// A run the shopper left before its pay request creates no payment, and the method opened next gets a run of its own.
@available(iOS 16.0, *)
@MainActor
final class BackendDrivenReentryTests: XCTestCase {
    private let provider = MockBDCInstructionProvider([
        .end(outcome: .complete, payment: PaymentInfo(id: "pay_1", orderId: "ord_1", status: "SUCCESS"))
    ])
    private let engine = EngineGate()
    private let exchange = EngineGate()
    private let analytics = GatedAnalyticsInteractor()
    private let steps = MockBDCStepOrchestrator()
    private var engineError: Error?
    private var runCount = 0
    private var askCount = 0
    private var scope: DefaultCheckoutScope!
    private var sut: DefaultBackendDrivenScope!

    override func tearDown() async throws {
        engine.open()
        exchange.open()
        analytics.gate.open()
        scope?.onDismiss()
        scope = nil
        sut = nil
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    // MARK: - Leaving before the pay request

    func test_leavingWhileTheEngineLoads_asksNobodyAndPaysNothing() async throws {
        try await makeSUT()
        engine.close()
        openMethod()
        try await waitUntil { self.engine.isWaiting }

        leaveMethod()
        engine.open()

        try await assertTheRunEndedWithoutAPayment(askCount: 0)
    }

    func test_leavingDuringTheTokenExchange_asksNobodyAndPaysNothing() async throws {
        try await makeSUT()
        exchange.close()
        try await pay(withSavedMethod: "vault_1")
        try await waitUntil { self.exchange.isWaiting }

        leaveMethod()
        exchange.open()

        try await assertTheRunEndedWithoutAPayment(askCount: 0)
    }

    func test_leavingWhileAnalyticsIsAwaited_asksNobodyAndPaysNothing() async throws {
        try await makeSUT()
        analytics.gate.close()
        openMethod()
        try await waitUntil { self.analytics.gate.isWaiting }

        leaveMethod()
        analytics.gate.open()

        try await assertTheRunEndedWithoutAPayment(askCount: 0)
    }

    func test_leavingWhileTheMerchantDecides_paysNothing() async throws {
        try await makeSUT()
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        scope.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        openMethod()
        try await waitUntil { decide != nil }

        leaveMethod()
        decide?(.continuePaymentCreation())

        try await assertTheRunEndedWithoutAPayment(askCount: 0)
    }

    func test_aRunLeftBeforeItsPayRequest_showsNoErrorWhenItFails() async throws {
        try await makeSUT()
        engine.close()
        engineError = PrimerError.unknown(message: "The engine did not load")
        openMethod()
        try await waitUntil { self.engine.isWaiting }

        leaveMethod()
        engine.open()

        try await assertTheRunEndedWithoutAPayment(askCount: 0)
        if case .failure = scope.currentState { XCTFail("The left run reported its failure") }
    }

    // MARK: - Opening the method again

    func test_aSecondSavedMethod_pickedWhileTheFirstRunUnwinds_paysWithTheSecond() async throws {
        try await makeSUT()
        engine.close()
        try await pay(withSavedMethod: "vault_1")
        try await waitUntil { self.engine.isWaiting }
        leaveMethod()

        try await pay(withSavedMethod: "vault_2")
        engine.open()

        try await waitUntil { self.scope.hasPaid }
        XCTAssertEqual(provider.paidWithTokenIds, ["once_vault_2"])
        XCTAssertEqual(askCount, 1)
    }

    // The merchant's own list stays under the inline sheet, so a second pick needs no leave.
    func test_aSecondSavedMethod_pickedWithoutLeavingTheFirst_paysWithTheSecond() async throws {
        try await makeSUT()
        exchange.close()
        try await pay(withSavedMethod: "vault_1")
        try await waitUntil { self.exchange.isWaiting }

        try await pay(withSavedMethod: "vault_2")
        exchange.open()

        try await waitUntil { self.scope.hasPaid }
        XCTAssertEqual(provider.paidWithTokenIds, ["once_vault_2"])
    }

    func test_theSameSavedMethodTappedTwice_keepsItsRun() async throws {
        try await makeSUT()
        exchange.close()
        try await pay(withSavedMethod: "vault_1")
        try await waitUntil { self.exchange.isWaiting }

        try await pay(withSavedMethod: "vault_1")
        exchange.open()

        try await waitUntil { self.scope.hasPaid }
        XCTAssertEqual(runCount, 1)
        XCTAssertEqual(askCount, 1)
        XCTAssertEqual(provider.paidWithTokenIds, ["once_vault_1"])
    }

    func test_theMethodOpenedAgainWhileTheLeftRunUnwinds_staysOnTheMethodAndPays() async throws {
        try await makeSUT()
        engine.close()
        openMethod()
        try await waitUntil { self.engine.isWaiting }
        leaveMethod()
        var states: [CheckoutNavigationState] = []

        openMethod()
        let observation = Task { [scope] in for await state in scope!.navigationStateStream { states.append(state) } }
        engine.open()

        try await waitUntil { self.scope.hasPaid }
        observation.cancel()
        XCTAssertEqual(runCount, 2)
        XCTAssertEqual(askCount, 1)
        XCTAssertFalse(states.contains(.paymentMethodSelection), "The left run sent the shopper back to the list")
    }

    func test_theSetupScreen_isDrawnAgainWhenItsMethodIsOpenedAgain() async throws {
        try await makeSUT(setupStart: "ON_SELECT")
        steps.onStart = { try await Task.sleep(nanoseconds: 60_000_000_000) }
        openMethod()
        try await waitForTheSetupScreen()
        sut.schemaDidAppear()
        try await waitUntil { self.provider.setupFlowFetches == 1 }

        leaveMethod()
        openMethod()

        try await waitForTheSetupScreen()
        sut.schemaDidAppear()
        try await waitUntil { self.provider.setupFlowFetches == 2 }
        XCTAssertEqual(provider.setupFlowFetches, 2)
        XCTAssertEqual(scope.navigationState, .paymentMethod(sut.paymentMethodType))
    }

    func test_closingTheCheckout_startsNoRunThatStillWaited() async throws {
        try await makeSUT()
        engine.close()
        openMethod()
        try await waitUntil { self.engine.isWaiting }
        leaveMethod()
        openMethod()

        scope.onDismiss()
        engine.open()

        try await waitForTheRunToEnd()
        XCTAssertEqual(runCount, 1)
        XCTAssertEqual(provider.fetchCount, 0)
    }

    func test_closingTheMethodOpenedAgain_returnsToTheListAndStartsNoRun() async throws {
        try await makeSUT()
        engine.close()
        openMethod()
        try await waitUntil { self.engine.isWaiting }
        leaveMethod()
        openMethod()

        sut.cancel()
        engine.open()

        try await assertTheRunEndedWithoutAPayment(askCount: 0)
        XCTAssertEqual(runCount, 1)
    }

    // MARK: - Helpers

    private func makeSUT(setupStart: String = "PAY") async throws {
        scope = try await ContainerTestHelpers.createReadyCheckoutScope(analyticsInteractor: analytics)
        let config = try JSONDecoder().decode(PrimerPaymentMethod.self, from: Data("""
        {"id": "mock_bdc_id", "implementationType": "NATIVE_SDK", "type": "MOCK_BDC", "name": "Mock BDC", "setupStart": "\(setupStart)"}
        """.utf8))
        SDKSessionHelper.setUp(withPaymentMethods: [config])
        try await waitUntil { self.scope.navigationState != .loading }
        scope.onBeforePaymentCreate = { [weak self] _, decisionHandler in
            MainActor.assumeIsolated { self?.askCount += 1 }
            decisionHandler(.continuePaymentCreation())
        }
        let tokenizationService = GatedTokenizationService(gate: exchange)
        sut = DefaultBackendDrivenScope(
            paymentMethodType: config.type,
            checkoutScope: scope,
            makeFlow: { [unowned self, engine, steps, provider] config in
                runCount += 1
                return BackendDrivenCheckoutFlow(
                    config: config,
                    makeOrchestrator: { [weak self] _ in
                        await engine.load()
                        if let error = await self?.engineError { throw error }
                        return await BackendDrivenCheckoutOrchestrator(stepOrchestrator: steps)
                    },
                    makeInstructionProvider: { _ in provider },
                    tokenizationService: tokenizationService,
                    remoteLog: BDCRemoteLog(service: MockRemoteLoggingService())
                )
            }
        )
        scope.availablePaymentMethods = [InternalPaymentMethod(id: "mock_bdc_id", type: config.type, name: "Mock BDC")]
        scope.paymentMethodScopeCache[config.type] = sut
        // Made before a saved method is picked, as the list on screen does, so the pick reaches it.
        _ = scope.paymentMethodSelectionInternal
    }

    private func openMethod() {
        scope.handlePaymentMethodSelection(InternalPaymentMethod(id: "mock_bdc_id", type: "MOCK_BDC", name: "Mock BDC"))
    }

    private func leaveMethod() {
        scope.cancelActivePaymentMethod(returnToSelection: true)
    }

    private func pay(withSavedMethod id: String) async throws {
        let data = try JSONDecoder().decode(Response.Body.Tokenization.PaymentInstrumentData.self, from: Data("{}".utf8))
        scope.vaultManager.setSelectedMethod(PrimerHeadlessUniversalCheckout.VaultedPaymentMethod(
            id: id,
            paymentMethodType: "MOCK_BDC",
            paymentInstrumentType: .unknown,
            paymentInstrumentData: data,
            analyticsId: "analytics_\(id)"
        ))
        await scope.paymentMethodSelectionInternal.payWithVaultedPaymentMethod()
    }

    private func waitForTheSetupScreen() async throws {
        try await waitUntil { self.sut.internalState == .showingSchema }
        XCTAssertEqual(sut.internalState, .showingSchema)
    }

    private func waitForTheRunToEnd() async throws {
        try await waitUntil { self.sut.activeRun == nil }
        XCTAssertNil(sut.activeRun, "The run did not end")
    }

    private func assertTheRunEndedWithoutAPayment(
        askCount: Int, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        try await waitForTheRunToEnd()
        XCTAssertEqual(self.askCount, askCount, "Merchant asked", file: file, line: line)
        XCTAssertEqual(provider.fetchCount, 0, "Pay requests", file: file, line: line)
        XCTAssertEqual(scope.navigationState, .paymentMethodSelection, file: file, line: line)
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(condition(), "Timed out", file: file, line: line)
    }
}

/// Holds the exchange of a saved method's token, which costs one request before the merchant is asked.
private final class GatedTokenizationService: TokenizationServiceProtocol {
    var paymentMethodTokenData: PrimerPaymentMethodTokenData?
    private let gate: EngineGate

    init(gate: EngineGate) { self.gate = gate }

    func tokenize(requestBody: Request.Body.Tokenization) async throws -> PrimerPaymentMethodTokenData {
        throw PrimerError.unknown()
    }

    func exchangePaymentMethodToken(
        _ paymentMethodTokenId: String,
        vaultedPaymentMethodAdditionalData: PrimerVaultedPaymentMethodAdditionalData?
    ) async throws -> PrimerPaymentMethodTokenData {
        await gate.load()
        return PrimerPaymentMethodTokenData(
            analyticsId: "analytics", id: paymentMethodTokenId, isVaulted: true, isAlreadyVaulted: true,
            paymentInstrumentType: .unknown, paymentMethodType: "MOCK_BDC",
            paymentInstrumentData: nil, threeDSecureAuthentication: nil,
            token: "once_\(paymentMethodTokenId)", tokenType: .singleUse, vaultData: nil
        )
    }
}

/// Holds the event the payment waits for before it asks the merchant.
private actor GatedAnalyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol {
    @MainActor let gate = EngineGate()

    @MainActor init() {}

    func trackEvent(_ eventType: AnalyticsEventType, metadata: AnalyticsEventMetadata?) async {
        guard eventType == .paymentMethodSelection else { return }
        await gate.load()
    }

    func recordThreeDSOutcome(_ outcome: AnalyticsFunnelState.ThreeDSOutcome) async {}
}

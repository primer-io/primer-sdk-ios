//
//  ConcurrentPaymentDecisionTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

/// One payment at a time, as in the Drop-in: while the merchant decides on one payment, no other payment asks or starts.
@available(iOS 15.0, *)
@MainActor
final class ConcurrentPaymentDecisionTests: XCTestCase {

    private let payPal = InternalPaymentMethod(id: "paypal", type: PrimerPaymentMethodType.payPal.rawValue, name: "PayPal")
    private let payPalInteractor = CountingPayPalInteractor()
    private let vaultInteractor = CountingVaultInteractor()
    private let gate = QueuedGate()
    private var sut: DefaultCheckoutScope!
    private var selection: DefaultPaymentMethodSelectionScope!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        sut = try await ContainerTestHelpers.createSettledCheckoutScope()
        let container = try await ContainerTestHelpers.createTestContainer()
        _ = try await container.register(SubmitVaultedPaymentInteractor.self).asSingleton().with { [vaultInteractor] _ in vaultInteractor }
        await DIContainer.setContainer(container)
        sut.updateNavigationState(.paymentMethodSelection)
        sut.paymentMethodScopeCache[payPal.type] = DefaultPayPalScope(checkoutScope: sut, processPayPalInteractor: payPalInteractor)
        selection = DefaultPaymentMethodSelectionScope(checkoutScope: sut)
        let savedCard = Self.savedCard()
        sut.setVaultedPaymentMethods([savedCard])
        sut.setSelectedVaultedPaymentMethod(savedCard)
        selection.syncSelectedVaultedPaymentMethod()
        sut.onBeforePaymentCreate = gate.handler
    }

    override func tearDown() async throws {
        selection = nil
        sut = nil
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_aPickWhileASavedCardWaits_isRefusedAndOnlyTheSavedCardPays() async {
        let savedCardPayment = Task { await selection.payWithVaultedPaymentMethod() }
        await waitUntil { self.gate.askCount == 1 }

        sut.handlePaymentMethodSelection(payPal)
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(gate.askCount, 1, "PayPal asked the merchant while the saved card waited")
        XCTAssertTrue(sut.isAwaitingPaymentDecision)

        // Answers the newest decision first, as the merchant of the finding did.
        gate.answer(at: gate.askCount - 1, .continuePaymentCreation())
        try? await Task.sleep(nanoseconds: 100_000_000)
        gate.answer(at: 0, .continuePaymentCreation())
        await savedCardPayment.value
        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(vaultInteractor.executeCallCount, 1)
        XCTAssertEqual(payPalInteractor.executeCallCount, 0, "PayPal paid next to the saved card")
    }

    // An inline card form's submit while a saved card waits, for example.
    func test_aPaymentAskedWhileAnotherWaits_isRefusedWithoutAskingTheMerchant() async {
        let savedCardPayment = Task { await selection.payWithVaultedPaymentMethod() }
        await waitUntil { self.gate.askCount == 1 }

        let cardPayment = Task { try await self.sut.invokeBeforePaymentCreate(paymentMethodType: PrimerPaymentMethodType.paymentCard.rawValue) }
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(gate.askCount, 1, "The card asked the merchant while the saved card waited")
        XCTAssertTrue(sut.isAwaitingPaymentDecision)
        gate.abortLaterDecisions()

        if case let .failure(error) = await cardPayment.result {
            XCTAssertTrue(error is CancellationError, "Got \(error)")
        } else {
            XCTFail("A second payment started while the merchant decided on the first")
        }
        gate.answer(at: 0, .continuePaymentCreation())
        await savedCardPayment.value
        XCTAssertEqual(vaultInteractor.executeCallCount, 1)
    }

    // The refused attempt must not unhook the waiting one, so leaving still drops it.
    func test_leavingAfterARefusedAttempt_stillDropsTheWaitingDecision() async {
        let savedCardPayment = Task { await selection.payWithVaultedPaymentMethod() }
        await waitUntil { self.gate.askCount == 1 }
        let cardPayment = Task { try await self.sut.invokeBeforePaymentCreate(paymentMethodType: PrimerPaymentMethodType.paymentCard.rawValue) }
        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertTrue(sut.cancelPendingLaunch())
        gate.answer(at: 0, .continuePaymentCreation())
        gate.abortLaterDecisions()
        _ = await cardPayment.result
        await savedCardPayment.value
        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertFalse(selection.currentState.isVaultPaymentLoading)
        XCTAssertFalse(sut.isAwaitingPaymentDecision)
        XCTAssertEqual(vaultInteractor.executeCallCount, 0, "The saved card paid after the shopper left")
    }

    // A two-finger tap, or an app that calls both in one turn: neither payment runs yet when both pass the entry checks.
    func test_aSavedCardPayAndAPayPalPickInTheSameTurn_onlyOnePays() async {
        sut.onBeforePaymentCreate = nil

        let savedCardPayment = Task { await selection.payWithVaultedPaymentMethod() }
        sut.handlePaymentMethodSelection(payPal)
        await savedCardPayment.value
        try? await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(vaultInteractor.executeCallCount + payPalInteractor.executeCallCount, 1)
    }

    // The other payment took the screen after PayPal had started and before it reached the gate.
    func test_aPickRefusedForARunningPayment_paysWhenPickedAfterThatOneFailed() async {
        sut.onBeforePaymentCreate = nil
        sut.updateNavigationState(.processing)
        sut.paymentMethodScopeCache[payPal.type]?.start()
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(payPalInteractor.executeCallCount, 0, "PayPal paid next to the running payment")

        sut.updateNavigationState(.paymentMethodSelection)
        sut.handlePaymentMethodSelection(payPal)

        await waitUntil { self.payPalInteractor.executeCallCount == 1 }
    }

    // ACH marks its payment as completing on the mandate tap, and the gate lets a marked ACH payment through.
    func test_anAchMandateAcceptedWhileAnotherPaymentCompletes_doesNotPay() async throws {
        sut.onBeforePaymentCreate = nil
        let achInteractor = MockProcessAchPaymentInteractor()
        achInteractor.userDetailsResultToReturn = AchTestData.defaultUserDetails
        achInteractor.stripeDataToReturn = AchTestData.defaultStripeData
        achInteractor.bankCollectorViewControllerToReturn = UIViewController()
        achInteractor.mandateResultToReturn = AchTestData.fullMandateResult
        let ach = DefaultAchScope(checkoutScope: sut, processAchInteractor: achInteractor)
        ach.start()
        _ = try await awaitValue(ach.state, matching: { $0.step == .userDetailsCollection })
        ach.submitUserDetails()
        _ = try await awaitValue(ach.state, matching: { $0.step == .bankAccountCollection })
        ach.achBankCollectorDidSucceed(paymentId: AchTestData.Constants.paymentId)
        _ = try await awaitValue(ach.state, matching: { $0.step == .mandateAcceptance })

        sut.isCompletingPayment = true
        ach.acceptMandate()
        try? await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(achInteractor.completePaymentCallCount, 0)
        XCTAssertTrue(sut.isCompletingPayment, "The other payment lost its mark")
    }

    // MARK: - Helpers

    private static func savedCard() -> PrimerHeadlessUniversalCheckout.VaultedPaymentMethod {
        // swiftlint:disable:next force_try
        let data = try! JSONSerialization.data(withJSONObject: ["last4Digits": "4242"])
        // swiftlint:disable:next force_try
        let instrumentData = try! JSONDecoder().decode(Response.Body.Tokenization.PaymentInstrumentData.self, from: data)
        return PrimerHeadlessUniversalCheckout.VaultedPaymentMethod(
            id: "vault_1",
            paymentMethodType: PrimerPaymentMethodType.paymentCard.rawValue,
            paymentInstrumentType: .paymentCard,
            paymentInstrumentData: instrumentData,
            analyticsId: "analytics_vault_1"
        )
    }

    private func waitUntil(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async {
        for _ in 0 ..< 200 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out waiting for the condition", file: file, line: line)
    }
}

/// Keeps every decision handler the merchant receives, so a test answers them in any order.
private final class QueuedGate: @unchecked Sendable {
    private var decisions: [(PrimerPaymentCreationDecision) -> Void] = []
    var askCount: Int { decisions.count }

    var handler: BeforePaymentCreateHandler {
        { [self] _, decisionHandler in decisions.append(decisionHandler) }
    }

    func answer(at index: Int, _ decision: PrimerPaymentCreationDecision) {
        decisions[index](decision)
    }

    /// Ends any decision after the first, so a test on code that still asks twice does not hang.
    func abortLaterDecisions() {
        decisions.dropFirst().forEach { $0(.abortPaymentCreation()) }
    }
}

private final class CountingPayPalInteractor: ProcessPayPalPaymentInteractor {
    private(set) var executeCallCount = 0

    func execute() async throws -> PaymentResult {
        executeCallCount += 1
        return PaymentResult(paymentId: "paypal-payment", status: .success)
    }
}

@available(iOS 15.0, *)
private final class CountingVaultInteractor: SubmitVaultedPaymentInteractor, @unchecked Sendable {
    private(set) var executeCallCount = 0

    func execute(
        vaultedPaymentMethodId: String,
        paymentMethodType: String,
        additionalData: PrimerVaultedPaymentMethodAdditionalData?
    ) async throws -> PaymentResult {
        executeCallCount += 1
        return PaymentResult(paymentId: "saved-card-payment", status: .success)
    }
}

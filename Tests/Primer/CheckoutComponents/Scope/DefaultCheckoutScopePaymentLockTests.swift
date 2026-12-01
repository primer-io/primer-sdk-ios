//
//  DefaultCheckoutScopePaymentLockTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// A running payment cannot be stopped, so nothing may start another one or navigate away from it.
@available(iOS 15.0, *)
@MainActor
final class DefaultCheckoutScopePaymentLockTests: XCTestCase {

    private var sut: DefaultCheckoutScope!
    private var cardScope: MockPaymentMethodScope!
    private var qrScope: MockPaymentMethodScope!
    private let card = InternalPaymentMethod(id: "card", type: TestData.PaymentMethodTypes.card, name: "Card")
    private let qrMethod = InternalPaymentMethod(id: "qr", type: PrimerPaymentMethodType.xenditOvo.rawValue, name: "OVO")

    override func setUp() async throws {
        try await super.setUp()
        sut = try await ContainerTestHelpers.createReadyCheckoutScope()
        cardScope = MockPaymentMethodScope()
        qrScope = MockPaymentMethodScope()
        sut.availablePaymentMethods = [qrMethod, card]
        sut.paymentMethodScopeCache = [qrMethod.type: qrScope, card.type: cardScope]
        // Any payment that reaches the gate fails at once, so one that should not start shows up as a failure.
        sut.onBeforePaymentCreate = { _, decide in decide(.abortPaymentCreation()) }
        sut.updateNavigationState(.paymentMethodSelection)
    }

    override func tearDown() async throws {
        sut.onDismiss()
        sut = nil
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    // MARK: - While processing

    func test_selectingAMethod_whileProcessing_isIgnored() {
        sut.startProcessing(payingWith: cardScope)

        sut.handlePaymentMethodSelection(qrMethod)

        XCTAssertEqual(sut.navigationState, .processing)
        XCTAssertEqual(qrScope.startCallCount, 0)
    }

    func test_selectingFromTheList_whileProcessing_keepsTheListAsItWas() async throws {
        let selection = DefaultPaymentMethodSelectionScope(checkoutScope: sut, analyticsInteractor: nil)
        sut.startProcessing(payingWith: cardScope)

        selection.onPaymentMethodSelected(paymentMethod: CheckoutPaymentMethod(id: "qr", type: qrMethod.type, name: "OVO"))

        let state = try await awaitFirst(selection.state)
        XCTAssertNil(state.selectedPaymentMethod)
        XCTAssertEqual(sut.navigationState, .processing)
        XCTAssertEqual(qrScope.startCallCount, 0)
    }

    // The lock runs before the start check, so a select the check would reject cannot fail the running payment.
    func test_selectingAMethodTheSessionDoesNotOffer_whileProcessing_keepsThePayment() {
        let selection = DefaultPaymentMethodSelectionScope(checkoutScope: sut, analyticsInteractor: nil)
        let payPal = CheckoutPaymentMethod(id: "paypal", type: PrimerPaymentMethodType.payPal.rawValue, name: "PayPal")
        sut.startProcessing(payingWith: cardScope)

        selection.onPaymentMethodSelected(paymentMethod: payPal)

        XCTAssertEqual(sut.navigationState, .processing)
        if case .failure = sut.currentState { XCTFail("A rejected select failed the running payment") }
    }

    func test_showAll_whileProcessing_isIgnored() {
        let selection = DefaultPaymentMethodSelectionScope(checkoutScope: sut, analyticsInteractor: nil)
        sut.startProcessing(payingWith: cardScope)

        selection.showAllVaultedPaymentMethods()

        XCTAssertEqual(sut.navigationState, .processing)
    }

    func test_selectVaulted_whileAnotherMethodPays_neitherSelectsNorPays() async {
        let selection = DefaultPaymentMethodSelectionScope(checkoutScope: sut, analyticsInteractor: nil)
        sut.cachedPaymentMethodSelection = selection
        let saved = makeVaultedPaymentMethod(id: "vault_1")
        let other = makeVaultedPaymentMethod(id: "vault_2")
        sut.setVaultedPaymentMethods([saved, other])
        sut.setSelectedVaultedPaymentMethod(saved)
        sut.startProcessing(payingWith: cardScope)

        PrimerSelectionSession(scope: selection).selectVaulted(other)
        await settle()

        XCTAssertEqual(sut.selectedVaultedPaymentMethod?.id, saved.id)
        XCTAssertEqual(sut.navigationState, .processing)
    }

    func test_cardSubmit_whileAnotherMethodPays_isIgnored() async {
        let interactor = MockProcessCardPaymentInteractor()
        let form = DefaultCardFormScope(
            checkoutScope: sut,
            presentationContext: .fromPaymentSelection,
            processCardPaymentInteractor: interactor,
            validateInputInteractor: MockValidateInputInteractor(),
            cardNetworkDetectionInteractor: MockCardNetworkDetectionInteractor(),
            analyticsInteractor: MockAnalyticsInteractor(),
            configurationService: MockConfigurationService.withDefaultConfiguration()
        )
        sut.startProcessing(payingWith: nil)

        await form.performSubmit()

        XCTAssertEqual(interactor.executeCallCount, 0)
        XCTAssertFalse(form.structuredState.isLoading)
        XCTAssertEqual(sut.navigationState, .processing)
    }

    func test_refresh_whileProcessing_isIgnored() async throws {
        let session = PrimerCheckoutSession(clientToken: TestData.Tokens.valid)
        let loop = Task { await session.observeCheckoutState(sut) }
        try await waitUntil { session.phase == .ready }
        sut.startProcessing(payingWith: cardScope)

        await session.refresh()

        XCTAssertEqual(sut.navigationState, .processing)
        XCTAssertEqual(session.phase, .ready)
        session.cancel()
        await loop.value
    }

    // MARK: - Outside processing

    func test_retryFromTheFailureScreen_stillOpensTheMethod() {
        sut.handlePaymentMethodSelection(qrMethod)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        sut.retryPayment()

        XCTAssertEqual(sut.navigationState, .paymentMethod(qrMethod.type))
        XCTAssertEqual(qrScope.startCallCount, 2)
    }

    func test_selectingAMethod_afterThePaymentFails_startsIt() {
        sut.startProcessing(payingWith: cardScope)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        sut.handlePaymentMethodSelection(qrMethod)

        XCTAssertEqual(sut.navigationState, .paymentMethod(qrMethod.type))
        XCTAssertEqual(qrScope.startCallCount, 1)
    }

    // MARK: - Helpers

    private func makeVaultedPaymentMethod(id: String) -> PrimerHeadlessUniversalCheckout.VaultedPaymentMethod {
        // swiftlint:disable:next force_try
        let data = try! JSONDecoder().decode(Response.Body.Tokenization.PaymentInstrumentData.self, from: Data(#"{"last4Digits":"4242"}"#.utf8))
        return PrimerHeadlessUniversalCheckout.VaultedPaymentMethod(
            id: id,
            paymentMethodType: PrimerPaymentMethodType.paymentCard.rawValue,
            paymentInstrumentType: .paymentCard,
            paymentInstrumentData: data,
            analyticsId: "analytics_\(id)"
        )
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(condition(), "Timed out waiting")
    }

    private func settle() async {
        for _ in 0 ..< 5 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 100_000_000)
    }
}

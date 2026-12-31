//
//  PaymentAfterOutcomeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

/// After `.dismissed` or `.success` the session delivers nothing more, so a later pay tap on composables the merchant
/// kept on screen starts no payment, with or without `onBeforePaymentCreate`.
@available(iOS 15.0, *)
@MainActor
final class PaymentAfterOutcomeTests: XCTestCase {

    private let card = PrimerPaymentMethodType.paymentCard.rawValue
    private let success = PaymentResult(paymentId: "first-payment", status: .success)
    private var sut: DefaultCheckoutScope!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        sut = try await ContainerTestHelpers.createSettledCheckoutScope()
        sut.updateNavigationState(.paymentMethodSelection)
    }

    override func tearDown() async throws {
        sut = nil
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_afterTheCheckoutClosed_aPaymentWithoutAGateIsCancelled() async {
        sut.onDismiss()

        let error = await refusal(of: card)

        guard case .cancelled = error as? PrimerError else { return XCTFail("Got \(String(describing: error))") }
    }

    func test_afterASuccess_aGatedPaymentAsksNothingAndStopsSilently() async {
        let asks = AskCounter()
        sut.onBeforePaymentCreate = { _, decide in
            asks.count += 1
            decide(.continuePaymentCreation())
        }
        succeedAndReturnToTheList()

        let error = await refusal(of: card)

        XCTAssertTrue(error is CancellationError, "Got \(String(describing: error))")
        XCTAssertEqual(asks.count, 0)
    }

    func test_afterASuccess_aPaymentWithoutAGateStopsSilently() async {
        succeedAndReturnToTheList()

        let error = await refusal(of: card)

        XCTAssertTrue(error is CancellationError, "Got \(String(describing: error))")
    }

    // A silent stop, not `.cancelled`: the card form would raise that as a failure over the delivered success.
    func test_afterASuccess_aSecondCardSubmitStartsNoPaymentAndKeepsTheSuccess() async {
        let interactor = MockProcessCardPaymentInteractor()
        let validator = MockValidateInputInteractor()
        [.cardNumber, .cvv, .expiryDate, .cardholderName].forEach { validator.setValidResult(for: $0) }
        let cardForm = DefaultCardFormScope(
            checkoutScope: sut,
            presentationContext: .fromPaymentSelection,
            processCardPaymentInteractor: interactor,
            validateInputInteractor: validator,
            cardNetworkDetectionInteractor: MockCardNetworkDetectionInteractor(),
            analyticsInteractor: MockAnalyticsInteractor(),
            configurationService: MockConfigurationService.withDefaultConfiguration()
        )
        cardForm.updateCardNumber(TestData.CardNumbers.validVisa)
        cardForm.updateCvv("123")
        cardForm.updateExpiryDate("12/30")
        cardForm.updateCardholderName("John Doe")
        cardForm.updateValidationState(cardNumber: true, cvv: true, expiry: true, cardholderName: true)
        succeedAndReturnToTheList()

        await cardForm.performSubmit()

        XCTAssertEqual(interactor.executeCallCount, 0)
        XCTAssertFalse(cardForm.structuredState.isLoading)
        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        guard case let .success(result) = sut.currentState else { return XCTFail("Got \(sut.currentState)") }
        XCTAssertEqual(result.paymentId, success.paymentId)
    }

    func test_afterASuccess_aSecondSavedCardPaymentStartsNothing() async throws {
        let interactor = CountingVaultInteractor()
        let container = try await ContainerTestHelpers.createTestContainer()
        _ = try await container.register(SubmitVaultedPaymentInteractor.self).asSingleton().with { _ in interactor }
        await DIContainer.setContainer(container)
        let selection = DefaultPaymentMethodSelectionScope(checkoutScope: sut)
        let savedCard = try Self.savedCard()
        sut.setVaultedPaymentMethods([savedCard])
        sut.setSelectedVaultedPaymentMethod(savedCard)
        selection.syncSelectedVaultedPaymentMethod()
        succeedAndReturnToTheList()

        await selection.payWithVaultedPaymentMethod()

        XCTAssertEqual(interactor.executeCallCount, 0)
        XCTAssertFalse(selection.currentState.isVaultPaymentLoading)
        guard case .success = sut.currentState else { return XCTFail("Got \(sut.currentState)") }
    }

    // A method that cannot start writes `.failure` over the delivered success.
    func test_afterASuccess_aRejectedPickStillStopsTheNextPayment() async {
        succeedAndReturnToTheList()
        XCTAssertTrue(sut.rejectsStart(of: "NOT_OFFERED"))

        let error = await refusal(of: card)

        XCTAssertTrue(error is CancellationError, "Got \(String(describing: error))")
    }

    // A pre-payment fetch that fails, such as a bank list, ends in `handlePaymentError`.
    func test_afterASuccess_aLaterFailureStillStopsTheNextPayment() async {
        succeedAndReturnToTheList()
        sut.handlePaymentError(PrimerError.unknown())

        let error = await refusal(of: card)

        XCTAssertTrue(error is CancellationError, "Got \(String(describing: error))")
    }

    // `cancel()` releases the checkout, so a kept selection has no merchant gate to ask and nobody to tell.
    func test_afterTheCheckoutWasReleased_aKeptSelectionPaysNothing() async throws {
        let interactor = CountingVaultInteractor()
        let container = try await ContainerTestHelpers.createTestContainer()
        _ = try await container.register(SubmitVaultedPaymentInteractor.self).asSingleton().with { _ in interactor }
        await DIContainer.setContainer(container)
        let selection = DefaultPaymentMethodSelectionScope(checkoutScope: sut)
        try sut.setVaultedPaymentMethods([Self.savedCard()])
        selection.syncSelectedVaultedPaymentMethod()
        sut.onDismiss()
        weak var released = sut
        sut = nil
        for _ in 0 ..< 200 where released != nil {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNil(released)

        await selection.payWithVaultedPaymentMethod()

        XCTAssertEqual(interactor.executeCallCount, 0)
    }

    // MARK: - Helpers

    /// Inline without the status sheet, the host returns to the merchant's list right after the success.
    private func succeedAndReturnToTheList() {
        sut.handlePaymentSuccess(success)
        sut.updateNavigationState(.paymentMethodSelection)
    }

    private func refusal(of paymentMethodType: String) async -> Error? {
        do {
            try await sut.invokeBeforePaymentCreate(paymentMethodType: paymentMethodType)
            return nil
        } catch {
            return error
        }
    }

    private static func savedCard() throws -> PrimerHeadlessUniversalCheckout.VaultedPaymentMethod {
        let data = try JSONSerialization.data(withJSONObject: ["last4Digits": "4242"])
        let instrumentData = try JSONDecoder().decode(Response.Body.Tokenization.PaymentInstrumentData.self, from: data)
        return PrimerHeadlessUniversalCheckout.VaultedPaymentMethod(
            id: "vault_1",
            paymentMethodType: PrimerPaymentMethodType.paymentCard.rawValue,
            paymentInstrumentType: .paymentCard,
            paymentInstrumentData: instrumentData,
            analyticsId: "analytics_vault_1"
        )
    }
}

private final class AskCounter: @unchecked Sendable {
    var count = 0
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
        return PaymentResult(paymentId: "second-payment", status: .success)
    }
}

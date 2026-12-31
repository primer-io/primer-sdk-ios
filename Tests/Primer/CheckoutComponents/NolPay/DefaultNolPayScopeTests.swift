//
//  DefaultNolPayScopeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class DefaultNolPayScopeTests: XCTestCase {

    private let card = "0011223344"
    private var repository: MockNolPayRepository!
    private var checkoutScope: DefaultCheckoutScope!
    private var sut: DefaultNolPayScope!

    override func setUp() {
        super.setUp()
        repository = MockNolPayRepository()
        checkoutScope = DefaultCheckoutScope(clientToken: TestData.Tokens.valid, settings: PrimerSettings(), navigator: CheckoutNavigator())
        sut = DefaultNolPayScope(checkoutScope: checkoutScope, repository: repository)
    }

    override func tearDown() {
        sut = nil
        checkoutScope = nil
        repository = nil
        SDKSessionHelper.tearDown()
        super.tearDown()
    }

    func test_start_onADeviceWithoutNFC_showsTheMessageAndCallsNothing() async throws {
        repository.isNFCAvailable = false

        sut.start()

        let state = try await awaitFirst(sut.state)
        XCTAssertEqual(state.step, .nfcUnavailable)
        XCTAssertTrue(repository.calls.isEmpty)
    }

    func test_submitPhoneNumber_withAValidNumber_listsTheLinkedCards() async throws {
        let state = try await showCards()

        XCTAssertEqual(state.cards, [card])
        XCTAssertEqual(repository.validatedNumbers, ["+971501234567"])
        XCTAssertEqual(repository.calls, ["validatePhoneNumber", "linkedCards"])
    }

    func test_submitPhoneNumber_withAnInvalidNumber_staysWithTheFieldError() async throws {
        repository.phoneNumberResult = .success(nil)
        sut.start()
        sut.updatePhoneNumber("123")

        sut.submit()

        let state = try await awaitValue(sut.state, matching: { $0.errorMessage != nil })
        XCTAssertEqual(state.step, .phoneNumber)
        XCTAssertEqual(state.errorMessage, CheckoutComponentsStrings.enterValidPhoneNumber)
        XCTAssertEqual(repository.calls, ["validatePhoneNumber"])
    }

    func test_submitPhoneNumber_whenTheLookupFails_endsTheCheckoutInFailure() async throws {
        repository.cardsResult = .failure(PrimerError.nolError(code: "500", message: "offline"))
        try await openNolPay()
        sut.updatePhoneNumber("+971501234567")

        sut.submit()

        _ = try await awaitValue(sut.state, matching: { if case .failure = $0.step { true } else { false } })
        guard case let .failure(error, _) = checkoutScope.currentState, case .nolError = error else {
            return XCTFail("Expected the lookup error, got \(checkoutScope.currentState)")
        }
    }

    func test_lookupFailingAfterTheShopperLeft_reportsNothing_andAReentryStartsOver() async throws {
        repository.cardsResult = .failure(PrimerError.nolError(code: "500", message: "offline"))
        // Another method is paying by the time the lookup fails.
        repository.whileListingCards = { [checkoutScope] in checkoutScope?.startProcessing(payingWith: nil) }
        try await openNolPay()
        sut.updatePhoneNumber("+971501234567")

        sut.submit()

        _ = try await awaitValue(sut.state, matching: { [repository] in repository?.calls.last == "linkedCards" && !$0.isLoading })
        XCTAssertEqual(checkoutScope.navigationState, .processing)
        if case let .failure(error, _) = checkoutScope.currentState, case .nolError = error {
            XCTFail("A lookup the shopper left must not be reported")
        }
        sut.start()
        let restarted = try await awaitFirst(sut.state)
        XCTAssertEqual(restarted, PrimerNolPayState())
    }

    func test_selectCard_paysWithTheCardAndEndsInSuccess() async throws {
        _ = try await showCards()

        sut.selectCard(card)

        _ = try await awaitValue(sut.state, matching: { $0.step == .success })
        XCTAssertEqual(repository.calls.suffix(3), ["createPayment", "requestPayment", "completePayment"])
        XCTAssertEqual(repository.paidCards, [card])
        guard case let .success(result) = checkoutScope.currentState else {
            return XCTFail("Expected success, got \(checkoutScope.currentState)")
        }
        XCTAssertEqual(result.paymentId, "pay_nol")
    }

    func test_failedTap_reportsTheCreatedPayment_andSubmitPaysAgainWithTheSameCard() async throws {
        _ = try await showCards()
        repository.requestPaymentError = PrimerError.nolError(code: "1", message: "tap failed")

        sut.selectCard(card)

        _ = try await awaitValue(sut.state, matching: { if case .failure = $0.step { true } else { false } })
        guard case let .failure(error, checkoutData) = checkoutScope.currentState, case .nolError = error else {
            return XCTFail("Expected the tap error, got \(checkoutScope.currentState)")
        }
        XCTAssertEqual(checkoutData?.payment?.id, "pay_nol")
        XCTAssertTrue(checkoutScope.canRetryPayment)

        repository.requestPaymentError = nil
        sut.submit()

        _ = try await awaitValue(sut.state, matching: { $0.step == .success })
        XCTAssertEqual(repository.paidCards, [card, card])
    }

    func test_linkNewCard_scansThenLinksWithTheCodeAndListsTheCards() async throws {
        repository.cardsResult = .success([])
        let empty = try await showCards()
        XCTAssertTrue(empty.cards.isEmpty)

        sut.linkNewCard()
        _ = try await awaitValue(sut.state, matching: { $0.step == .otp })
        repository.cardsResult = .success([card])
        sut.updateOtpCode("123456")
        sut.submit()

        let state = try await awaitValue(sut.state, matching: { $0.step == .cards && !$0.cards.isEmpty })
        XCTAssertEqual(state.cards, [card])
        XCTAssertEqual(repository.linkedOtps.map(\.otp), ["123456"])
        XCTAssertEqual(repository.linkedOtps.map(\.linkToken), ["link-token"])
    }

    func test_submitOtp_withAnInvalidCode_showsTheErrorAndDoesNotLink() async throws {
        _ = try await showCards()
        sut.linkNewCard()
        _ = try await awaitValue(sut.state, matching: { $0.step == .otp })
        sut.updateOtpCode("12")

        sut.submit()

        let state = try await awaitValue(sut.state, matching: { $0.errorMessage != nil })
        XCTAssertEqual(state.errorMessage, CheckoutComponentsStrings.otpCodeInvalid)
        XCTAssertTrue(repository.linkedOtps.isEmpty)
    }

    func test_failedLinking_returnsToTheCardsWithTheError() async throws {
        _ = try await showCards()
        repository.startLinkingResult = .failure(PrimerError.nolError(code: "1", message: "scan cancelled"))

        sut.linkNewCard()

        let state = try await awaitValue(sut.state, matching: { $0.errorMessage != nil })
        XCTAssertEqual(state.step, .cards)
        XCTAssertEqual(state.errorMessage, CheckoutComponentsStrings.nolPayLinkFailed)
        if case let .failure(error, _) = checkoutScope.currentState, case .nolError = error {
            XCTFail("A failed link must not end the checkout")
        }
    }

    func test_cancel_stopsPolling() {
        sut.cancel()

        XCTAssertEqual(repository.cancelPollingCallCount, 1)
    }

    func test_checkoutDidClose_stopsPolling() {
        sut.checkoutDidClose()

        XCTAssertEqual(repository.cancelPollingCallCount, 1)
    }

    /// Puts Nol Pay on screen, as picking it does, once the checkout's own load can no longer move the navigation or replace an outcome.
    private func openNolPay() async throws {
        _ = try await awaitValue(checkoutScope.state, matching: { if case .initializing = $0 { false } else { true } })
        sut.start()
        checkoutScope.updateNavigationState(.paymentMethod(NolPayPaymentMethod.paymentMethodType))
    }

    private func showCards() async throws -> PrimerNolPayState {
        try await openNolPay()
        sut.updatePhoneNumber("+971501234567")
        sut.submit()
        return try await awaitValue(sut.state, matching: { $0.step == .cards })
    }
}

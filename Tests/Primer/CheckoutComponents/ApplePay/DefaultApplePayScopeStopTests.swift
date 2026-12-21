//
//  DefaultApplePayScopeStopTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import PassKit
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// A run that Back or a close stopped leaves the screen and the next payment alone.
@available(iOS 15.0, *)
@MainActor
final class DefaultApplePayScopeStopTests: XCTestCase {

    private var checkoutScope: DefaultCheckoutScope!
    private var presenter: MockApplePayPresentationManager!
    private var clientSessionActions: MockClientSessionActionsModule!
    private var sut: DefaultApplePayScope!

    override func setUp() async throws {
        try await super.setUp()
        checkoutScope = try await ContainerTestHelpers.createReadyCheckoutScope()
        checkoutScope.onBeforePaymentCreate = nil
        presenter = MockApplePayPresentationManager()
        clientSessionActions = MockClientSessionActionsModule()
        sut = DefaultApplePayScope(
            checkoutScope: checkoutScope,
            applePayPresentationManager: presenter,
            clientSessionActionsFactory: { [unowned self] in clientSessionActions },
            applePayRequestFactory: { _ in
                ApplePayRequest(
                    currency: Currency(code: "GBP", decimalDigits: 2),
                    merchantIdentifier: ApplePayTestData.Constants.merchantIdentifier,
                    countryCode: .gb,
                    items: []
                )
            }
        )
    }

    override func tearDown() async throws {
        sut = nil
        checkoutScope.onDismiss()
        checkoutScope = nil
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    // MARK: - A stopped run that fails later

    // A request that cannot be cancelled fails after Back, while the shopper pays with a card.
    func test_aStoppedRun_thatFailsLater_leavesTheNextPaymentAlone() async throws {
        let update = NetworkSelectionGate()
        clientSessionActions.onSelectPaymentMethod = { await update.wait() }
        sut.submit()
        try await waitForHeldSelections(1, on: update)
        sut.prepareForReentry()
        checkoutScope.startProcessing(payingWith: MockPaymentMethodScope())

        clientSessionActions.selectPaymentMethodError = TestError.unknown
        await update.release()
        await sut.paymentTask?.value

        XCTAssertEqual(checkoutScope.navigationState, .processing)
        if case .failure = checkoutScope.currentState { XCTFail("The stopped run failed the card payment") }
    }
}

//
//  BancontactCardFormScopeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// The Bancontact card pays through the card form, without a CVV and without the card's network surcharges.
@available(iOS 15.0, *)
@MainActor
final class BancontactCardFormScopeTests: XCTestCase {

    private let bancontact = PrimerPaymentMethodType.adyenBancontactCard.rawValue
    private var checkoutScope: DefaultCheckoutScope!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        SDKSessionHelper.setUp(
            withPaymentMethods: [Mocks.PaymentMethods.paymentCardPaymentMethod, Mocks.PaymentMethods.adyenBancontactCardPaymentMethod],
            paymentMethodOptions: [["type": "PAYMENT_CARD", "networks": [["type": "VISA", "surcharge": 100]]]]
        )
        await DIContainer.setContainer(try await ContainerTestHelpers.createTestContainer())
        checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
    }

    override func tearDown() async throws {
        checkoutScope = nil
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_cardFields_dropTheCvvAndKeepTheNameTheDashboardHides() throws {
        let configuration = MockConfigurationService.withDefaultConfiguration()
        let options = try JSONDecoder().decode(
            PrimerAPIConfiguration.CheckoutModule.CardInformationOptions.self,
            from: Data(#"{"cardHolderName":false}"#.utf8)
        )
        configuration.checkoutModules = [.init(type: "CARD_INFORMATION", requestUrlStr: nil, options: options)]

        let scope = makeScope(configurationService: configuration)

        XCTAssertEqual(scope.getFormConfiguration().cardFields, [.cardNumber, .expiryDate, .cardholderName])
    }

    func test_form_isValidWithoutACvv() {
        let scope = makeScope()

        fill(scope)

        XCTAssertTrue(scope.structuredState.isValid)
    }

    func test_detectedNetwork_showsNoCardNetworkSurcharge() {
        let card = makeScope(type: PrimerPaymentMethodType.paymentCard.rawValue)
        let scope = makeScope()

        card.autoSelectDetectedNetwork(CardNetwork.visa.rawValue)
        scope.autoSelectDetectedNetwork(CardNetwork.visa.rawValue)

        XCTAssertEqual(card.structuredState.surchargeAmountRaw, 100)
        XCTAssertNil(scope.structuredState.surchargeAmountRaw)
    }

    func test_payButton_showsTheMethodSurcharge() {
        checkoutScope.availablePaymentMethods = [InternalPaymentMethod(id: bancontact, type: bancontact, name: "Bancontact", surcharge: 50)]
        let scope = makeScope()

        scope.autoSelectDetectedNetwork(CardNetwork.visa.rawValue)

        XCTAssertEqual(scope.structuredState.surchargeAmountRaw, 50)
        XCTAssertNotNil(scope.structuredState.surchargeAmount)
    }

    func test_submit_sendsItsTypeToTheMerchantGateAndThePayment() async {
        var gateType: String?
        checkoutScope.onBeforePaymentCreate = { data, decide in
            gateType = data.paymentMethodType.type
            decide(.continuePaymentCreation())
        }
        let interactor = MockProcessCardPaymentInteractor()
        let scope = makeScope(processCardPaymentInteractor: interactor)
        fill(scope)

        await scope.performSubmit()

        XCTAssertEqual(gateType, bancontact)
        XCTAssertEqual(interactor.lastCardData?.paymentMethodType, bancontact)
        XCTAssertEqual(interactor.lastCardData?.surchargeNetwork, .visa)
    }

    private func makeScope(
        type: String? = nil,
        processCardPaymentInteractor: ProcessCardPaymentInteractor = MockProcessCardPaymentInteractor(),
        configurationService: ConfigurationService = MockConfigurationService.withDefaultConfiguration()
    ) -> DefaultCardFormScope {
        DefaultCardFormScope(
            checkoutScope: checkoutScope,
            paymentMethodType: type ?? bancontact,
            processCardPaymentInteractor: processCardPaymentInteractor,
            configurationService: configurationService
        )
    }

    private func fill(_ scope: DefaultCardFormScope) {
        scope.updateCardNumber(TestData.CardNumbers.validVisa)
        scope.autoSelectDetectedNetwork(CardNetwork.visa.rawValue)
        scope.updateExpiryDate("12/30")
        scope.updateCardholderName("John Doe")
        scope.updateValidationState(cardNumber: true, cvv: false, expiry: true, cardholderName: true)
    }
}

//
//  ApplePayLegacyShippingWritesTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Contacts
import PassKit
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// Without Express Checkout handlers the sheet writes each shipping change to the client session, so the
/// SHIPPING and tax modules price the sheet as the shopper edits it.
@available(iOS 15.0, *)
@MainActor
final class ApplePayLegacyShippingWritesTests: XCTestCase {

    private typealias Options = Response.Body.Configuration.CheckoutModule.ShippingMethodOptions

    private let clientSessionActions = MockClientSessionActionsModule()

    override func tearDown() {
        SDKSessionHelper.tearDown()
        DependencyContainer.register(PrimerSettings() as PrimerSettingsProtocol)
        super.tearDown()
    }

    func test_addressChange_writesTheRedactedAddress() async {
        _ = await makeCoordinator(.legacy).paymentAuthorizationController(
            PKPaymentAuthorizationController(),
            didSelectShippingContact: .applePayTest(givenName: nil, countryCode: "gb")
        )

        XCTAssertEqual(dispatchedTypes(), [[.setShippingAddress]])
        let address = clientSessionActions.lastDispatchActionsCall?.first?.address(for: "shippingAddress")
        XCTAssertEqual(address?["city"], "Amsterdam")
        XCTAssertEqual(address?["countryCode"], "GB")
    }

    func test_addressChange_showsTheTotalAndOptionsTheSessionHoldsAfterTheWrite() async throws {
        SDKSessionHelper.setUp(order: order(amount: 1000), checkoutModules: [shippingModule(["standard"], selected: "standard")])
        let opening = try ApplePayRequestBuilder.orderItems(mode: .legacy).map(\.applePayItem.amount)
        // The backend re-runs the SHIPPING module for the new address.
        clientSessionActions.onDispatchActions = { [self] _ in
            PrimerAPIConfigurationModule.apiConfiguration?.clientSession = session(amount: 1500)
            PrimerAPIConfigurationModule.apiConfiguration?.checkoutModules = [shippingModule(["standard", "express"], selected: "express")]
        }

        let update = await makeCoordinator(.legacy).paymentAuthorizationController(
            PKPaymentAuthorizationController(),
            didSelectShippingContact: .applePayTest()
        )

        let current = try ApplePayRequestBuilder.orderItems(mode: .legacy).map(\.applePayItem.amount)
        XCTAssertNotEqual(current, opening)
        XCTAssertEqual(update.paymentSummaryItems.map(\.amount), current)
        // Apple shows the first option of a resent list as selected.
        XCTAssertEqual(update.shippingMethods.map(\.identifier), ["express", "standard"])
        XCTAssertTrue(update.errors.isEmpty)
    }

    func test_addressChange_failedWrite_showsTheErrorInTheSheet() async {
        clientSessionActions.dispatchActionsError = TestError.networkFailure

        let update = await makeCoordinator(.legacy).paymentAuthorizationController(
            PKPaymentAuthorizationController(),
            didSelectShippingContact: .applePayTest()
        )

        XCTAssertEqual(clientSessionActions.dispatchActionsCalls.count, 1)
        XCTAssertEqual(update.errors.count, 1)
    }

    func test_addressChange_requiredShippingMethod_emptyReread_showsTheUnserviceableAddressError() async {
        requireShippingMethod(true)
        SDKSessionHelper.setUp(order: order(amount: 1000), checkoutModules: [shippingModule([], selected: "")])

        let update = await makeCoordinator(.legacy).paymentAuthorizationController(
            PKPaymentAuthorizationController(),
            didSelectShippingContact: .applePayTest()
        )

        XCTAssertEqual((update.errors.first as? NSError)?.code, PKPaymentError.shippingAddressUnserviceableError.rawValue)
        XCTAssertTrue(update.shippingMethods.isEmpty)
    }

    func test_addressChange_requiredShippingMethod_withoutTheModule_showsTheUnserviceableAddressError() async {
        requireShippingMethod(true)

        let update = await makeCoordinator(.legacy).paymentAuthorizationController(
            PKPaymentAuthorizationController(),
            didSelectShippingContact: .applePayTest()
        )

        XCTAssertEqual((update.errors.first as? NSError)?.code, PKPaymentError.shippingAddressUnserviceableError.rawValue)
    }

    func test_addressChange_requiredShippingMethod_withOptions_showsNoError() async {
        requireShippingMethod(true)
        SDKSessionHelper.setUp(order: order(amount: 1000), checkoutModules: [shippingModule(["standard"], selected: "standard")])

        let update = await makeCoordinator(.legacy).paymentAuthorizationController(
            PKPaymentAuthorizationController(),
            didSelectShippingContact: .applePayTest()
        )

        XCTAssertTrue(update.errors.isEmpty)
        XCTAssertEqual(update.shippingMethods.map(\.identifier), ["standard"])
    }

    func test_addressChange_optionalShippingMethod_emptyReread_showsNoError() async {
        SDKSessionHelper.setUp(order: order(amount: 1000), checkoutModules: [shippingModule([], selected: "")])

        let update = await makeCoordinator(.legacy).paymentAuthorizationController(
            PKPaymentAuthorizationController(),
            didSelectShippingContact: .applePayTest()
        )

        XCTAssertTrue(update.errors.isEmpty)
    }

    func test_addressChange_withoutAPostalAddress_writesNothing() async {
        _ = await makeCoordinator(.legacy).paymentAuthorizationController(
            PKPaymentAuthorizationController(),
            didSelectShippingContact: .applePayTest(hasPostalAddress: false)
        )

        XCTAssertTrue(clientSessionActions.dispatchActionsCalls.isEmpty)
    }

    func test_addressChange_sendsTheEmptyFieldsAppleDoesNotRedact() async {
        let postalAddress = CNMutablePostalAddress()
        postalAddress.isoCountryCode = "GB"
        let contact = PKContact()
        contact.postalAddress = postalAddress

        _ = await makeCoordinator(.legacy).paymentAuthorizationController(
            PKPaymentAuthorizationController(),
            didSelectShippingContact: contact
        )

        XCTAssertEqual(
            clientSessionActions.lastDispatchActionsCall?.first?.address(for: "shippingAddress"),
            ["city": "", "state": "", "postalCode": "", "countryCode": "GB"]
        )
    }

    func test_optionChange_selectsTheOptionOnTheSession() async {
        let update = await makeCoordinator(.legacy).paymentAuthorizationController(
            PKPaymentAuthorizationController(),
            didSelectShippingMethod: shippingMethod("express")
        )

        XCTAssertEqual(dispatchedTypes(), [[.selectShippingMethod]])
        XCTAssertEqual(clientSessionActions.lastDispatchActionsCall?.first?.params?["shipping_method_id"] as? String, "express")
        XCTAssertEqual(update.status, .success)
    }

    func test_optionChange_failedWrite_resendsTheOptionsWithTheHeldOneFirst() async {
        SDKSessionHelper.setUp(order: order(amount: 1000), checkoutModules: [shippingModule(["standard", "express"], selected: "standard")])
        clientSessionActions.dispatchActionsError = TestError.networkFailure

        let update = await makeCoordinator(.legacy).paymentAuthorizationController(
            PKPaymentAuthorizationController(),
            didSelectShippingMethod: shippingMethod("express")
        )

        // A failure status would make Apple close the sheet.
        XCTAssertEqual(update.status, .success)
        XCTAssertEqual(update.shippingMethods.map(\.identifier), ["standard", "express"])
    }

    func test_expressCheckoutModes_writeNothing() async {
        for mode in [ApplePayShippingSession.Mode.callbacks, .addressOnly] {
            let coordinator = makeCoordinator(mode)
            _ = await coordinator.paymentAuthorizationController(PKPaymentAuthorizationController(), didSelectShippingContact: .applePayTest())
            _ = await coordinator.paymentAuthorizationController(PKPaymentAuthorizationController(), didSelectShippingMethod: shippingMethod("express"))
        }

        XCTAssertTrue(clientSessionActions.dispatchActionsCalls.isEmpty)
    }

    // MARK: - Helpers

    private func makeCoordinator(_ mode: ApplePayShippingSession.Mode) -> ApplePayAuthorizationCoordinator {
        let coordinator = ApplePayAuthorizationCoordinator(shippingSession: ApplePayShippingSession(
            mode: mode,
            addressChangeProvider: { { _ in [] } },
            optionChangeProvider: { { _ in } },
            refreshConfiguration: {},
            currentShipping: { nil },
            report: { _ in }
        ))
        coordinator.clientSessionActions = clientSessionActions
        return coordinator
    }

    private func requireShippingMethod(_ required: Bool) {
        let options = PrimerApplePayOptions(
            merchantIdentifier: "merchant_id",
            merchantName: "merchant_name",
            shippingOptions: .init(requireShippingMethod: required)
        )
        DependencyContainer.register(
            PrimerSettings(paymentMethodOptions: PrimerPaymentMethodOptions(applePayOptions: options)) as PrimerSettingsProtocol
        )
    }

    private func dispatchedTypes() -> [[ClientSession.Action.ActionType]] {
        clientSessionActions.dispatchActionsCalls.map { $0.map(\.type) }
    }

    private func shippingMethod(_ identifier: String) -> PKShippingMethod {
        let method = PKShippingMethod(label: identifier, amount: 1)
        method.identifier = identifier
        return method
    }

    private func shippingModule(_ ids: [String], selected: String) -> PrimerAPIConfiguration.CheckoutModule {
        PrimerAPIConfiguration.CheckoutModule(
            type: "SHIPPING",
            requestUrlStr: nil,
            options: Options(
                shippingMethods: ids.map { Options.ShippingMethod(name: $0, description: $0, amount: 500, id: $0) },
                selectedShippingMethod: selected
            )
        )
    }

    private func order(amount: Int) -> ClientSession.Order {
        ClientSession.Order(
            id: "order_id",
            merchantAmount: amount,
            totalOrderAmount: amount,
            totalTaxAmount: nil,
            countryCode: .gb,
            currencyCode: Currency(code: "GBP", decimalDigits: 2),
            fees: nil,
            lineItems: nil,
            shippingMethod: nil
        )
    }

    private func session(amount: Int) -> ClientSession.APIResponse {
        ClientSession.APIResponse(clientSessionId: "client_session_id", paymentMethod: nil, order: order(amount: amount), customer: nil, testId: nil)
    }
}

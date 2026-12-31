//
//  DefaultApplePayScopeContactTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import PassKit
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// The contact the shopper authorizes in the Apple Pay sheet reaches the client session before tokenization.
@available(iOS 15.0, *)
@MainActor
final class DefaultApplePayScopeContactTests: XCTestCase {

    private let presenter = MockApplePayPresentationManager()
    private let clientSessionActions = MockClientSessionActionsModule()
    private let interactor = RecordingApplePayInteractor()
    private var checkoutScope: DefaultCheckoutScope!
    private var sut: DefaultApplePayScope!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
    }

    override func tearDown() async throws {
        sut?.paymentTask?.cancel()
        await sut?.paymentTask?.value
        sut = nil
        checkoutScope = nil
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_performPayment_afterAuthorization_sendsTheSheetContactBeforeTokenizing() async throws {
        try await makeScope(customer: ClientSession.Customer(id: "customer_id"))
        var dispatchesAtTokenize: Int?
        interactor.onExecute = { [clientSessionActions] in dispatchesAtTokenize = clientSessionActions.dispatchActionsCalls.count }
        shopperAuthorizes(fullContactPayment())

        sut.submit()
        try await XCTUnwrap(sut.paymentTask).value

        XCTAssertEqual(dispatchedTypes(), [[.setBillingAddress, .setShippingAddress, .setMobileNumber, .setCustomerEmailAddress]])
        let actions = try XCTUnwrap(clientSessionActions.lastDispatchActionsCall)
        guard actions.count == 4 else { return }
        XCTAssertEqual(actions[0].address(for: "billingAddress")?["addressLine1"], "1 Bill Street")
        XCTAssertEqual(actions[1].address(for: "shippingAddress")?["countryCode"], "NL")
        XCTAssertEqual(actions[3].params?["emailAddress"] as? String, "ada@example.com")
        XCTAssertEqual(dispatchesAtTokenize, 1)
        XCTAssertEqual(interactor.executeCount, 1)
    }

    func test_performPayment_sessionWithoutACustomer_sendsTheShippingAddressAloneFirst() async throws {
        try await makeScope(customer: nil)
        var dispatchesAtTokenize: Int?
        interactor.onExecute = { [clientSessionActions] in dispatchesAtTokenize = clientSessionActions.dispatchActionsCalls.count }
        shopperAuthorizes(fullContactPayment())

        sut.submit()
        try await XCTUnwrap(sut.paymentTask).value

        XCTAssertEqual(dispatchedTypes(), [[.setShippingAddress], [.setBillingAddress, .setMobileNumber, .setCustomerEmailAddress]])
        XCTAssertEqual(dispatchesAtTokenize, 2)
    }

    func test_performPayment_withoutAContact_sendsNoContactAction() async throws {
        try await makeScope(customer: nil)
        shopperAuthorizes(ContactPKPayment(billing: nil, shipping: nil))

        sut.submit()
        try await XCTUnwrap(sut.paymentTask).value

        XCTAssertTrue(clientSessionActions.dispatchActionsCalls.isEmpty)
        XCTAssertEqual(interactor.executeCount, 1)
    }

    func test_performPayment_whenTheContactWriteFails_failsBeforeTokenizing() async throws {
        try await makeScope(customer: ClientSession.Customer(id: "customer_id"))
        clientSessionActions.dispatchActionsError = TestError.networkFailure
        shopperAuthorizes(fullContactPayment())

        sut.submit()
        try await XCTUnwrap(sut.paymentTask).value

        XCTAssertEqual(clientSessionActions.dispatchActionsCalls.count, 1)
        XCTAssertEqual(interactor.executeCount, 0)
        XCTAssertFalse(sut.structuredState.isLoading)
        guard case .failure = checkoutScope.currentState else {
            return XCTFail("Expected a failure, got \(checkoutScope.currentState)")
        }
    }

    /// Without shipping handlers the coordinator writes the redacted address while the sheet is open.
    func test_addressEditInTheSheet_legacyMode_writesTheAddressBeforeAuthorization() async throws {
        try await makeScope(customer: ClientSession.Customer(id: "customer_id"))
        shopperAuthorizes(ContactPKPayment(billing: nil, shipping: nil), afterSelecting: .applePayTest(givenName: nil, countryCode: "GB"))

        sut.submit()
        try await XCTUnwrap(sut.paymentTask).value

        XCTAssertEqual(dispatchedTypes(), [[.setShippingAddress]])
        XCTAssertEqual(clientSessionActions.lastDispatchActionsCall?.first?.address(for: "shippingAddress")?["countryCode"], "GB")
    }

    /// The backend keeps a field that is left out, so only Apple's redacted name and street are left out.
    func test_cancelledSheet_legacyMode_leavesOutOnlyTheRedactedEmptyFields() async throws {
        try await makeScope(customer: ClientSession.Customer(id: "customer_id"))
        shopperCancels(afterSelecting: .applePayTest(givenName: "", familyName: "", street: "", state: ""))

        sut.submit()
        try await XCTUnwrap(sut.paymentTask).value

        XCTAssertEqual(dispatchedTypes(), [[.setShippingAddress]])
        XCTAssertEqual(
            clientSessionActions.lastDispatchActionsCall?.first?.address(for: "shippingAddress"),
            ["city": "Amsterdam", "state": "", "postalCode": "1011 AB", "countryCode": "NL"]
        )
        XCTAssertEqual(interactor.executeCount, 0)
    }

    /// The request split reads this: `customer: {}` comes back for a session created with an empty customer.
    func test_sessionCustomer_isPresentForAnEmptyObjectAndAbsentWithoutTheKey() throws {
        let decode = { (json: String) in try JSONDecoder().decode(ClientSession.APIResponse.self, from: Data(json.utf8)) }

        XCTAssertNotNil(try decode(#"{"clientSessionId":"id","customer":{}}"#).customer)
        XCTAssertNil(try decode(#"{"clientSessionId":"id"}"#).customer)
    }

    // MARK: - Helpers

    private func dispatchedTypes() -> [[ClientSession.Action.ActionType]] {
        clientSessionActions.dispatchActionsCalls.map { $0.map(\.type) }
    }

    private func fullContactPayment() -> PKPayment {
        ContactPKPayment(
            billing: .applePayTest(givenName: "Bill", street: "1 Bill Street"),
            shipping: .applePayTest(givenName: "Ship", phone: "+31612345678", email: "ada@example.com")
        )
    }

    /// The sheet answers on the main actor after it is presented, as PassKit does.
    private func shopperAuthorizes(_ payment: PKPayment, afterSelecting shippingContact: PKContact? = nil) {
        presenter.onPresent = { _, delegate in
            Task { @MainActor in
                let sheet = DismissingSheet()
                // Through the concrete type: the optional async requirement crashes SILGen when called on the protocol.
                if let shippingContact, let coordinator = delegate as? ApplePayAuthorizationCoordinator {
                    _ = await coordinator.paymentAuthorizationController(sheet, didSelectShippingContact: shippingContact)
                }
                delegate.paymentAuthorizationController?(sheet, didAuthorizePayment: payment, handler: { _ in })
            }
            return .success(())
        }
    }

    private func shopperCancels(afterSelecting shippingContact: PKContact) {
        presenter.onPresent = { _, delegate in
            Task { @MainActor in
                let sheet = DismissingSheet()
                if let coordinator = delegate as? ApplePayAuthorizationCoordinator {
                    _ = await coordinator.paymentAuthorizationController(sheet, didSelectShippingContact: shippingContact)
                }
                delegate.paymentAuthorizationControllerDidFinish(sheet)
            }
            return .success(())
        }
    }

    private func makeScope(customer: ClientSession.Customer?) async throws {
        SDKSessionHelper.setUp(withPaymentMethods: [ApplePayTestData.applePayPaymentMethod], customer: customer)
        let container = try await ContainerTestHelpers.createTestContainer(apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration)
        _ = try await container.register(ProcessApplePayPaymentInteractor.self)
            .asSingleton()
            .with { [interactor] _ in interactor }
        await DIContainer.setContainer(container)

        checkoutScope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        for _ in 0 ..< 200 {
            if case .initializing = checkoutScope.currentState {} else { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        sut = DefaultApplePayScope(
            checkoutScope: checkoutScope,
            applePayPresentationManager: presenter,
            clientSessionActionsFactory: { [clientSessionActions] in clientSessionActions },
            applePayRequestFactory: { _ in
                ApplePayRequest(
                    currency: Currency(code: "EUR", decimalDigits: 2),
                    merchantIdentifier: ApplePayTestData.Constants.merchantIdentifier,
                    countryCode: .nl,
                    items: []
                )
            }
        )
    }
}

@available(iOS 15.0, *)
private final class ContactPKPayment: PKPayment {

    private let billing: PKContact?
    private let shipping: PKContact?
    private let mockToken = SharedMockPKPaymentToken()

    init(billing: PKContact?, shipping: PKContact?) {
        self.billing = billing
        self.shipping = shipping
        super.init()
    }

    override var token: PKPaymentToken { mockToken }
    override var billingContact: PKContact? { billing }
    override var shippingContact: PKContact? { shipping }
}

@available(iOS 15.0, *)
private final class RecordingApplePayInteractor: ProcessApplePayPaymentInteractor {

    var onExecute: () -> Void = {}
    private(set) var executeCount = 0

    func execute(payment: PKPayment) async throws -> PaymentResult {
        executeCount += 1
        onExecute()
        return PaymentResult(paymentId: ApplePayTestData.Constants.paymentId, status: .success)
    }
}

/// Calls back at once, because the coordinator resumes only inside the dismiss completion.
@available(iOS 15.0, *)
private final class DismissingSheet: PKPaymentAuthorizationController {

    override func dismiss(completion: (() -> Void)? = nil) {
        completion?()
    }
}

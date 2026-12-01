//
//  RetailOutletsRepositoryImplTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class RetailOutletsRepositoryImplTests: XCTestCase {

    private let retailOutlets = "XENDIT_RETAIL_OUTLETS"
    private var factory: MockRawDataManagerFactory!
    private var clientSessionActions: MockClientSessionActionsModule!
    private var sut: RetailOutletsRepositoryImpl!

    override func setUp() {
        super.setUp()
        SDKSessionHelper.setUp(withPaymentMethods: [Mocks.PaymentMethods.xenditPaymentMethod])
        factory = MockRawDataManagerFactory()
        clientSessionActions = MockClientSessionActionsModule()
        sut = RetailOutletsRepositoryImpl(rawDataManagerFactory: factory, clientSessionActionsFactory: { [clientSessionActions] in clientSessionActions! })
    }

    override func tearDown() {
        sut = nil
        factory = nil
        clientSessionActions = nil
        PrimerHeadlessUniversalCheckout.current.delegate = nil
        SDKSessionHelper.tearDown()
        super.tearDown()
    }

    func test_fetchOutlets_configuresARetailManagerAndMapsTheList() async throws {
        let manager = MockRawDataManager()
        manager.initializationData = Self.outletList
        factory.mockRawDataManager = manager

        let outlets = try await sut.fetchOutlets()

        XCTAssertEqual(outlets, [
            RetailOutlet(id: "ALFAMART", name: "Alfamart", iconUrl: URL(string: "https://example.com/alfamart.png"), isDisabled: false),
            RetailOutlet(id: "INDOMARET", name: "Indomaret", iconUrl: nil, isDisabled: true)
        ])
        XCTAssertEqual(factory.createCalls.map(\.paymentMethodType), [retailOutlets])
        XCTAssertEqual(manager.configureCallCount, 1)
    }

    func test_fetchOutlets_configureError_throws() async {
        let manager = MockRawDataManager()
        manager.configureError = PrimerError.unknown(message: "offline")
        factory.mockRawDataManager = manager

        do {
            _ = try await sut.fetchOutlets()
            XCTFail("Expected the configure error")
        } catch {}
    }

    func test_pay_selectsTheMethodThenSubmitsTheOutletAndReportsTheVoucher() async throws {
        let manager = MockRawDataManager()
        manager.initializationData = Self.outletList
        factory.mockRawDataManager = manager
        _ = try await sut.fetchOutlets()
        var selectCallsAtSubmit: [(type: String, network: String?)] = []
        manager.onSubmit = { [clientSessionActions] in
            selectCallsAtSubmit = clientSessionActions!.selectPaymentMethodCalls
            PrimerHeadlessUniversalCheckout.current.delegate?.primerHeadlessUniversalCheckoutDidCompleteCheckoutWithData(Self.voucherCheckoutData)
        }

        let result = try await sut.pay(outletId: "ALFAMART")

        XCTAssertEqual(selectCallsAtSubmit.map(\.type), [retailOutlets])
        XCTAssertNil(selectCallsAtSubmit.first?.network)
        XCTAssertEqual((manager.rawData as? PrimerRetailerData)?.id, "ALFAMART")
        XCTAssertEqual(result.status, .pending)
        XCTAssertEqual((result.additionalInfo as? XenditCheckoutVoucherAdditionalInfo)?.couponCode, "ABC123")
        XCTAssertEqual(result.paymentMethodType, retailOutlets)
        // The list's own manager pays, as the voucher names the outlet from that list.
        XCTAssertEqual(factory.createCallCount, 1)
        XCTAssertEqual(manager.submitCallCount, 1)
    }

    func test_pay_again_usesAFreshManagerThatFetchesTheListAgain() async throws {
        var managers: [MockRawDataManager] = []
        factory.createMockHandler = { _, _ in
            let manager = MockRawDataManager()
            manager.initializationData = Self.outletList
            manager.onSubmit = {
                PrimerHeadlessUniversalCheckout.current.delegate?.primerHeadlessUniversalCheckoutDidFail?(
                    withError: PrimerError.unknown(message: "declined"),
                    checkoutData: nil
                )
            }
            managers.append(manager)
            return manager
        }
        _ = try await sut.fetchOutlets()
        _ = try? await sut.pay(outletId: "ALFAMART")

        _ = try? await sut.pay(outletId: "ALFAMART")

        XCTAssertEqual(managers.count, 2)
        XCTAssertEqual(managers.map(\.submitCallCount), [1, 1])
        XCTAssertEqual(managers.map(\.configureCallCount), [1, 1])
    }

    func test_pay_selectFailure_doesNotSubmit() async throws {
        let manager = MockRawDataManager()
        factory.mockRawDataManager = manager
        _ = try await sut.fetchOutlets()
        clientSessionActions.selectPaymentMethodError = PrimerError.unknown(message: "select failed")

        do {
            _ = try await sut.pay(outletId: "ALFAMART")
            XCTFail("Expected the select error")
        } catch {}

        XCTAssertEqual(manager.submitCallCount, 0)
    }

    // MARK: - Shared core

    func test_defaultFactory_retailManagerSkipsTheCoreSelect() throws {
        let manager = try XCTUnwrap(
            DefaultRawDataManagerFactory().createRawDataManager(paymentMethodType: retailOutlets, delegate: nil) as? RawDataManager
        )

        XCTAssertFalse(manager.selectsPaymentMethodBeforeTokenizing)
    }

    /// Runs the shipped retail path end to end: outlet list, tokenization, the voucher action and the completion.
    func test_pay_throughTheRealRawDataManager_endsPendingWithTheVoucher() async throws {
        let manager = try XCTUnwrap(
            DefaultRawDataManagerFactory().createRawDataManager(paymentMethodType: retailOutlets, delegate: nil) as? RawDataManager
        )
        let xendit = MockXenditAPIClient()
        xendit.onListRetailOutlets = { _, _ in Self.outletList }
        manager.apiClient = xendit
        let tokenization = MockTokenizationService()
        var tokenizedOutlet: String?
        tokenization.onTokenize = { body in
            tokenizedOutlet = ((body.paymentInstrument as? OffSessionPaymentInstrument)?.sessionInfo as? RetailOutletTokenizationSessionRequestParameters)?
                .retailOutlet
            return .success(Self.tokenData)
        }
        manager.tokenizationService = tokenization
        let payments = MockCreateResumePaymentService()
        let voucherPayment = try Self.voucherPayment()
        payments.onCreatePayment = { _ in voucherPayment }
        manager.createResumePaymentService = payments
        sut = RetailOutletsRepositoryImpl(
            rawDataManagerFactory: SingleManagerFactory(manager: manager),
            clientSessionActionsFactory: { [clientSessionActions] in clientSessionActions! }
        )

        let outlets = try await sut.fetchOutlets()
        let result = try await sut.pay(outletId: outlets[0].id)

        XCTAssertEqual(tokenizedOutlet, "ALFAMART")
        XCTAssertEqual(result.paymentId, "pay_1")
        XCTAssertEqual(result.status, .pending)
        let voucher = try XCTUnwrap(result.additionalInfo as? XenditCheckoutVoucherAdditionalInfo)
        XCTAssertEqual(voucher.couponCode, "REF-123")
        XCTAssertEqual(voucher.retailerName, "Alfamart")
        XCTAssertFalse(voucher.expiresAt.isEmpty)
    }

    // MARK: - Fixtures

    private static let outletList = RetailOutletsList(result: [
        RetailOutletsRetail(id: "ALFAMART", name: "Alfamart", iconUrl: URL(string: "https://example.com/alfamart.png"), disabled: false),
        RetailOutletsRetail(id: "INDOMARET", name: "Indomaret", iconUrl: nil, disabled: true)
    ])

    private static let voucherCheckoutData = PrimerCheckoutData(
        payment: PrimerCheckoutDataPayment(id: "pay_1", orderId: nil, paymentFailureReason: nil, status: "PENDING"),
        additionalInfo: XenditCheckoutVoucherAdditionalInfo(expiresAt: "Jan 1, 2050", couponCode: "ABC123", retailerName: "Alfamart")
    )

    private static let tokenData = Response.Body.Tokenization(
        analyticsId: "analytics_id",
        id: "token_id",
        isVaulted: false,
        isAlreadyVaulted: false,
        paymentInstrumentType: .offSession,
        paymentMethodType: "XENDIT_RETAIL_OUTLETS",
        paymentInstrumentData: nil,
        threeDSecureAuthentication: nil,
        token: "token",
        tokenType: .singleUse,
        vaultData: nil
    )

    private static func voucherPayment() throws -> Response.Body.Payment {
        let voucherToken = try JWTFactory().create(payload: [
            "exp": 2000000000,
            "accessToken": "00000000-0000-0000-0000-000000000000",
            "configurationUrl": "https://api.sandbox.primer.io/client-sdk/configuration",
            "coreUrl": "https://api.sandbox.primer.io",
            "pciUrl": "https://sdk.api.sandbox.primer.io",
            "env": "SANDBOX",
            "intent": "PAYMENT_METHOD_VOUCHER",
            "expiresAt": "2050-01-01T10:00:00",
            "entity": "entity",
            "reference": "REF-123"
        ])
        return Response.Body.Payment(
            id: "pay_1",
            requiredAction: .init(clientToken: voucherToken, name: .paymentMethodVoucher, description: nil),
            status: .pending
        )
    }
}

@available(iOS 15.0, *)
private final class SingleManagerFactory: RawDataManagerFactoryProtocol {
    let manager: RawDataManagerProtocol

    init(manager: RawDataManagerProtocol) {
        self.manager = manager
    }

    func createRawDataManager(
        paymentMethodType: String,
        delegate: PrimerHeadlessUniversalCheckoutRawDataManagerDelegate?
    ) throws -> RawDataManagerProtocol {
        manager.delegate = delegate
        return manager
    }
}

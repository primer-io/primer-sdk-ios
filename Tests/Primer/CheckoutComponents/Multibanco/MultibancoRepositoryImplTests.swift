//
//  MultibancoRepositoryImplTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
final class MultibancoRepositoryImplTests: XCTestCase {

    private var tokenization: MockTokenizationService!
    private var payments: MockCreateResumePaymentService!
    private var clientSessionActions: MockClientSessionActionsModule!
    private var configuration: MockPrimerAPIConfigurationModule!
    private var sut: MultibancoRepositoryImpl!

    override func setUp() {
        super.setUp()
        SDKSessionHelper.setUp(withPaymentMethods: [Mocks.PaymentMethods.multibancoPaymentMethod])
        tokenization = MockTokenizationService()
        tokenization.onTokenize = { _ in .success(Self.tokenData) }
        payments = MockCreateResumePaymentService()
        clientSessionActions = MockClientSessionActionsModule()
        configuration = MockPrimerAPIConfigurationModule()
        configuration.mockedNetworkDelay = 0
        sut = MultibancoRepositoryImpl(
            tokenizationService: tokenization,
            createPaymentService: payments,
            apiConfigurationModule: configuration,
            clientSessionActionsFactory: { [clientSessionActions] in clientSessionActions! }
        )
    }

    override func tearDown() {
        sut = nil
        tokenization = nil
        payments = nil
        clientSessionActions = nil
        configuration = nil
        SDKSessionHelper.tearDown()
        super.tearDown()
    }

    func test_pay_selectsTokenizesAndCreatesThePaymentWithTheSessionMethod() async throws {
        var tokenizedBody: Request.Body.Tokenization?
        tokenization.onTokenize = { body in
            tokenizedBody = body
            return .success(Self.tokenData)
        }
        var createdWithToken: String?
        let payment = try Self.voucherPayment()
        payments.onCreatePayment = { request in
            createdWithToken = request.paymentMethodToken
            return payment
        }

        _ = try await sut.pay()

        XCTAssertEqual(clientSessionActions.selectPaymentMethodCalls.map(\.type), ["ADYEN_MULTIBANCO"])
        let instrument = try XCTUnwrap(tokenizedBody?.paymentInstrument as? OffSessionPaymentInstrument)
        XCTAssertEqual(instrument.paymentMethodConfigId, "mock_multibanco_method_id")
        XCTAssertEqual(instrument.paymentMethodType, "ADYEN_MULTIBANCO")
        XCTAssertTrue(instrument.sessionInfo is WebRedirectSessionInfo)
        XCTAssertEqual(createdWithToken, "token")
    }

    func test_pay_voucherAction_endsPendingWithTheVoucherFromTheToken() async throws {
        let payment = try Self.voucherPayment()
        payments.onCreatePayment = { _ in payment }

        let result = try await sut.pay().voucherResult()

        XCTAssertEqual(result.paymentId, "pay_1")
        XCTAssertEqual(result.status, .pending)
        XCTAssertEqual(result.token, "token")
        XCTAssertEqual(result.amount, 1000)
        XCTAssertEqual(result.currencyCode, "EUR")
        XCTAssertEqual(result.paymentMethodType, "ADYEN_MULTIBANCO")
        let voucher = try XCTUnwrap(result.additionalInfo as? MultibancoCheckoutAdditionalInfo)
        XCTAssertEqual(voucher.entity, "12345")
        XCTAssertEqual(voucher.reference, "123 456 789")
        let deadline = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2050, month: 1, day: 1, hour: 10)))
        XCTAssertEqual(voucher.expiresAt, DateFormatter().withExpirationDisplayDateFormat().string(from: deadline))
    }

    func test_pay_tokenWithoutVoucherFields_keepsThemNil() async throws {
        let payment = try Self.voucherPayment(expiresAt: nil, entity: nil, reference: nil)
        payments.onCreatePayment = { _ in payment }

        let result = try await sut.pay().voucherResult()

        let voucher = try XCTUnwrap(result.additionalInfo as? MultibancoCheckoutAdditionalInfo)
        XCTAssertNil(voucher.expiresAt)
        XCTAssertNil(voucher.entity)
        XCTAssertNil(voucher.reference)
    }

    func test_pay_withoutARequiredAction_completesWithThePaymentId() async throws {
        payments.onCreatePayment = { _ in Response.Body.Payment(id: "pay_1", amount: 1000, currencyCode: "EUR", status: .success) }

        let result = try await sut.pay().completedResult()

        XCTAssertEqual(result.paymentId, "pay_1")
        XCTAssertEqual(result.status, .success)
        XCTAssertEqual(result.amount, 1000)
        XCTAssertEqual(result.currencyCode, "EUR")
        XCTAssertEqual(result.paymentMethodType, "ADYEN_MULTIBANCO")
        XCTAssertNil(result.additionalInfo)
    }

    func test_pay_withoutARequiredAction_keepsTheStatusOfADeclinedPayment() async throws {
        payments.onCreatePayment = { _ in Response.Body.Payment(id: "pay_1", status: .failed) }

        let result = try await sut.pay().completedResult()

        XCTAssertEqual(result.paymentId, "pay_1")
        XCTAssertEqual(result.status, .failed)
    }

    func test_pay_withAnotherRequiredAction_failsWithTheCreatedPayment() async throws {
        let payment = try Self.voucherPayment(intent: "ADYEN_MULTIBANCO_REDIRECTION")
        payments.onCreatePayment = { _ in payment }

        do {
            _ = try await sut.pay()
            XCTFail("Expected a payment failure")
        } catch let failure as PaymentFailure {
            guard case let .invalidValue(key, _, _, _) = failure.error else { return XCTFail("Unexpected error \(failure.error)") }
            XCTAssertEqual(key, "decodedJWTToken.intent")
            XCTAssertEqual(failure.checkoutData?.payment?.id, "pay_1")
            XCTAssertEqual(failure.checkoutData?.payment?.status, "PENDING")
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func test_pay_storingTheVoucherTokenFails_failsWithTheCreatedPayment() async throws {
        let payment = try Self.voucherPayment()
        payments.onCreatePayment = { _ in payment }
        configuration.storeRequiredActionClientTokenError = PrimerError.invalidClientToken()

        do {
            _ = try await sut.pay()
            XCTFail("Expected a payment failure")
        } catch let failure as PaymentFailure {
            guard case .invalidClientToken = failure.error else { return XCTFail("Unexpected error \(failure.error)") }
            XCTAssertEqual(failure.checkoutData?.payment?.id, "pay_1")
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func test_pay_methodNotInTheSession_throwsBeforeTokenizing() async {
        SDKSessionHelper.setUp(withPaymentMethods: [Mocks.PaymentMethods.paymentCardPaymentMethod])
        var tokenizeCallCount = 0
        tokenization.onTokenize = { _ in
            tokenizeCallCount += 1
            return .success(Self.tokenData)
        }

        await assertThrowsInvalidValue(key: "configuration.id")
        XCTAssertEqual(tokenizeCallCount, 0)
    }

    func test_pay_tokenizationFails_throwsItsError() async {
        tokenization.onTokenize = { _ in .failure(PrimerError.unknown(message: "offline")) }

        do {
            _ = try await sut.pay()
            XCTFail("Expected the tokenization error")
        } catch {
            XCTAssertEqual((error as? PrimerError)?.errorId, PrimerError.unknown(message: "offline").errorId)
        }
    }

    // MARK: - Helpers

    private func assertThrowsInvalidValue(key expectedKey: String, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await sut.pay()
            XCTFail("Expected an invalid value error", file: file, line: line)
        } catch let PrimerError.invalidValue(key, _, _, _) {
            XCTAssertEqual(key, expectedKey, file: file, line: line)
        } catch {
            XCTFail("Unexpected error \(error)", file: file, line: line)
        }
    }

    private static let tokenData = Response.Body.Tokenization(
        analyticsId: "analytics_id",
        id: "token_id",
        isVaulted: false,
        isAlreadyVaulted: false,
        paymentInstrumentType: .offSession,
        paymentMethodType: "ADYEN_MULTIBANCO",
        paymentInstrumentData: nil,
        threeDSecureAuthentication: nil,
        token: "token",
        tokenType: .singleUse,
        vaultData: nil
    )

    private static func voucherPayment(
        intent: String = "PAYMENT_METHOD_VOUCHER",
        expiresAt: String? = "2050-01-01T10:00:00",
        entity: String? = "12345",
        reference: String? = "123 456 789"
    ) throws -> Response.Body.Payment {
        var payload: [String: Any] = [
            "exp": 2_000_000_000,
            "accessToken": "00000000-0000-0000-0000-000000000000",
            "configurationUrl": "https://api.sandbox.primer.io/client-sdk/configuration",
            "coreUrl": "https://api.sandbox.primer.io",
            "pciUrl": "https://sdk.api.sandbox.primer.io",
            "env": "SANDBOX",
            "intent": intent
        ]
        payload["expiresAt"] = expiresAt
        payload["entity"] = entity
        payload["reference"] = reference
        return try Response.Body.Payment(
            id: "pay_1",
            amount: 1000,
            currencyCode: "EUR",
            requiredAction: .init(clientToken: JWTFactory().create(payload: payload), name: .paymentMethodVoucher, description: nil),
            status: .pending
        )
    }
}

private struct UnexpectedOutcome: Error {}

@available(iOS 15.0, *)
private extension CreatedPayment<PaymentResult> {
    func voucherResult() throws -> PaymentResult {
        guard case let .requiresAction(result) = self else { throw UnexpectedOutcome() }
        return result
    }

    func completedResult() throws -> PaymentResult {
        guard case let .completed(result) = self else { throw UnexpectedOutcome() }
        return result
    }
}

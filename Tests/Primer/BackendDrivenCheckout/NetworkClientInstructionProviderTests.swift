//
//  NetworkClientInstructionProviderTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerBDCCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

final class NetworkClientInstructionProviderTests: XCTestCase {

    private var networkService: SequencedNetworkService!

    override func setUp() {
        super.setUp()
        PrimerInternal.shared.currentIdempotencyKey = nil
        networkService = SequencedNetworkService()
    }

    override func tearDown() {
        networkService = nil
        PrimerInternal.shared.currentIdempotencyKey = nil
        super.tearDown()
    }

    func testPayIsSentAgainAfterAServerErrorUnderTheSameKey() async throws {
        networkService.answers = [.failure(serverError(500)), .failure(serverError(503)), .success(Self.waitResponse)]

        let instruction = try await makeSUT().fetchPayInstruction()

        guard case .wait = instruction else { return XCTFail("Expected the instruction of the third answer, got \(instruction)") }
        XCTAssertEqual(networkService.idempotencyKeys.count, 3)
        XCTAssertEqual(Set(networkService.idempotencyKeys).count, 1)
    }

    func testPayIsSentAgainWhenARequestGetsNoResponse() async throws {
        networkService.answers = [.failure(URLError(.timedOut)), .success(Self.waitResponse)]

        _ = try await makeSUT().fetchPayInstruction()

        XCTAssertEqual(networkService.idempotencyKeys.count, 2)
        XCTAssertEqual(Set(networkService.idempotencyKeys).count, 1)
    }

    func testPayIsSentAgainWhenTheNetworkLayerWrapsATimeout() async throws {
        let timeout = InternalError.missingHTTPResponse(underlyingError: URLError(.timedOut))
        networkService.answers = [.failure(timeout), .success(Self.waitResponse)]

        _ = try await makeSUT().fetchPayInstruction()

        XCTAssertEqual(networkService.idempotencyKeys.count, 2)
        XCTAssertEqual(Set(networkService.idempotencyKeys).count, 1)
    }

    func testPayIsNotSentAgainWhenAMissingResponseHasNoNetworkCause() async throws {
        networkService.answers = [.failure(InternalError.missingHTTPResponse()), .success(Self.waitResponse)]

        do {
            _ = try await makeSUT().fetchPayInstruction()
            XCTFail("Expected the missing response to fail the payment")
        } catch {
            XCTAssertEqual(networkService.idempotencyKeys.count, 1)
        }
    }

    func testPayWithATokenIsSentAgainUnderTheSameKey() async throws {
        networkService.answers = [.failure(serverError(502)), .success(Self.waitResponse)]

        _ = try await makeSUT().fetchPayInstruction(paymentInstrumentTokenId: "token-1")

        XCTAssertEqual(networkService.idempotencyKeys.count, 2)
        XCTAssertEqual(Set(networkService.idempotencyKeys).count, 1)
    }

    func testPayIsSentAgainUnderTheMerchantKey() async throws {
        PrimerInternal.shared.currentIdempotencyKey = "merchant-key"
        networkService.answers = [.failure(serverError(500)), .success(Self.waitResponse)]

        _ = try await makeSUT().fetchPayInstruction()

        XCTAssertEqual(networkService.idempotencyKeys, ["merchant-key", "merchant-key"])
    }

    func testPayGivesUpAfterFourAttempts() async throws {
        networkService.answers = Array(repeating: .failure(serverError(500)), count: 5)

        do {
            _ = try await makeSUT().fetchPayInstruction()
            XCTFail("Expected the fourth failure to be thrown")
        } catch {
            XCTAssertEqual(networkService.idempotencyKeys.count, 4)
        }
    }

    func testPayIsNotSentAgainAfterAClientError() async throws {
        networkService.answers = [.failure(serverError(400)), .success(Self.waitResponse)]

        do {
            _ = try await makeSUT().fetchPayInstruction()
            XCTFail("Expected the client error to be thrown")
        } catch {
            XCTAssertEqual(networkService.idempotencyKeys.count, 1)
        }
    }

    func testAConflictUnderTheGeneratedKeyEndsFromThePaymentItNames() async throws {
        networkService.answers = [.failure(try conflict(status: 409)), .success(payment(status: "SUCCESS"))]

        let instruction = try await makeSUT().fetchPayInstruction()

        guard case let .end(outcome, payment) = instruction else { return XCTFail("Expected an end, got \(instruction)") }
        XCTAssertEqual(outcome, .complete)
        XCTAssertEqual(payment, PaymentInfo(id: "payment-1", orderId: "order-1", status: "SUCCESS"))
        XCTAssertEqual(networkService.paths.last, "payments/reference-1")
        XCTAssertEqual(networkService.queries.last, ["expand": "requiredAction"])
    }

    func testAConflictIsRecognisedByItsErrorIdWhateverTheStatus() async throws {
        networkService.answers = [.failure(try conflict(status: 400)), .success(payment(status: "SUCCESS"))]

        let instruction = try await makeSUT().fetchPayInstruction(paymentInstrumentTokenId: "token-1")

        guard case .end(.complete, _) = instruction else { return XCTFail("Expected a completed end, got \(instruction)") }
    }

    func testAConflictNamingAFailedPaymentEndsAsAFailure() async throws {
        networkService.answers = [.failure(try conflict(status: 409)), .success(payment(status: "FAILED"))]

        let instruction = try await makeSUT().fetchPayInstruction()

        guard case let .end(outcome, payment) = instruction else { return XCTFail("Expected an end, got \(instruction)") }
        XCTAssertEqual(outcome, .failure)
        XCTAssertEqual(payment?.status, "FAILED")
    }

    func testAPendingPaymentIsReadAgainUntilItSettles() async throws {
        networkService.answers = [
            .failure(try conflict(status: 409)),
            .success(payment(status: "PENDING")),
            .success(payment(status: "PENDING")),
            .success(payment(status: "SUCCESS"))
        ]

        let instruction = try await makeSUT().fetchPayInstruction()

        guard case .end(.complete, _) = instruction else { return XCTFail("Expected a completed end, got \(instruction)") }
        XCTAssertEqual(networkService.paths.filter { $0 == "payments/reference-1" }.count, 3)
    }

    func testAPendingPaymentWithARequiredActionGoesBackToTheInstructions() async throws {
        networkService.answers = [
            .failure(try conflict(status: 409)),
            .success(payment(status: "PENDING", requiredAction: #"{"name": "3DS_AUTHENTICATION"}"#))
        ]

        let instruction = try await makeSUT().fetchPayInstruction()

        guard case .wait = instruction else { return XCTFail("Expected a wait, got \(instruction)") }
        XCTAssertEqual(networkService.paths.filter { $0 == "payments/reference-1" }.count, 1)
    }

    func testAFirstTryConflictUnderTheMerchantKeyIsNotRecovered() async throws {
        PrimerInternal.shared.currentIdempotencyKey = "merchant-key"
        networkService.answers = [.failure(try conflict(status: 409)), .success(payment(status: "SUCCESS"))]

        do {
            _ = try await makeSUT().fetchPayInstruction()
            XCTFail("Expected the conflict to be thrown")
        } catch {
            guard case let InternalError.serverError(_, response, _) = error else { return XCTFail("Expected the conflict, got \(error)") }
            XCTAssertEqual(response?.errorId, "TransactionRequestIdempotencyKeyAlreadyExists")
            XCTAssertNil(response?.paymentReference)
            XCTAssertEqual(networkService.paths.count, 1)
        }
    }

    func testAConflictUnderTheMerchantKeyAfterARetryIsRecovered() async throws {
        PrimerInternal.shared.currentIdempotencyKey = "merchant-key"
        networkService.answers = [
            .failure(serverError(500)),
            .failure(try conflict(status: 409)),
            .success(payment(status: "SUCCESS"))
        ]

        let instruction = try await makeSUT().fetchPayInstruction()

        guard case .end(.complete, _) = instruction else { return XCTFail("Expected a completed end, got \(instruction)") }
    }

    func testAConflictThatNamesNoPaymentYetWaitsForTheSessionInstruction() async throws {
        networkService.answers = [
            .failure(try conflict(status: 409, paymentReference: nil)),
            .success(Self.sessionWithoutInstruction),
            .success(Self.waitResponse)
        ]

        let instruction = try await makeSUT().fetchPayInstruction()

        guard case .wait = instruction else { return XCTFail("Expected a wait, got \(instruction)") }
        XCTAssertEqual(networkService.paths.count, 3)
        XCTAssertFalse(networkService.paths.contains { $0.hasPrefix("payments/") })
    }

    func testASessionThatNeverGetsAnInstructionFailsThePayment() async throws {
        networkService.answers = [
            .failure(try conflict(status: 409, paymentReference: nil)),
            .success(Self.sessionWithoutInstruction)
        ]

        do {
            _ = try await makeSUT(instructionWaitTimeout: 0).fetchPayInstruction()
            XCTFail("Expected the timeout to be thrown")
        } catch {
            XCTAssertEqual(networkService.paths.count, 2)
        }
    }

    func testAFirstTryConflictUnderTheMerchantKeyThatNamesNoPaymentIsThrown() async throws {
        PrimerInternal.shared.currentIdempotencyKey = "merchant-key"
        networkService.answers = [.failure(try conflict(status: 409, paymentReference: nil))]

        do {
            _ = try await makeSUT().fetchPayInstruction()
            XCTFail("Expected the conflict to be thrown")
        } catch {
            XCTAssertEqual(networkService.paths.count, 1)
        }
    }

    func testAPaymentThatCannotBeReadFailsThePayment() async throws {
        networkService.answers = [.failure(try conflict(status: 409)), .failure(serverError(404))]

        do {
            _ = try await makeSUT().fetchPayInstruction()
            XCTFail("Expected the failed read to be thrown")
        } catch {
            guard case InternalError.serverError(404, _, _) = error else { return XCTFail("Expected the read's error, got \(error)") }
        }
    }

    func testAPaymentStillPendingAtTheTimeoutFailsThePayment() async throws {
        networkService.answers = [.failure(try conflict(status: 409))] + Array(repeating: .success(payment(status: "PENDING")), count: 3)

        do {
            _ = try await makeSUT(paymentReadTimeout: 0).fetchPayInstruction()
            XCTFail("Expected the timeout to be thrown")
        } catch {
            XCTAssertEqual(networkService.paths.filter { $0 == "payments/reference-1" }.count, 1)
        }
    }

    private static let waitResponse = #"{"clientInstruction": {"type": "WAIT", "pollDelayMilliseconds": 0}}"#

    private static let sessionWithoutInstruction = #"{"currentAttempt": {"id": "attempt-1"}}"#

    private func makeSUT(paymentReadTimeout: TimeInterval = 90, instructionWaitTimeout: TimeInterval = 30) throws -> NetworkClientInstructionProvider {
        let json = #"{"id": "config-1", "implementationType": "BACKEND_DRIVEN", "type": "KLARNA", "name": "Klarna"}"#
        let paymentMethod = try JSONDecoder().decode(PrimerPaymentMethod.self, from: Data(json.utf8))
        return NetworkClientInstructionProvider(
            paymentMethod: paymentMethod,
            networkService: networkService,
            paymentReadTimeout: paymentReadTimeout,
            instructionWaitTimeout: instructionWaitTimeout
        )
    }

    private func serverError(_ status: Int) -> Error {
        InternalError.serverError(status: status)
    }

    private func conflict(status: Int, paymentReference: String? = "reference-1") throws -> Error {
        let reference = paymentReference.map { #", "paymentReference": "\#($0)""# } ?? ""
        let json = """
        {"error": {"errorId": "TransactionRequestIdempotencyKeyAlreadyExists", "description": "exists", "diagnosticsId": "d-1"\(reference)}}
        """
        let body = try JSONDecoder().decode(PrimerServerErrorResponse.self, from: Data(json.utf8))
        return InternalError.serverError(status: status, response: body.error)
    }

    private func payment(status: String, requiredAction: String? = nil) -> String {
        let action = requiredAction.map { #", "requiredAction": \#($0)"# } ?? ""
        return #"{"id": "payment-1", "orderId": "order-1", "status": "\#(status)"\#(action)}"#
    }
}

private final class SequencedNetworkService: NetworkServiceProtocol, @unchecked Sendable {
    var answers: [Result<String, Error>] = []
    private(set) var idempotencyKeys: [String] = []
    private(set) var paths: [String] = []
    private(set) var queries: [[String: String]?] = []

    func request<T: Decodable>(_ endpoint: Endpoint) async throws -> T {
        idempotencyKeys.append(endpoint.headers?["X-Idempotency-Key"] ?? "")
        paths.append(endpoint.path)
        queries.append(endpoint.queryParameters)
        let json = try answers.removeFirst().get()
        return try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    func request<T: Decodable>(_ endpoint: Endpoint) async throws -> (T, [String: String]?) {
        (try await request(endpoint), nil)
    }

    func request<T: Decodable>(_ endpoint: Endpoint, retryConfig: RetryConfig?) async throws -> (T, [String: String]?) {
        (try await request(endpoint), nil)
    }

    func request<T: Decodable>(_ endpoint: Endpoint, completion: @escaping ResponseCompletion<T>) -> PrimerCancellable? {
        nil
    }

    func request<T: Decodable>(_ endpoint: Endpoint, completion: @escaping ResponseCompletionWithHeaders<T>) -> PrimerCancellable? {
        nil
    }

    func request<T: Decodable>(
        _ endpoint: Endpoint,
        retryConfig: RetryConfig?,
        completion: @escaping ResponseCompletionWithHeaders<T>
    ) -> PrimerCancellable? {
        nil
    }
}

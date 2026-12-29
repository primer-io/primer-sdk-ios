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

    private static let waitResponse = #"{"clientInstruction": {"type": "WAIT", "pollDelayMilliseconds": 0}}"#

    private func makeSUT() throws -> NetworkClientInstructionProvider {
        let json = #"{"id": "config-1", "implementationType": "BACKEND_DRIVEN", "type": "KLARNA", "name": "Klarna"}"#
        let paymentMethod = try JSONDecoder().decode(PrimerPaymentMethod.self, from: Data(json.utf8))
        return NetworkClientInstructionProvider(paymentMethod: paymentMethod, networkService: networkService)
    }

    private func serverError(_ status: Int) -> Error {
        InternalError.serverError(status: status)
    }
}

private final class SequencedNetworkService: NetworkServiceProtocol, @unchecked Sendable {
    var answers: [Result<String, Error>] = []
    private(set) var idempotencyKeys: [String] = []

    func request<T: Decodable>(_ endpoint: Endpoint) async throws -> T {
        idempotencyKeys.append(endpoint.headers?["X-Idempotency-Key"] ?? "")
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

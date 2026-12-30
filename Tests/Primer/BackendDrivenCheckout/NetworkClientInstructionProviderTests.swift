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

    // A closed checkout can still pay while the app opens the next one, which puts its own session in the globals.
    func testARunKeepsTheSessionItStartedWith() async throws {
        defer {
            PrimerInternal.shared.checkoutSessionId = nil
            SDKSessionHelper.tearDown()
        }
        try SDKSessionHelper.open("old", paymentMethods: [makePaymentMethod()])
        let sut = try makeSUT()
        try SDKSessionHelper.open("new")
        networkService.answers = Array(repeating: .failure(serverError(400)), count: 5)

        _ = try? await sut.fetchPayInstruction()
        _ = try? await sut.fetchPayInstruction(paymentInstrumentTokenId: "token-1")
        _ = try? await sut.fetchSetupFlow()
        _ = try? await sut.fetchSetupState(setupId: "setup-1", fingerprint: nil)
        _ = try? await sut.fetchNextInstruction()

        XCTAssertEqual(networkService.requests.map(\.path), [
            "client-session/session-old:pay",
            "client-session/session-old:pay",
            "/payment-method-setups",
            "/payment-method-setups/setup-1",
            "client-session/session-old"
        ])
        XCTAssertEqual(networkService.requests.map(\.baseURL), Array(repeating: "https://old.example.com", count: 5))
        XCTAssertEqual(networkService.requests.map(\.clientToken), Array(repeating: "token-old", count: 5))
        XCTAssertEqual(networkService.requests.map(\.checkoutSessionId), Array(repeating: "checkout-old", count: 5))
        XCTAssertEqual(networkService.requests.map(\.hasBody), [true, true, true, false, false])
    }

    func testAPollIsSentAgainAfterAServerError() async throws {
        networkService.answers = [.failure(serverError(500)), .failure(URLError(.timedOut)), .success(Self.waitResponse)]

        let instruction = try await makeSUT().fetchNextInstruction()

        guard case .wait = instruction else { return XCTFail("Expected the instruction of the third answer, got \(instruction)") }
        XCTAssertEqual(networkService.requests.count, 3)
    }

    private static let waitResponse = #"{"clientInstruction": {"type": "WAIT", "pollDelayMilliseconds": 0}}"#

    private func makeSUT() throws -> NetworkClientInstructionProvider {
        try NetworkClientInstructionProvider(paymentMethod: makePaymentMethod(), networkService: networkService)
    }

    private func makePaymentMethod() throws -> PrimerPaymentMethod {
        let json = """
        {
            "id": "config-1", "implementationType": "BACKEND_DRIVEN", "type": "KLARNA", "name": "Klarna",
            "options": { "merchantId": "merchant-1", "merchantAccountId": "account-1" }
        }
        """
        return try JSONDecoder().decode(PrimerPaymentMethod.self, from: Data(json.utf8))
    }

    private func serverError(_ status: Int) -> Error {
        InternalError.serverError(status: status)
    }
}

extension SDKSessionHelper {
    /// Puts a session in the globals as an opening checkout does. Every value carries `name`.
    static func open(_ name: String, paymentMethods: [PrimerPaymentMethod] = []) throws {
        PrimerInternal.shared.checkoutSessionId = "checkout-\(name)"
        PrimerAPIConfigurationModule.clientToken = try JWTFactory().create(accessToken: "token-\(name)")
        PrimerAPIConfigurationModule.apiConfiguration = PrimerAPIConfiguration(
            coreUrl: "https://core-\(name).example.com",
            pciUrl: "https://\(name).example.com",
            binDataUrl: nil,
            assetsUrl: nil,
            clientSession: ClientSession.APIResponse(
                clientSessionId: "session-\(name)", paymentMethod: nil, order: nil, customer: nil, testId: nil
            ),
            paymentMethods: paymentMethods,
            primerAccountId: nil,
            keys: nil,
            checkoutModules: nil
        )
    }
}

private final class SequencedNetworkService: NetworkServiceProtocol, @unchecked Sendable {
    struct Request {
        let baseURL: String?
        let path: String
        let clientToken: String?
        let checkoutSessionId: String?
        let hasBody: Bool
    }

    var answers: [Result<String, Error>] = []
    private(set) var idempotencyKeys: [String] = []
    private(set) var requests: [Request] = []

    func request<T: Decodable>(_ endpoint: Endpoint) async throws -> T {
        idempotencyKeys.append(endpoint.headers?["X-Idempotency-Key"] ?? "")
        requests.append(Request(
            baseURL: endpoint.baseURL,
            path: endpoint.path,
            clientToken: endpoint.headers?["Primer-Client-Token"],
            checkoutSessionId: endpoint.headers?["Primer-SDK-Checkout-Session-ID"],
            hasBody: endpoint.body != nil
        ))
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

//
//  LoggingServiceTests.swift
//
//  Copyright © 2027 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerFoundation
@testable import PrimerSDK
import XCTest

// MARK: - Mock Network Client

@available(iOS 15.0, *)
actor MockLogNetworkClient: LogNetworkClientProtocol {
    var sentPayloads: [LogPayload] = []
    var sentEndpoints: [URL] = []
    var sentTokens: [String?] = []
    var shouldThrow = false

    func send(payload: LogPayload, to endpoint: URL, token: String?) async throws {
        if shouldThrow {
            throw LoggingError.encodingFailed
        }
        sentPayloads.append(payload)
        sentEndpoints.append(endpoint)
        sentTokens.append(token)
    }

    func reset() {
        sentPayloads = []
        sentEndpoints = []
        sentTokens = []
        shouldThrow = false
    }

    func setShouldThrow(_ value: Bool) {
        shouldThrow = value
    }
}

// MARK: - Tests

@available(iOS 15.0, *)
final class LoggingServiceTests: XCTestCase {

    private var mockNetworkClient: MockLogNetworkClient!
    private var loggingService: LoggingService!

    override func setUp() async throws {
        try await super.setUp()
        mockNetworkClient = MockLogNetworkClient()
        loggingService = LoggingService(
            networkClient: mockNetworkClient,
            payloadBuilder: LogPayloadBuilder()
        )

        await LoggingSessionContext.shared.initialize(
            environment: .sandbox,
            sdkVersion: "2.41.0",
            clientSessionToken: "test-token",
            integrationType: .swiftUI
        )
    }

    override func tearDown() async throws {
        mockNetworkClient = nil
        loggingService = nil
        try await super.tearDown()
    }

    // MARK: - logInfo Tests

    func test_logInfo_sendsPayloadToNetwork() async {
        await loggingService.logInfo(message: "test", event: "SDK_INIT", snapshot: .init())

        let payloads = await mockNetworkClient.sentPayloads
        XCTAssertEqual(payloads.count, 1)
    }

    func test_logInfo_payloadContainsCorrectService() async {
        await loggingService.logInfo(message: "test", event: "SDK_INIT", snapshot: .init())

        let payloads = await mockNetworkClient.sentPayloads
        XCTAssertEqual(payloads.first?.service, "ios-sdk")
    }

    func test_logInfo_payloadContainsDDSource() async {
        await loggingService.logInfo(message: "test", event: "SDK_INIT", snapshot: .init())

        let payloads = await mockNetworkClient.sentPayloads
        XCTAssertEqual(payloads.first?.ddsource, "lambda")
    }

    func test_logInfo_payloadContainsHostname() async {
        await loggingService.logInfo(message: "test", event: "SDK_INIT", snapshot: .init())

        let payloads = await mockNetworkClient.sentPayloads
        XCTAssertNotNil(payloads.first?.hostname)
        XCTAssertFalse(payloads.first?.hostname.isEmpty ?? true)
    }

    func test_logInfo_usesCorrectEndpointForSandbox() async {
        await loggingService.logInfo(message: "test", event: "SDK_INIT", snapshot: .init())

        let endpoints = await mockNetworkClient.sentEndpoints
        XCTAssertTrue(endpoints.first?.absoluteString.contains("sandbox") == true)
    }

    func test_logInfo_passesToken() async {
        await loggingService.logInfo(message: "test", event: "SDK_INIT", snapshot: .init())

        let tokens = await mockNetworkClient.sentTokens
        XCTAssertEqual(tokens.first ?? nil, "test-token")
    }

    // MARK: - logErrorIfReportable Tests

    func test_logErrorIfReportable_sendsReportableError() async {
        let error = PrimerError.unknown(diagnosticsId: "test-id")
        await loggingService.logErrorIfReportable(error, snapshot: .init())

        let payloads = await mockNetworkClient.sentPayloads
        XCTAssertEqual(payloads.count, 1)
    }

    func test_logErrorIfReportable_skipsNonReportableError() async {
        let error = PrimerError.cancelled(paymentMethodType: "PAYMENT_CARD", diagnosticsId: "test-id")
        await loggingService.logErrorIfReportable(error, snapshot: .init())

        let payloads = await mockNetworkClient.sentPayloads
        XCTAssertEqual(payloads.count, 0)
    }

    func test_logErrorIfReportable_paymentFailureWrappingDecline_skipsIt() async {
        let decline = PrimerError.paymentFailed(paymentMethodType: "PAYMENT_CARD", paymentId: "pay_123", orderId: nil, status: "DECLINED")
        await loggingService.logErrorIfReportable(PaymentFailure(error: decline, checkoutData: nil), snapshot: .init())

        let payloads = await mockNetworkClient.sentPayloads
        XCTAssertEqual(payloads.count, 0)
    }

    func test_logErrorIfReportable_paymentFailureWrappingReportableError_sendsInnerErrorIds() async throws {
        let error = PrimerError.unknown(diagnosticsId: "test-id")
        await loggingService.logErrorIfReportable(PaymentFailure(error: error, checkoutData: nil), snapshot: .init())

        let json = try await sentMessageJSON()
        XCTAssertEqual(json["event"] as? String, "unknown")
        XCTAssertEqual(json["diagnostics_id"] as? String, "test-id")
    }

    // MARK: - logWarning Tests

    func test_logWarning_sendsWarnPayloadWithCustomFieldsAtRoot() async throws {
        await loggingService.logWarning(
            message: "Payment failed",
            event: "payment-failed",
            userInfo: [
                "checkout_outcome": "CHECKOUT_FAILURE",
                "error_code": "PAYMENT_FAILED",
                "error_message": "Declined",
                "diagnostics_id": "test-id"
            ],
            snapshot: .init()
        )

        let json = try await sentMessageJSON()
        XCTAssertEqual(json["status"] as? String, "warn")
        XCTAssertEqual(json["message"] as? String, "Payment failed")
        XCTAssertEqual(json["checkout_outcome"] as? String, "CHECKOUT_FAILURE")
        XCTAssertEqual(json["error_code"] as? String, "PAYMENT_FAILED")
        XCTAssertEqual(json["error_message"] as? String, "Declined")
        XCTAssertEqual(json["diagnostics_id"] as? String, "test-id")
    }

    // MARK: - logError Tests

    func test_logError_sendsErrorPayloadWithFieldsInCorrectSlots() async throws {
        await loggingService.logError(
            message: "Payment failed",
            event: "failed-payment",
            errorMessage: "Network request failed",
            stack: "at Checkout.pay()",
            snapshot: .init()
        )

        let payloads = await mockNetworkClient.sentPayloads
        XCTAssertEqual(payloads.count, 1)

        let messageData = try XCTUnwrap(payloads.first?.message.data(using: .utf8))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: messageData) as? [String: Any])
        XCTAssertEqual(json["message"] as? String, "Payment failed")
        XCTAssertEqual(json["status"] as? String, "error")
        XCTAssertEqual(json["event"] as? String, "failed-payment")
        XCTAssertEqual(json["error_message"] as? String, "Network request failed")
        XCTAssertEqual(json["stack"] as? String, "at Checkout.pay()")
    }

    func test_logError_withOnlyMessage_omitsOptionalErrorFields() async throws {
        await loggingService.logError(message: "boom", snapshot: .init())

        let payloads = await mockNetworkClient.sentPayloads
        XCTAssertEqual(payloads.count, 1)

        let messageData = try XCTUnwrap(payloads.first?.message.data(using: .utf8))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: messageData) as? [String: Any])
        XCTAssertEqual(json["message"] as? String, "boom")
        XCTAssertEqual(json["status"] as? String, "error")
        XCTAssertNil(json["event"])
        XCTAssertNil(json["error_message"])
        XCTAssertNil(json["stack"])
    }

    // MARK: - Error Handling Tests

    func test_logInfo_doesNotThrowOnNetworkError() async {
        await mockNetworkClient.reset()

        // Fire-and-forget pattern - should not throw
        await loggingService.logInfo(message: "test", event: "SDK_INIT", snapshot: .init())
    }

    func test_logErrorIfReportable_doesNotThrowOnNetworkError() async {
        let error = PrimerError.unknown(diagnosticsId: "test-id")

        // Fire-and-forget pattern - should not throw
        await loggingService.logErrorIfReportable(error, snapshot: .init())
    }

    // MARK: - log_seq

    func test_unnumberedLogs_takeTheNextSeq() async throws {
        // Its own context, since logs from other tests' leftover work also take numbers from the shared one.
        loggingService = LoggingService(networkClient: mockNetworkClient, payloadBuilder: LogPayloadBuilder(), logContext: RemoteLogContext())

        await loggingService.logInfo(message: "first", event: "TEST", snapshot: .init())
        await loggingService.logError(message: "second", snapshot: .init())

        let seqs = try await sentJSONs().map { $0["log_seq"] as? Int }
        XCTAssertEqual(seqs, [1, 2])
    }

    func test_numberedLog_keepsItsSeq() async throws {
        await loggingService.logWarning(message: "test", event: "TEST", userInfo: ["log_seq": 7], snapshot: .init())

        let json = try await sentMessageJSON()
        XCTAssertEqual(json["log_seq"] as? Int, 7)
    }

    func test_failedSend_isSkipped_andLeavesAGapInLogSeq() async throws {
        loggingService = LoggingService(networkClient: mockNetworkClient, payloadBuilder: LogPayloadBuilder(), logContext: RemoteLogContext())

        await mockNetworkClient.setShouldThrow(true)
        await loggingService.logInfo(message: "lost", event: "TEST", snapshot: .init())
        await mockNetworkClient.setShouldThrow(false)
        await loggingService.logInfo(message: "next", event: "TEST", snapshot: .init())

        let seqs = try await sentJSONs().map { $0["log_seq"] as? Int }
        XCTAssertEqual(seqs, [2])
    }

    func test_encodingFailure_isSkipped_andLeavesAGapInLogSeq() async {
        let builder = MockLogPayloadBuilder()
        loggingService = LoggingService(networkClient: mockNetworkClient, payloadBuilder: builder, logContext: RemoteLogContext())

        builder.shouldThrow = true
        await loggingService.logInfo(message: "unencodable", event: "TEST", snapshot: .init())
        builder.shouldThrow = false
        await loggingService.logInfo(message: "next", event: "TEST", snapshot: .init())

        XCTAssertEqual(builder.buildInfoPayloadCalls.map { $0.userInfo?["log_seq"] as? Int }, [2])
        let sent = await mockNetworkClient.sentPayloads
        XCTAssertEqual(sent.map(\.message), ["next"])
    }

    // MARK: - Session snapshot

    func test_send_carriesTheSessionReadWhenTheLogWasCalled() async throws {
        let previous = AppState.current
        let previousIntent = PrimerInternal.shared.intent
        defer {
            DependencyContainer.register(previous)
            SDKSessionHelper.tearDown()
            RemoteLogContext.shared.checkoutSessionId = nil
            PrimerInternal.shared.intent = previousIntent
        }
        SDKSessionHelper.setUp(customer: ClientSession.Customer(id: "customer_id"))
        RemoteLogContext.shared.checkoutSessionId = "called-checkout"
        PrimerInternal.shared.intent = .checkout
        let snapshot = LogSessionSnapshot.current()

        SDKSessionHelper.tearDown()
        RemoteLogContext.shared.checkoutSessionId = "next-checkout"
        PrimerInternal.shared.intent = .vault
        await loggingService.logInfo(message: "test", event: "TEST", snapshot: snapshot)

        let json = try await sentMessageJSON()
        let primer = try XCTUnwrap(json["primer"] as? [String: Any])
        let session = try XCTUnwrap(json["session_metadata"] as? [String: Any])
        XCTAssertEqual(primer["checkout_session_id"] as? String, "called-checkout")
        XCTAssertEqual(primer["client_session_id"] as? String, "client_session_id")
        XCTAssertEqual(primer["primer_account_id"] as? String, "account_id")
        XCTAssertEqual(primer["customer_id"] as? String, "customer_id")
        XCTAssertEqual(session["payment_intent"] as? String, "checkout")
        XCTAssertEqual(session["available_payment_methods"] as? [String], ["PAYMENT_CARD"])
    }

    // A field of the same name stays a custom field at the root.
    func test_send_putsTheSnapshotsPaymentIdInPrimer() async throws {
        await loggingService.logWarning(
            message: "Payment failed", event: "payment-failed", userInfo: ["payment_id": "field"], snapshot: LogSessionSnapshot(paymentId: "pay_1")
        )

        let json = try await sentMessageJSON()
        XCTAssertEqual((json["primer"] as? [String: Any])?["payment_id"] as? String, "pay_1")
        XCTAssertEqual(json["payment_id"] as? String, "field")
    }

    // MARK: - Helpers

    private func sentMessageJSON() async throws -> [String: Any] {
        let payloads = await mockNetworkClient.sentPayloads
        XCTAssertEqual(payloads.count, 1)
        let messageData = try XCTUnwrap(payloads.first?.message.data(using: .utf8))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: messageData) as? [String: Any])
    }

    private func sentJSONs() async throws -> [[String: Any]] {
        try await mockNetworkClient.sentPayloads.map(Self.json)
    }

    private static func json(_ payload: LogPayload) throws -> [String: Any] {
        let messageData = try XCTUnwrap(payload.message.data(using: .utf8))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: messageData) as? [String: Any])
    }
}

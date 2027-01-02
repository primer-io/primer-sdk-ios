//
//  PrimerLoggerRemoteLoggingTests.swift
//
//  Copyright © 2027 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
final class PrimerLoggerRemoteLoggingTests: XCTestCase {

    private var previousService: (any ComponentsLoggingServiceProtocol)!
    private var previousAppState: AppStateProtocol!
    private var spy: LoggingServiceSpy!

    override func setUp() {
        super.setUp()
        previousService = LoggingService.shared
        previousAppState = AppState.current
        spy = LoggingServiceSpy()
        LoggingService.shared = spy
        SDKSessionHelper.setUp()
    }

    override func tearDown() {
        LoggingService.shared = previousService
        SDKSessionHelper.tearDown()
        DependencyContainer.register(previousAppState)
        RemoteLogContext.shared.checkoutSessionId = nil
        spy = nil
        previousService = nil
        previousAppState = nil
        super.tearDown()
    }

    func test_remoteOverloads_sendTheSessionReadWhenEachLogWasCalled() async throws {
        let logger = PrimerLogging.shared.logger
        let marker = UUID().uuidString
        setSession("info")

        // Each change lands right after a call, before its Task can run.
        logger.info(message: marker, event: "TEST")
        setSession("warn")
        logger.warn(message: marker, event: "TEST")
        setSession("error")
        logger.error(message: marker, error: PrimerError.unknown(diagnosticsId: "test-id"))
        setSession("after")

        let calls = spy.calls
        let received = try await withTimeout(2) {
            var received: [String: LogSessionSnapshot] = [:]
            for await call in calls where call.message == marker {
                received[call.method] = call.snapshot
                if received.count == 3 { break }
            }
            return received
        }

        for (method, session) in ["logInfo": "info", "logWarning": "warn", "logErrorIfReportable": "error"] {
            let snapshot = try XCTUnwrap(received[method], method)
            XCTAssertEqual(snapshot.checkoutSessionId, "checkout-\(session)", method)
            XCTAssertEqual(snapshot.clientSessionId, "client-\(session)", method)
            XCTAssertEqual(snapshot.primerAccountId, "account-\(session)", method)
        }
    }

    func test_paymentLogs_carryTheTypedPaymentIdInTheirSnapshot() async throws {
        let logger = PrimerLogging.shared.logger
        let marker = UUID().uuidString

        logger.info(message: marker, event: "TEST", userInfo: ["payment_id": "field"], paymentId: "pay_info")
        logger.warn(message: marker, event: "TEST", paymentId: "pay_warn")
        logger.info(message: marker, event: "TEST", userInfo: ["payment_id": "field"])

        let calls = spy.calls
        let received = try await withTimeout(2) {
            var received: [String?] = []
            for await call in calls where call.message == marker {
                received.append(call.snapshot.paymentId)
                if received.count == 3 { break }
            }
            return received
        }

        XCTAssertEqual(Set(received.compactMap { $0 }), ["pay_info", "pay_warn"])
        XCTAssertEqual(received.filter { $0 == nil }.count, 1)
    }

    private func setSession(_ id: String) {
        RemoteLogContext.shared.checkoutSessionId = "checkout-\(id)"
        PrimerAPIConfigurationModule.apiConfiguration = PrimerAPIConfiguration(
            coreUrl: nil,
            pciUrl: nil,
            binDataUrl: nil,
            assetsUrl: nil,
            clientSession: .init(clientSessionId: "client-\(id)", paymentMethod: nil, order: nil, customer: nil, testId: nil),
            paymentMethods: [],
            primerAccountId: "account-\(id)",
            keys: nil,
            checkoutModules: nil
        )
    }
}

@available(iOS 15.0, *)
private actor LoggingServiceSpy: ComponentsLoggingServiceProtocol {
    struct Call: Sendable {
        let method: String
        let message: String?
        let snapshot: LogSessionSnapshot
    }

    let calls: AsyncStream<Call>
    private let continuation: AsyncStream<Call>.Continuation

    init() {
        (calls, continuation) = AsyncStream.makeStream(of: Call.self)
    }

    func logErrorIfReportable(_ error: Error, message: String?, userInfo: [String: Any]?, snapshot: LogSessionSnapshot) async {
        continuation.yield(Call(method: "logErrorIfReportable", message: message, snapshot: snapshot))
    }

    func logInfo(message: String, event: String, userInfo: [String: Any]?, snapshot: LogSessionSnapshot) async {
        continuation.yield(Call(method: "logInfo", message: message, snapshot: snapshot))
    }

    func logWarning(message: String, event: String, userInfo: [String: Any]?, snapshot: LogSessionSnapshot) async {
        continuation.yield(Call(method: "logWarning", message: message, snapshot: snapshot))
    }

    func logError(
        message: String,
        event: String?,
        errorMessage: String?,
        stack: String?,
        userInfo: [String: Any]?,
        snapshot: LogSessionSnapshot
    ) async {
        continuation.yield(Call(method: "logError", message: message, snapshot: snapshot))
    }
}

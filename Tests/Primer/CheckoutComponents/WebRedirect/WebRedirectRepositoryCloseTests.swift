//
//  WebRedirectRepositoryCloseTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import AuthenticationServices
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

/// A closed checkout ends the wait for the bank page, because a cancelled web session may never call back.
@available(iOS 15.0, *)
@MainActor
final class WebRedirectRepositoryCloseTests: XCTestCase {

    private let paymentMethodType = "ADYEN_SOFORT"
    private let page = URL(string: "https://bank.example/pay")!
    private let webAuth = SilentWebAuthenticationService()
    private var sut: WebRedirectRepositoryImpl!

    override func setUp() {
        super.setUp()
        sut = WebRedirectRepositoryImpl(
            paymentMethodType: paymentMethodType,
            webAuthService: webAuth,
            settings: PrimerSettings(paymentMethodOptions: PrimerPaymentMethodOptions(urlScheme: "testapp://payment"))
        )
    }

    override func tearDown() {
        webAuth.answer(with: .failure(PrimerError.cancelled(paymentMethodType: paymentMethodType)))
        sut = nil
        super.tearDown()
    }

    func test_checkoutClose_whileThePageIsOpen_endsTheWaitAsCancelled() async throws {
        let wait = Task { [sut, paymentMethodType, page] in try await sut!.openWebAuthentication(paymentMethodType: paymentMethodType, url: page) }
        try await withTimeout(2) { [webAuth] in
            while !webAuth.isOpen { await Task.yield() }
        }

        sut.cancelPolling(paymentMethodType: paymentMethodType)

        let result = try await outcome(of: wait)
        guard case let .failure(error) = result, case .cancelled = error as? PrimerError else {
            return XCTFail("Expected the wait to end as cancelled, got \(String(describing: result))")
        }
    }

    func test_pageAnswer_afterTheCheckoutClosed_isIgnored() async throws {
        let wait = Task { [sut, paymentMethodType, page] in try await sut!.openWebAuthentication(paymentMethodType: paymentMethodType, url: page) }
        try await withTimeout(2) { [webAuth] in
            while !webAuth.isOpen { await Task.yield() }
        }
        sut.cancelPolling(paymentMethodType: paymentMethodType)
        _ = try await outcome(of: wait)

        webAuth.answer(with: .success(URL(string: "testapp://payment?done=1")!))
        try await Task.sleep(nanoseconds: 50_000_000)
    }

    func test_pageAnswer_withoutAClose_returnsTheCallback() async throws {
        let callback = URL(string: "testapp://payment?done=1")!
        let wait = Task { [sut, paymentMethodType, page] in try await sut!.openWebAuthentication(paymentMethodType: paymentMethodType, url: page) }
        try await withTimeout(2) { [webAuth] in
            while !webAuth.isOpen { await Task.yield() }
        }

        webAuth.answer(with: .success(callback))

        let result = try await outcome(of: wait)
        XCTAssertEqual(try result?.get(), callback)
    }

    // The close can land while the run awaits analytics, after its last check and before the page opens.
    func test_openWebAuthentication_inACancelledRun_opensNoPage() async throws {
        let run = cancelledRun { [sut, paymentMethodType, page] in try await sut!.openWebAuthentication(paymentMethodType: paymentMethodType, url: page) }

        let result = try await outcome(of: run)

        guard case let .failure(error) = result, case .cancelled = error as? PrimerError else {
            return XCTFail("Expected cancelled, got \(String(describing: result))")
        }
        XCTAssertFalse(webAuth.isOpen, "The bank page opened for a closed checkout")
    }

    func test_openWebAuthentication_withADeepLink_inACancelledRun_opensNoApp() async throws {
        let deepLink = URL(string: "bankapp://pay?id=1")!
        let run = cancelledRun { [sut, paymentMethodType] in try await sut!.openWebAuthentication(paymentMethodType: paymentMethodType, url: deepLink) }

        let result = try await outcome(of: run)

        // An unregistered scheme would fail with failedToRedirect, so cancelled shows it was never tried.
        guard case let .failure(error) = result, case .cancelled = error as? PrimerError else {
            return XCTFail("Expected cancelled, got \(String(describing: result))")
        }
    }

    /// Runs `body` once the task is cancelled, as a closed checkout's run reaches it.
    private func cancelledRun(_ body: @escaping @Sendable () async throws -> URL) -> Task<URL, Error> {
        let run = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await body()
        }
        run.cancel()
        return run
    }

    /// The run's outcome, or a failure after two seconds while it still waits, without waiting on it for good.
    private func outcome(of run: Task<URL, Error>) async throws -> Result<URL, Error>? {
        var result: Result<URL, Error>?
        Task { result = await run.result }
        let deadline = Date().addingTimeInterval(10)
        while result == nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertNotNil(result, "The page wait never ended")
        return result
    }
}

/// Keeps the page open until the test answers, as a real web session does after its cancel.
private final class SilentWebAuthenticationService: WebAuthenticationService {
    var session: ASWebAuthenticationSession?
    @MainActor private var pending: CheckedContinuation<URL, Error>?
    @MainActor var isOpen: Bool { pending != nil }

    func connect(paymentMethodType: String, url: URL, scheme: String, _ completion: @escaping (Result<URL, Error>) -> Void) {}

    @MainActor
    func connect(paymentMethodType: String, url: URL, scheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { pending = $0 }
    }

    @MainActor
    func answer(with result: Result<URL, Error>) {
        pending?.resume(with: result)
        pending = nil
    }
}

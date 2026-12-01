//
//  DefaultMultibancoScopeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class DefaultMultibancoScopeTests: XCTestCase {

    private var repository: MockMultibancoRepository!
    private var checkoutScope: DefaultCheckoutScope!
    private var sut: DefaultMultibancoScope!

    override func setUp() {
        super.setUp()
        repository = MockMultibancoRepository()
        checkoutScope = DefaultCheckoutScope(clientToken: TestData.Tokens.valid, settings: PrimerSettings(), navigator: CheckoutNavigator())
        sut = DefaultMultibancoScope(checkoutScope: checkoutScope, repository: repository)
    }

    override func tearDown() {
        sut = nil
        checkoutScope = nil
        repository = nil
        SDKSessionHelper.tearDown()
        super.tearDown()
    }

    // A checkout with Multibanco alone opens it through start(), and the Drop-in waits for the confirm tap.
    func test_start_waitsForTheConfirmTap() async throws {
        sut.start()
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(repository.payCallCount, 0)
        let state = try await awaitFirst(sut.state)
        XCTAssertEqual(state.status, .ready)
    }

    func test_submit_paysAndShowsTheVoucherOnTheSuccessRoute() async throws {
        // The checkout's own load ends first, so it cannot replace the success route afterwards.
        try await withTimeout(2.0) { [self] in
            while case .initializing = checkoutScope.currentState { await Task.yield() }
        }
        sut.start()

        sut.submit()

        _ = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(repository.payCallCount, 1)
        guard case let .success(result) = checkoutScope.navigationState else {
            return XCTFail("Expected the success route, got \(checkoutScope.navigationState)")
        }
        XCTAssertEqual(result.status, .pending)
        XCTAssertEqual((result.additionalInfo as? MultibancoCheckoutAdditionalInfo)?.reference, "123 456 789")
    }

    func test_submit_twiceWhilePaying_paysOnce() async throws {
        sut.submit()
        sut.submit()

        _ = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(repository.payCallCount, 1)
    }

    func test_submit_afterAFailure_paysAgain() async throws {
        repository.payResults = [.failure(PrimerError.unknown(message: "declined")), .success(MockMultibancoRepository.voucherResult)]
        sut.submit()
        _ = try await awaitValue(sut.state, matching: { if case .failure = $0.status { true } else { false } })

        sut.submit()

        _ = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(repository.payCallCount, 2)
    }

    func test_submit_failure_letsRetryPayAgain() async throws {
        repository.payResults = [.failure(PrimerError.unknown(message: "declined")), .success(MockMultibancoRepository.voucherResult)]
        sut.submit()
        _ = try await awaitValue(sut.state, matching: { if case .failure = $0.status { true } else { false } })

        XCTAssertTrue(checkoutScope.canRetryPayment)
        checkoutScope.retryPayment()

        _ = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(repository.payCallCount, 2)
    }
}

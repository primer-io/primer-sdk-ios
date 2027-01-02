//
//  DefaultCheckoutScopePaymentHandlingTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// Checkout Components creates the payment itself. A session started with `.manual` must fail
/// before any payment attempt instead of hanging on the processing screen.
@available(iOS 15.0, *)
@MainActor
final class DefaultCheckoutScopePaymentHandlingTests: XCTestCase {

    private var reported: [PrimerError] = []

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        // A configuration with one payment method lets the auto path reach `.ready`.
        SDKSessionHelper.setUp()
        let container = try await ContainerTestHelpers.createTestContainer(
            apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration
        )
        await DIContainer.setContainer(container)
    }

    override func tearDown() async throws {
        reported = []
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_init_manualPaymentHandling_failsWithInvalidValue() async throws {
        let sut = makeSut(paymentHandling: .manual)

        let state = await settledState(of: sut)

        guard case let .failure(error, _) = state else {
            return XCTFail("Expected .failure, got \(state)")
        }
        XCTAssertEqual(error.errorId, "invalid-value")
        XCTAssertTrue(error.errorDescription?.contains("paymentHandling") == true)
        XCTAssertEqual(sut.navigationState, .failure(error))
    }

    func test_init_manualPaymentHandling_reportsTheInitFailureOnce() async throws {
        let sut = makeSut(paymentHandling: .manual)

        let state = await settledState(of: sut)

        guard case let .failure(error, _) = state else {
            return XCTFail("Expected .failure, got \(state)")
        }
        XCTAssertEqual(reported.map(\.diagnosticsId), [error.diagnosticsId])
    }

    func test_init_autoPaymentHandling_reachesReady() async throws {
        let sut = makeSut(paymentHandling: .auto)

        let state = await settledState(of: sut)

        guard case .ready = state else {
            return XCTFail("Expected .ready, got \(state)")
        }
        XCTAssertTrue(reported.isEmpty)
    }

    private func makeSut(paymentHandling: PrimerPaymentHandling) -> DefaultCheckoutScope {
        DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(
                paymentHandling: paymentHandling,
                uiOptions: PrimerUIOptions(isInitScreenEnabled: false)
            ),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator()),
            reportInitFailure: { [weak self] in self?.reported.append($0) }
        )
    }

    /// Drains the state stream until the scope leaves `.initializing`. A stream that never emits
    /// would suspend forever, so the drain races a five second timer and the loser is cancelled.
    private func settledState(of scope: DefaultCheckoutScope) async -> PrimerCheckoutState {
        await withTaskGroup(of: PrimerCheckoutState.self) { group in
            group.addTask { @MainActor in
                for await state in scope.state where state != .initializing { return state }
                return scope.currentState
            }
            group.addTask { @MainActor in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                return scope.currentState
            }
            let first = await group.next() ?? scope.currentState
            group.cancelAll()
            return first
        }
    }
}

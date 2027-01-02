//
//  DefaultCheckoutScopeInitFailureTests.swift
//
//  Copyright © 2027 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// The scope's first load sends the checkout-init-failed log; a refresh does not.
@available(iOS 15.0, *)
@MainActor
final class DefaultCheckoutScopeInitFailureTests: XCTestCase {

    private var sut: DefaultCheckoutScope!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
    }

    override func tearDown() async throws {
        sut = nil
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_init_whenSetupFails_reportsTheInitFailureOnce() async throws {
        // Given — no container, so setup fails before any tracker exists
        var reported: [PrimerError] = []
        sut = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator()),
            reportInitFailure: { reported.append($0) }
        )

        // When
        let state = try await awaitValue(sut.state, matching: {
            if case .failure = $0 { return true }
            return false
        })

        // Then
        guard case let .failure(error, _) = state else { return XCTFail("Expected .failure, got \(state)") }
        XCTAssertEqual(error.errorId, "invalid-architecture")
        XCTAssertEqual(reported.map(\.diagnosticsId), [error.diagnosticsId])
    }

    func test_reload_whenSetupFails_doesNotReportAnInitFailure() async throws {
        // Given
        var reported = 0
        sut = try await settledScope(reportInitFailure: { _ in reported += 1 })
        guard case .ready = sut.currentState else { return XCTFail("Expected the first load to reach .ready, got \(sut.currentState)") }
        XCTAssertEqual(reported, 0)
        await DIContainer.clearContainer()

        // When
        await sut.reload()

        // Then
        guard case let .failure(error, _) = sut.currentState else { return XCTFail("Expected .failure, got \(sut.currentState)") }
        XCTAssertEqual(error.errorId, "invalid-architecture")
        XCTAssertEqual(reported, 0)
    }

    func test_dismissWhileLoading_whenSetupFails_reportsNoInitFailure() async throws {
        // Given - no container, so the setup that runs after the dismissal fails
        var reported: [PrimerError] = []
        sut = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator()),
            reportInitFailure: { reported.append($0) }
        )

        // When - before the setup task runs
        sut.onDismiss()
        // why: the failed setup leaves no state to await, so give its task time to run
        try await Task.sleep(nanoseconds: 300_000_000)

        // Then
        XCTAssertEqual(sut.currentState, .dismissed)
        XCTAssertTrue(reported.isEmpty, "Reported \(reported)")
    }

    /// A card session, so the first load reaches `.ready`, with the failure sender injected.
    private func settledScope(reportInitFailure: @escaping (PrimerError) -> Void) async throws -> DefaultCheckoutScope {
        SDKSessionHelper.setUp()
        let container = try await ContainerTestHelpers.createTestContainer(apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration)
        await DIContainer.setContainer(container)
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(paymentHandling: .auto, uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator()),
            reportInitFailure: reportInitFailure
        )
        _ = try await awaitValue(scope.state, matching: { $0 != .initializing })
        return scope
    }
}

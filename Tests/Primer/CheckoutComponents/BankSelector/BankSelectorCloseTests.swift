//
//  BankSelectorCloseTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// A closed checkout stops a Dot Pay payment at its next step, so it never opens the bank page, polls or resumes.
@available(iOS 15.0, *)
@MainActor
final class BankSelectorCloseTests: XCTestCase {

    private let repository = MockWebRedirectRepository()
    private let actions = MockClientSessionActionsModule()
    private var integrationType: PrimerSDKIntegrationType?

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        integrationType = PrimerInternal.shared.sdkIntegrationType
        PrimerInternal.shared.sdkIntegrationType = .checkoutComponents
        let settings = PrimerSettings(paymentMethodOptions: PrimerPaymentMethodOptions(urlScheme: "testapp://payment"))
        DependencyContainer.register(settings as PrimerSettingsProtocol)
    }

    override func tearDown() async throws {
        PrimerInternal.shared.sdkIntegrationType = integrationType
        DependencyContainer.register(PrimerSettings() as PrimerSettingsProtocol)
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_closeBeforeThePaymentIsCreated_neverOpensThePage() async throws {
        let checkoutScope = try await makeCheckoutScope()
        let scope = makeBankSelectorScope(checkoutScope)
        // The checkout closes while the method is being selected, before the payment exists.
        actions.onSelectPaymentMethod = { await scope.checkoutDidClose() }

        scope.selectBank(MockBankSelectorRepository.banks[0])

        try await assertTheRunStopped(checkoutScope)
        XCTAssertEqual(repository.tokenizeCallCount, 0)
        XCTAssertEqual(repository.openWebAuthCallCount, 0)
    }

    func test_closeWhileThePageIsOpen_closesItAndNeverPolls() async throws {
        let checkoutScope = try await makeCheckoutScope()
        let scope = makeBankSelectorScope(checkoutScope)
        repository.onOpenWebAuthentication = { await scope.checkoutDidClose() }

        scope.selectBank(MockBankSelectorRepository.banks[0])

        try await assertTheRunStopped(checkoutScope)
        // Cancelling the run does not end the page's wait; the repository closes the page.
        XCTAssertEqual(repository.cancelPollingCallCount, 1)
        XCTAssertEqual(repository.pollCallCount, 0)
        XCTAssertEqual(repository.resumePaymentCallCount, 0)
    }

    func test_closeWhileAPollIsInFlight_doesNotResumeWhenItCompletes() async throws {
        let checkoutScope = try await makeCheckoutScope()
        let scope = makeBankSelectorScope(checkoutScope)
        // The checkout closes while a poll request that then answers COMPLETE is in flight.
        repository.onPollForCompletion = { await scope.checkoutDidClose() }

        scope.selectBank(MockBankSelectorRepository.banks[0])

        try await assertTheRunStopped(checkoutScope)
        XCTAssertEqual(repository.pollCallCount, 1)
        XCTAssertEqual(repository.resumePaymentCallCount, 0)
    }

    func test_closeButton_beforeThePaymentIsCreated_neverOpensThePage() async throws {
        let checkoutScope = try await makeCheckoutScope()
        let scope = makeBankSelectorScope(checkoutScope)
        actions.onSelectPaymentMethod = { await scope.cancel() }

        scope.selectBank(MockBankSelectorRepository.banks[0])
        // why: asserting that the page never opens, so give the run time to reach it
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(repository.tokenizeCallCount, 0)
        XCTAssertEqual(repository.openWebAuthCallCount, 0)
    }

    // MARK: - Helpers

    private func makeCheckoutScope() async throws -> DefaultCheckoutScope {
        let checkoutScope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator()
        )
        // Without a container the scope's own setup ends in `.failure`; wait so it cannot overwrite the navigation read later.
        _ = try await awaitValue(checkoutScope.navigationStateStream, matching: {
            if case .failure = $0 { true } else { false }
        })
        return checkoutScope
    }

    private func makeBankSelectorScope(_ checkoutScope: DefaultCheckoutScope) -> DefaultBankSelectorScope {
        DefaultBankSelectorScope(
            checkoutScope: checkoutScope,
            interactor: ProcessWebRedirectPaymentInteractorImpl(repository: repository) { [actions] in actions },
            repository: MockBankSelectorRepository(),
            redirectRepository: repository
        )
    }

    /// A stopped run leaves the method, so the checkout is back on the list instead of reporting a payment.
    private func assertTheRunStopped(_ checkoutScope: DefaultCheckoutScope) async throws {
        let deadline = Date().addingTimeInterval(10)
        while checkoutScope.navigationState != .paymentMethodSelection, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(checkoutScope.navigationState, .paymentMethodSelection)
    }
}

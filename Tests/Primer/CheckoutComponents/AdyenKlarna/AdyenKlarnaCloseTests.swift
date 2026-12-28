//
//  AdyenKlarnaCloseTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// A closed checkout stops an Adyen Klarna payment at its next step, so it creates no payment, opens no page,
/// does not poll and does not resume. The host tests close the presenter's sheet and the modal from the app, which
/// reach the payment only through the close hook. The test host never shows a presented controller, so they host
/// the checkout in a window.
@available(iOS 15.0, *)
@MainActor
final class AdyenKlarnaCloseTests: XCTestCase {

    private let repository = MockAdyenKlarnaRepository()
    private let actions = MockClientSessionActionsModule()
    private let page = NetworkSelectionGate()
    private let repositories = KlarnaRepositoryFactory()
    private let option = AdyenKlarnaPaymentOption(id: "pay_now", name: "Pay now")
    private var integrationType: PrimerSDKIntegrationType?
    private var window: UIWindow?

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        integrationType = PrimerInternal.shared.sdkIntegrationType
        PrimerInternal.shared.sdkIntegrationType = .checkoutComponents
    }

    override func tearDown() async throws {
        await page.release()
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        PrimerInternal.shared.sdkIntegrationType = integrationType
        // A closed checkout clears the container from a task of its own, so let it run before the next test.
        try await Task.sleep(nanoseconds: 100_000_000)
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_closeBeforeThePaymentIsCreated_createsNoPayment() async throws {
        let (checkoutScope, scope) = try await makeScopes()
        // The checkout closes while the method is being selected, before the payment exists.
        actions.onSelectPaymentMethod = { await scope.checkoutDidClose() }

        scope.selectOption(option)

        try await assertTheRunStopped(checkoutScope)
        XCTAssertEqual(repository.tokenizeCallCount, 0)
        XCTAssertEqual(repository.openWebAuthCallCount, 0)
    }

    func test_closeWhileThePaymentIsCreated_neverOpensThePage() async throws {
        let (checkoutScope, scope) = try await makeScopes()
        repository.onTokenize = { await scope.checkoutDidClose() }

        scope.selectOption(option)

        try await assertTheRunStopped(checkoutScope)
        XCTAssertEqual(repository.openWebAuthCallCount, 0)
    }

    func test_closeWhileThePageIsOpen_neverPolls() async throws {
        let (checkoutScope, scope) = try await makeScopes()
        repository.onOpenWebAuthentication = { await scope.checkoutDidClose() }

        scope.selectOption(option)

        try await assertTheRunStopped(checkoutScope)
        XCTAssertEqual(repository.pollCallCount, 0)
        XCTAssertEqual(repository.resumePaymentCallCount, 0)
    }

    func test_closeWhileAPollIsInFlight_doesNotResumeWhenItCompletes() async throws {
        let (checkoutScope, scope) = try await makeScopes()
        // The checkout closes while a poll request that then answers COMPLETE is in flight.
        repository.onPollForCompletion = { await scope.checkoutDidClose() }

        scope.selectOption(option)

        try await assertTheRunStopped(checkoutScope)
        XCTAssertEqual(repository.cancelPollingCallCount, 1)
        XCTAssertEqual(repository.resumePaymentCallCount, 0)
    }

    func test_presenterSheetClosing_whileThePageIsOpen_neverPolls() async throws {
        let (checkout, checkoutScope) = try await makeCheckoutOnTheKlarnaPage()
        show(PrimerSwiftUIBridgeViewController(swiftUIView: checkout))
        try await Task.sleep(nanoseconds: 200_000_000)

        window?.isHidden = true
        window?.rootViewController = nil
        try await assertNoPollAfterThePage(checkoutScope)
    }

    // The app keeps the sheet's controller, so only the close probe stops the payment.
    func test_modalCheckoutSheetClosing_whileThePageIsOpen_neverPolls() async throws {
        let (checkout, checkoutScope) = try await makeCheckoutOnTheKlarnaPage()
        let sheet = ClosingSheet(content: UIHostingController(rootView: checkout))
        show(sheet)
        try await Task.sleep(nanoseconds: 200_000_000)

        sheet.close()
        try await assertNoPollAfterThePage(checkoutScope)
    }

    // The container builds a new repository on each resolve, so the close must reach the one the payment runs on.
    func test_scopeTheContainerBuilt_closeWhileThePageIsOpen_reachesTheRepositoryThePaymentRunsOn() async throws {
        let (_, scope) = try await makeScopesThroughTheContainer()
        scope.selectOption(option)
        try await waitForHeldSelections(1, on: page)

        scope.checkoutDidClose()

        XCTAssertEqual(repositories.made.count, 1, "The scope and the payment use different repositories")
        XCTAssertEqual(repositories.running?.cancelPollingCallCount, 1)
    }

    // MARK: - Helpers

    /// Builds the scope as the checkout does, from a container that makes a new repository on each resolve.
    private func makeScopesThroughTheContainer(navigator: CheckoutNavigator? = nil) async throws -> (DefaultCheckoutScope, DefaultAdyenKlarnaScope) {
        let container = try await ContainerTestHelpers.createTestContainer()
        _ = try await container.register(AdyenKlarnaRepository.self).asTransient().with { [repositories, page] _ in
            repositories.make { $0.onOpenWebAuthentication = { await page.wait() } }
        }
        // As the SDK registers it, so the old wiring resolves a repository of its own for the interactor.
        _ = try await container.register(ProcessAdyenKlarnaPaymentInteractor.self).asTransient().with { resolver in
            try await ProcessAdyenKlarnaPaymentInteractorImpl(repository: resolver.resolve(AdyenKlarnaRepository.self))
        }
        let checkoutScope = try await makeCheckoutScope(navigator: navigator)
        let created = try await AdyenKlarnaPaymentMethod.createScope(checkoutScope: checkoutScope, diContainer: container)
        let scope = try XCTUnwrap(created as? DefaultAdyenKlarnaScope)
        checkoutScope.paymentMethodScopeCache[scope.paymentMethodType] = scope
        checkoutScope.updateNavigationState(.paymentMethodSelection)
        checkoutScope.updateNavigationState(.paymentMethod(scope.paymentMethodType))
        return (checkoutScope, scope)
    }

    private func makeCheckoutScope(navigator: CheckoutNavigator?) async throws -> DefaultCheckoutScope {
        let checkoutScope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: navigator ?? CheckoutNavigator()
        )
        // Without a container the scope's own setup ends in `.failure`; wait so it cannot overwrite the navigation read later.
        _ = try await awaitValue(checkoutScope.navigationStateStream, matching: {
            if case .failure = $0 { true } else { false }
        })
        return checkoutScope
    }

    private func makeScopes(navigator: CheckoutNavigator? = nil) async throws -> (DefaultCheckoutScope, DefaultAdyenKlarnaScope) {
        let checkoutScope = try await makeCheckoutScope(navigator: navigator)
        let scope = DefaultAdyenKlarnaScope(
            checkoutScope: checkoutScope,
            interactor: ProcessAdyenKlarnaPaymentInteractorImpl(repository: repository) { [actions] in actions },
            repository: repository
        )
        checkoutScope.paymentMethodScopeCache[scope.paymentMethodType] = scope
        checkoutScope.updateNavigationState(.paymentMethodSelection)
        checkoutScope.updateNavigationState(.paymentMethod(scope.paymentMethodType))
        return (checkoutScope, scope)
    }

    /// A checkout whose Adyen Klarna payment waits on the open Klarna page.
    private func makeCheckoutOnTheKlarnaPage() async throws -> (InternalCheckout, DefaultCheckoutScope) {
        let navigator = CheckoutNavigator(coordinator: CheckoutCoordinator())
        let (checkoutScope, scope) = try await makeScopesThroughTheContainer(navigator: navigator)
        scope.selectOption(option)
        try await waitForHeldSelections(1, on: page)
        let checkout = InternalCheckout(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            theme: PrimerCheckoutTheme(),
            navigator: navigator,
            presentationContext: .direct,
            integrationType: .uiKit,
            handlers: CheckoutHandlers(onBeforePaymentCreate: nil, onShippingAddressChange: nil, onShippingOptionChange: nil),
            onCompletion: nil,
            checkoutScope: checkoutScope
        )
        return (checkout, checkoutScope)
    }

    private func assertNoPollAfterThePage(_ checkoutScope: DefaultCheckoutScope, line: UInt = #line) async throws {
        try await Task.sleep(nanoseconds: 300_000_000)
        await page.release()
        try await waitUntil { checkoutScope.navigationState != .processing }

        let running = try XCTUnwrap(repositories.running, line: line)
        XCTAssertGreaterThan(running.cancelPollingCallCount, 0, "The close did not reach the repository the payment runs on", line: line)
        XCTAssertEqual(running.pollCallCount, 0, "Klarna polled after the checkout closed", line: line)
        XCTAssertEqual(running.resumePaymentCallCount, 0, line: line)
    }

    /// A stopped run leaves the method, so the checkout is back on the list instead of reporting a payment.
    private func assertTheRunStopped(_ checkoutScope: DefaultCheckoutScope, line: UInt = #line) async throws {
        try await waitUntil { checkoutScope.navigationState == .paymentMethodSelection }
        XCTAssertEqual(checkoutScope.navigationState, .paymentMethodSelection, line: line)
    }

    private func show(_ root: UIViewController) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = root
        window.isHidden = false
        self.window = window
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

/// Makes a new repository on each resolve, as the SDK's transient registration does, and keeps every one it made.
@available(iOS 15.0, *)
private final class KlarnaRepositoryFactory {
    private(set) var made: [MockAdyenKlarnaRepository] = []

    /// The repository the payment runs on: the one that opened the Klarna page.
    var running: MockAdyenKlarnaRepository? { made.first { $0.openWebAuthCallCount > 0 } }

    func make(_ configure: (MockAdyenKlarnaRepository) -> Void) -> MockAdyenKlarnaRepository {
        let repository = MockAdyenKlarnaRepository()
        configure(repository)
        made.append(repository)
        return repository
    }
}

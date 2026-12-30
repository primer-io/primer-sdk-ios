//
//  ContainerTestHelpers.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
enum ContainerTestHelpers {

    static func createTestContainer(
        apiConfiguration: PrimerAPIConfiguration? = nil,
        analyticsInteractor: (any CheckoutComponentsAnalyticsInteractorProtocol)? = nil
    ) async throws -> Container {
        let container = Container()

        // Register mock ConfigurationService
        let mockConfig = MockConfigurationService.withDefaultConfiguration()
        mockConfig.apiConfiguration = apiConfiguration
        _ = try await container.register(ConfigurationService.self)
            .asSingleton()
            .with { _ in mockConfig }

        // Register mock AccessibilityAnnouncementService
        _ = try await container.register(AccessibilityAnnouncementService.self)
            .asSingleton()
            .with { _ in
                await MainActor.run {
                    DefaultAccessibilityAnnouncementService(publisher: MockUIAccessibilityNotificationPublisher())
                }
            }

        // Register mock AnalyticsInteractor — callers that need to inspect tracked events pass
        // their own `MockTrackingAnalyticsInteractor`; others get the no-op default.
        let analytics = analyticsInteractor ?? MockAnalyticsInteractor()
        _ = try await container.register(CheckoutComponentsAnalyticsInteractorProtocol.self)
            .asSingleton()
            .with { _ in analytics }

        return container
    }

    /// Clears `DIContainer.shared` so registrations and singleton instances from one test do not leak into the next.
    /// Call in both `setUp` and `tearDown` of any test class that writes into `DIContainer.shared`.
    @MainActor
    static func resetSharedContainer() async {
        // A scope left paying by an earlier test would hold the client token against every later checkout.
        CheckoutSDKInitializer.latestScope = nil
        await DIContainer.clearContainer()
    }

    @MainActor
    static func createMockCheckoutScope() async -> DefaultCheckoutScope {
        let navigator = CheckoutNavigator(coordinator: CheckoutCoordinator())
        let settings = PrimerSettings(
            paymentHandling: .auto,
            paymentMethodOptions: PrimerPaymentMethodOptions()
        )
        return DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: settings,
            navigator: navigator
        )
    }

    /// Creates a `DefaultCheckoutScope` that has already finished its async init (state = `.ready` or `.failure`).
    /// Use when a test depends on downstream code awaiting `checkoutScope.state` — without this, the scope may still
    /// be in `.initializing` when the test asserts, causing flakes.
    ///
    /// Installs a fresh minimal test container as `DIContainer.shared` so the scope's init can actually run.
    /// The test may later swap the container via `DIContainer.setContainer(_:)`; the scope's stored state survives.
    @MainActor
    static func createSettledCheckoutScope(
        isReplaced: @escaping @MainActor () -> Bool = { false }
    ) async throws -> DefaultCheckoutScope {
        let container = try await createTestContainer()
        await DIContainer.setContainer(container)

        let navigator = CheckoutNavigator(coordinator: CheckoutCoordinator())
        let settings = PrimerSettings(
            paymentHandling: .auto,
            paymentMethodOptions: PrimerPaymentMethodOptions(),
            uiOptions: PrimerUIOptions(isInitScreenEnabled: false)
        )
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: settings,
            navigator: navigator,
            isReplaced: isReplaced
        )

        // Drain the state stream until the scope exits `.initializing`. Bounded by a generous timeout
        // so a broken init doesn't hang the suite forever.
        let deadline = Date().addingTimeInterval(5)
        for await state in scope.state {
            switch state {
            case .initializing:
                if Date() > deadline { return scope }
                continue
            default:
                return scope
            }
        }
        return scope
    }

    /// Like ``createSettledCheckoutScope()`` but settles at `.ready` rather than racing to a
    /// `.failure(missingConfiguration)`: it installs a global SDK configuration carrying a payment
    /// method, so the scope's load path returns a non-empty list and reaches `.ready`. Use for tests
    /// that drive the checkout `state` and need the scope quiescent (no stray terminal) before
    /// injecting their own outcome. Pair with `SDKSessionHelper.tearDown()` to clear global config.
    @MainActor
    static func createReadyCheckoutScope(
        analyticsInteractor: (any CheckoutComponentsAnalyticsInteractorProtocol)? = nil
    ) async throws -> DefaultCheckoutScope {
        SDKSessionHelper.setUp()
        let container = try await createTestContainer(
            apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration,
            analyticsInteractor: analyticsInteractor
        )
        await DIContainer.setContainer(container)

        let navigator = CheckoutNavigator(coordinator: CheckoutCoordinator())
        let settings = PrimerSettings(
            paymentHandling: .auto,
            paymentMethodOptions: PrimerPaymentMethodOptions(),
            uiOptions: PrimerUIOptions(isInitScreenEnabled: false)
        )
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: settings,
            navigator: navigator
        )

        let deadline = Date().addingTimeInterval(5)
        for await state in scope.state {
            switch state {
            case .initializing:
                if Date() > deadline { return scope }
                continue
            default:
                return scope
            }
        }
        return scope
    }
}

@available(iOS 15.0, *)
@MainActor
extension XCTestCase {
    /// Selecting starts only what the session offers, and Apple Pay and PayPal only with their settings.
    func offer(_ methods: CheckoutPaymentMethod..., on scope: DefaultCheckoutScope) {
        scope.availablePaymentMethods = methods.map { InternalPaymentMethod(id: $0.id, type: $0.type, name: $0.name) }
        let options = PrimerPaymentMethodOptions(
            urlScheme: "testapp://payment",
            applePayOptions: PrimerApplePayOptions(merchantIdentifier: "merchant.test", merchantName: nil)
        )
        DependencyContainer.register(PrimerSettings(paymentMethodOptions: options) as PrimerSettingsProtocol)
        addTeardownBlock { DependencyContainer.register(PrimerSettings() as PrimerSettingsProtocol) }
    }
}

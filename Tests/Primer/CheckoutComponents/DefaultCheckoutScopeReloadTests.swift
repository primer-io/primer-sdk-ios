//
//  DefaultCheckoutScopeReloadTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

// MARK: - DefaultCheckoutScope reload & idempotency Tests

@available(iOS 15.0, *)
@MainActor
final class DefaultCheckoutScopeReloadTests: XCTestCase {

    private var sut: DefaultCheckoutScope!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        PrimerInternal.shared.currentIdempotencyKey = nil
    }

    override func tearDown() async throws {
        sut = nil
        PrimerInternal.shared.currentIdempotencyKey = nil
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    // MARK: - reload Tests

    func test_reload_clearsPaymentMethodScopeCache() async throws {
        // Given a settled scope with a stale sentinel scope cached.
        sut = try await ContainerTestHelpers.createSettledCheckoutScope()
        sut.paymentMethodScopeCache["STALE"] = MockCardFormScope(enableLogging: false)
        XCTAssertNotNil(sut.paymentMethodScopeCache["STALE"])

        // When
        await sut.reload()

        // Then — the sentinel is gone; reload rebuilds the cache from the registry.
        XCTAssertNil(sut.paymentMethodScopeCache["STALE"])
    }

    func test_reload_rebuildsCachedPaymentMethodSelection() async throws {
        // Given — force creation of the selection scope so it is cached.
        sut = try await ContainerTestHelpers.createSettledCheckoutScope()
        let before = sut.paymentMethodSelection

        // When
        await sut.reload()

        // Then — the cached selection scope is rebuilt as a fresh instance.
        let after = sut.paymentMethodSelection
        XCTAssertFalse(before === after)
    }

    func test_reload_resetsAvailablePaymentMethods() async throws {
        // Given
        sut = try await ContainerTestHelpers.createSettledCheckoutScope()
        sut.availablePaymentMethods = [
            InternalPaymentMethod(id: "pm_1", type: TestData.PaymentMethodTypes.card, name: TestData.PaymentMethodNames.cardName)
        ]

        // When
        await sut.reload()

        // Then — reload re-runs the load path; with the mock config (no payment methods) it ends empty.
        XCTAssertTrue(sut.availablePaymentMethods.isEmpty)
    }

    // Regression: a failed setup reported itself, then loading ran on and reported a second failure.
    func test_reload_whenSetupFails_reportsOneFailure() async throws {
        // Given
        sut = try await ContainerTestHelpers.createSettledCheckoutScope()
        var failures = 0
        let observer = Task { [sut] in
            // The stream replays the settled scope's own state first; only what reload emits counts.
            for await state in sut!.state.dropFirst() {
                if case .failure = state { failures += 1 }
            }
        }
        defer { observer.cancel() }
        try await Task.sleep(nanoseconds: 50_000_000)
        await DIContainer.clearContainer()

        // When
        await sut.reload()
        try await Task.sleep(nanoseconds: 300_000_000)

        // Then
        XCTAssertEqual(failures, 1)
    }

    func test_canRetryPayment_isFalseUntilAPaymentStarts() async throws {
        // Given
        sut = try await ContainerTestHelpers.createSettledCheckoutScope()
        XCTAssertFalse(sut.canRetryPayment)

        // When
        sut.startProcessing(payingWith: nil)

        // Then
        XCTAssertTrue(sut.canRetryPayment)
    }

    func test_reload_concurrentCall_isIgnoredByReentrancyGuard() async throws {
        // Given
        sut = try await ContainerTestHelpers.createSettledCheckoutScope()
        sut.paymentMethodScopeCache["STALE"] = MockCardFormScope(enableLogging: false)

        // When — fire two reloads concurrently; the reentrancy guard drops the overlapping one.
        async let first: Void = sut.reload()
        async let second: Void = sut.reload()
        _ = await (first, second)

        // Then — completes cleanly and the cache reset still holds (no crash, no stale entry).
        XCTAssertNil(sut.paymentMethodScopeCache["STALE"])
    }

    // MARK: - Idempotency fallback Tests

    func test_invokeBeforePaymentCreate_noCallback_usesIdempotencyKeyProvider() async throws {
        // Given — no imperative handler, but a declarative provider.
        sut = await ContainerTestHelpers.createMockCheckoutScope()
        sut.onBeforePaymentCreate = nil
        sut.idempotencyKeyProvider = { "declarative-key" }

        // When
        try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card)

        // Then — the provider's key flows into the shared idempotency slot.
        XCTAssertEqual(PrimerInternal.shared.currentIdempotencyKey, "declarative-key")
    }

    func test_invokeBeforePaymentCreate_noCallbackNoProvider_clearsIdempotencyKey() async throws {
        // Given — neither imperative handler nor provider.
        sut = await ContainerTestHelpers.createMockCheckoutScope()
        sut.onBeforePaymentCreate = nil
        sut.idempotencyKeyProvider = nil
        PrimerInternal.shared.currentIdempotencyKey = "stale"

        // When
        try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card)

        // Then — the slot is reset to nil (provider returned nil).
        XCTAssertNil(PrimerInternal.shared.currentIdempotencyKey)
    }

    func test_invokeBeforePaymentCreate_imperativeContinueKey_winsOverProvider() async throws {
        // Given — both an imperative handler returning a key and a declarative provider.
        sut = await ContainerTestHelpers.createMockCheckoutScope()
        sut.idempotencyKeyProvider = { "declarative-key" }
        sut.onBeforePaymentCreate = { _, handler in
            handler(PrimerPaymentCreationDecision.continuePaymentCreation(withIdempotencyKey: "imperative-key"))
        }

        // When
        try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card)

        // Then — the imperative decision's key wins; the provider is ignored.
        XCTAssertEqual(PrimerInternal.shared.currentIdempotencyKey, "imperative-key")
    }

    func test_invokeBeforePaymentCreate_imperativeContinueNoKey_fallsBackToProvider() async throws {
        // Given — an imperative handler that continues without a key, plus a declarative provider.
        sut = await ContainerTestHelpers.createMockCheckoutScope()
        sut.idempotencyKeyProvider = { "declarative-key" }
        sut.onBeforePaymentCreate = { _, handler in handler(.continuePaymentCreation()) }

        // When
        try await sut.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card)

        // Then — the provider fills the gap rather than the key being silently dropped.
        XCTAssertEqual(PrimerInternal.shared.currentIdempotencyKey, "declarative-key")
    }

    // MARK: - Single payment method with saved methods

    /// One configured card unless `paymentMethods` says otherwise, and a repository that returns `vaulted` for the shopper.
    private func makeSingleMethodScope(
        vaulted: [PrimerHeadlessUniversalCheckout.VaultedPaymentMethod],
        paymentMethods: [PrimerPaymentMethod]? = nil,
        canPayWithApplePay: Bool = true
    ) async throws -> DefaultCheckoutScope {
        SDKSessionHelper.setUp(withPaymentMethods: paymentMethods)
        let container = try await ContainerTestHelpers.createTestContainer(
            apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration)
        let repository = MockHeadlessRepository()
        repository.vaultedPaymentMethodsToReturn = vaulted
        _ = try await container.register(HeadlessRepository.self).asSingleton().with { _ in repository }
        await DIContainer.setContainer(container)

        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(paymentHandling: .auto, uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator()),
            canPayWithApplePay: { canPayWithApplePay }
        )
        try await withTimeout(3.0) {
            while scope.navigationState == .loading { await Task.yield() }
        }
        return scope
    }

    private func makeVaultedCard() throws -> PrimerHeadlessUniversalCheckout.VaultedPaymentMethod {
        let data = try JSONSerialization.data(withJSONObject: ["last4Digits": "4242"])
        return PrimerHeadlessUniversalCheckout.VaultedPaymentMethod(
            id: "vault_1",
            paymentMethodType: PrimerPaymentMethodType.paymentCard.rawValue,
            paymentInstrumentType: .paymentCard,
            paymentInstrumentData: try JSONDecoder().decode(Response.Body.Tokenization.PaymentInstrumentData.self, from: data),
            analyticsId: "analytics_vault_1"
        )
    }

    func test_singlePaymentMethod_withSavedMethods_staysOnSelection() async throws {
        sut = try await makeSingleMethodScope(vaulted: [makeVaultedCard()])
        defer { SDKSessionHelper.tearDown() }

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertEqual(sut.vaultedPaymentMethods.count, 1)
        // The card form opened from here needs a way back to the saved card.
        XCTAssertEqual(try DefaultCheckoutScope.validated(from: sut).1, .fromPaymentSelection)
    }

    // Inline embedding never shows the splash, so it must not wait for it.
    func test_inlineFlow_withInitScreenEnabled_skipsTheSplashPause() async throws {
        SDKSessionHelper.setUp()
        defer { SDKSessionHelper.tearDown() }
        let container = try await ContainerTestHelpers.createTestContainer(
            apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration)
        await DIContainer.setContainer(container)
        let start = Date()

        sut = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(paymentHandling: .auto, uiOptions: PrimerUIOptions(isInitScreenEnabled: true)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator()),
            isInlineFlow: true
        )
        for await state in sut.state {
            if case .initializing = state { continue }
            break
        }

        XCTAssertLessThan(Date().timeIntervalSince(start), 0.4)
    }

    func test_appearanceMode_forcesTheTokenScheme() {
        XCTAssertEqual(PrimerAppearanceMode.dark.colorScheme(orSystem: .light), .dark)
        XCTAssertEqual(PrimerAppearanceMode.light.colorScheme(orSystem: .dark), .light)
        XCTAssertEqual(PrimerAppearanceMode.system.colorScheme(orSystem: .dark), .dark)
    }

    func test_singlePaymentMethod_withoutSavedMethods_opensTheMethod() async throws {
        sut = try await makeSingleMethodScope(vaulted: [])
        defer { SDKSessionHelper.tearDown() }

        XCTAssertEqual(sut.navigationState, .paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue))
    }

    // Hiding Apple Pay leaves the card as the only method, so the modal opens it.
    func test_applePayAndCard_whenDeviceCannotPayWithApplePay_opensTheCard() async throws {
        sut = try await makeSingleMethodScope(
            vaulted: [],
            paymentMethods: [ApplePayTestData.applePayPaymentMethod, Mocks.PaymentMethods.paymentCardPaymentMethod],
            canPayWithApplePay: false
        )
        defer { SDKSessionHelper.tearDown() }

        let card = PrimerPaymentMethodType.paymentCard.rawValue
        XCTAssertEqual(sut.availablePaymentMethods.map(\.type), [card])
        XCTAssertEqual(sut.navigationState, .paymentMethod(card))
    }
}

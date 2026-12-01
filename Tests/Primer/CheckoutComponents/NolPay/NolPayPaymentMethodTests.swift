//
//  NolPayPaymentMethodTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class NolPayPaymentMethodTests: XCTestCase {

    override func tearDown() async throws {
        PaymentMethodRegistry.shared.reset()
        try await super.tearDown()
    }

    func test_register_addsNolPayToRegistry() {
        PaymentMethodRegistry.shared.reset()

        NolPayPaymentMethod.register()

        XCTAssertTrue(PaymentMethodRegistry.shared.registeredTypes.contains("NOL_PAY"))
    }

    #if !canImport(PrimerNolPaySDK)
        func test_withoutTheModule_isNotLinkedAndHasNoClient() {
            XCTAssertFalse(NolPayPaymentMethod.isSDKLinked)
            XCTAssertNil(NolPayPaymentMethod.makeClient())
        }
    #endif

    func test_checkoutScope_registersNolPayOnlyWhenTheModuleIsLinked() {
        _ = makeCheckoutScope()

        XCTAssertEqual(PaymentMethodRegistry.shared.registeredTypes.contains("NOL_PAY"), NolPayPaymentMethod.isSDKLinked)
    }

    func test_missingWarning_namesTheModuleAndOnlyWhenNolPayIsConfigured() {
        let unlinked = OptionalSDKModule(
            paymentMethodType: "NOL_PAY", isLinked: false, missingWarning: OptionalSDKModule.nolPay.missingWarning
        )

        XCTAssertTrue(OptionalSDKModule.all.contains { $0.paymentMethodType == "NOL_PAY" })
        XCTAssertTrue(OptionalSDKModule.missingWarnings(for: ["NOL_PAY"], modules: [unlinked])[0].contains("pod 'PrimerNolPaySDK'"))
        XCTAssertEqual(OptionalSDKModule.missingWarnings(for: ["PAYMENT_CARD"], modules: [unlinked]), [])
    }

    func test_createScope_usesTheRepositoryFromTheContainer() async throws {
        let container = try await ContainerTestHelpers.createTestContainer()
        let repository = MockNolPayRepository()
        repository.isNFCAvailable = false
        _ = try await container.register(NolPayRepository.self).asTransient().with { _ in repository }

        let scope = try await NolPayPaymentMethod.createScope(checkoutScope: makeCheckoutScope(), diContainer: container)
        scope.start()

        let state = try await awaitFirst(try XCTUnwrap(scope as? DefaultNolPayScope).state)
        XCTAssertEqual(state.step, .nfcUnavailable)
    }

    private func makeCheckoutScope() -> DefaultCheckoutScope {
        DefaultCheckoutScope(clientToken: TestData.Tokens.valid, settings: PrimerSettings(), navigator: CheckoutNavigator())
    }
}

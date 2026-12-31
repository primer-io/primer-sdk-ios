//
//  BankSelectorRegistrationTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// The backend serves Dot Pay as a native method, so it lists only when the bank list registers it.
@available(iOS 15.0, *)
@MainActor
final class BankSelectorRegistrationTests: XCTestCase {

    private let repository = MockBankSelectorRepository()
    private let webRedirectRepository = MockWebRedirectRepository()
    private let dotPay = PrimerPaymentMethod(
        id: "dotpay-config-id",
        implementationType: .nativeSdk,
        type: PrimerPaymentMethodType.adyenDotPay.rawValue,
        name: "Dot Pay",
        processorConfigId: Mocks.Static.Strings.processorConfigId,
        surcharge: nil,
        options: nil,
        displayMetadata: nil
    )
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

    func test_launch_withCardIdealAndDotPay_listsDotPay() async throws {
        sut = try await makeSettledScope(paymentMethods: [
            Mocks.PaymentMethods.paymentCardPaymentMethod,
            Mocks.PaymentMethods.adyenIDealPaymentMethod,
            dotPay
        ])

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertTrue(sut.availablePaymentMethods.map(\.type).contains(dotPay.type))
    }

    func test_launch_withOnlyDotPay_opensTheBankList() async throws {
        sut = try await makeSettledScope(paymentMethods: [dotPay])

        await waitUntil { self.repository.fetchBanksCallCount > 0 }
        XCTAssertEqual(sut.navigationState, .paymentMethod(dotPay.type))
        XCTAssertEqual(repository.fetchBanksCallCount, 1)
        XCTAssertEqual(repository.lastPaymentMethodType, dotPay.type)
        XCTAssertEqual(webRedirectRepository.tokenizeCallCount, 0)
    }

    func test_checkoutClose_closesTheBankPageThroughThePaymentsRepository() async throws {
        sut = try await makeSettledScope(paymentMethods: [dotPay])
        await waitUntil { self.repository.fetchBanksCallCount > 0 }

        sut.checkoutDidClose()

        XCTAssertEqual(webRedirectRepository.cancelPollingCallCount, 1)
    }

    private func makeSettledScope(paymentMethods: [PrimerPaymentMethod]) async throws -> DefaultCheckoutScope {
        SDKSessionHelper.setUp(withPaymentMethods: paymentMethods)
        let container = try await ContainerTestHelpers.createTestContainer(
            apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration
        )
        _ = try await container.register(WebRedirectRepository.self)
            .asSingleton()
            .with { [webRedirectRepository] _ in webRedirectRepository }
        _ = try await container.register(BankSelectorRepository.self)
            .asSingleton()
            .with { [repository] _ in repository }
        await DIContainer.setContainer(container)

        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        await waitUntil { if case .initializing = scope.currentState { false } else { true } }
        return scope
    }

    private func waitUntil(
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async {
        for _ in 0 ..< 200 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out waiting for the condition", file: file, line: line)
    }
}

//
//  CardFormIdleCancelDetectionTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// A cancel the card form ignores leaves the form on screen, so it must keep BIN and network detection running.
@available(iOS 15.0, *)
@MainActor
final class CardFormIdleCancelDetectionTests: XCTestCase {

    private let detection = MockCardNetworkDetectionInteractor()
    private let selectionGate = NetworkSelectionGate()
    private let binData = PrimerBinData(
        preferred: PrimerCardNetwork(network: .visa),
        alternatives: [PrimerCardNetwork(network: .cartesBancaires)],
        status: .complete,
        firstDigits: "401234"
    )

    func test_cancel_ofAnIdleFormWhileAnotherMethodWaitsOnTheMerchant_keepsDetectionRunning() async throws {
        try await withCardForm { checkoutScope, scope in
            var decide: ((PrimerPaymentCreationDecision) -> Void)?
            checkoutScope.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
            let otherPayment = Task { try await checkoutScope.invokeBeforePaymentCreate(paymentMethodType: PrimerPaymentMethodType.payPal.rawValue) }
            _ = try await awaitValue(checkoutScope.isAwaitingPaymentDecisionStream, equalTo: true)
            scope.autoSelectDetectedNetwork(CardNetwork.visa.rawValue)
            try await waitForHeldSelections(1, on: selectionGate)

            scope.cancel()
            selectionGate.release()
            await waitUntil("the held network select is sent") { detection.selectNetworkCallCount == 1 }
            detection.emitBinData(binData)
            await waitUntil("BIN data reaches the form") { scope.structuredState.binData === binData }
            detection.emitNetworks([.visa, .cartesBancaires])
            await waitUntil("detected networks reach the form") { scope.structuredState.availableNetworks.count == 2 }

            XCTAssertEqual(checkoutScope.currentNavigationState, .paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue))
            decide?(.continuePaymentCreation())
            _ = await otherPayment.result
        }
    }

    func test_cancel_thatLeavesTheForm_stopsDetection() async throws {
        try await withCardForm { checkoutScope, scope in
            detection.emitBinData(binData)
            detection.emitNetworks([.visa, .cartesBancaires])
            await waitUntil("detection reaches the form") {
                scope.structuredState.binData === binData && scope.structuredState.availableNetworks.count == 2
            }

            scope.cancel()
            detection.emitBinData(PrimerBinData(preferred: PrimerCardNetwork(network: .masterCard), alternatives: [], status: .complete, firstDigits: "552266"))
            detection.emitNetworks([.masterCard])
            for _ in 0 ..< 100 { await Task.yield() }

            XCTAssertEqual(checkoutScope.currentNavigationState, .paymentMethodSelection)
            XCTAssertTrue(scope.structuredState.binData === binData)
            XCTAssertEqual(scope.structuredState.availableNetworks.map(\.network), [.visa, .cartesBancaires])
        }
    }

    private func waitUntil(_ what: String, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Timed out waiting until \(what)") }
            await Task.yield()
        }
    }

    private func withCardForm(_ body: (DefaultCheckoutScope, DefaultCardFormScope) async throws -> Void) async throws {
        let container = try await ContainerTestHelpers.createTestContainer()
        try await DIContainer.withContainer(container) {
            let checkoutScope = try await makeSettledCheckoutScope()
            checkoutScope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue))
            let scope = DefaultCardFormScope(
                checkoutScope: checkoutScope,
                presentationContext: .fromPaymentSelection,
                processCardPaymentInteractor: MockProcessCardPaymentInteractor(),
                validateInputInteractor: MockValidateInputInteractor(),
                cardNetworkDetectionInteractor: detection,
                analyticsInteractor: MockAnalyticsInteractor(),
                configurationService: MockConfigurationService.withDefaultConfiguration()
            )
            scope.waitForNetworkSelection = selectionGate.wait
            try await body(checkoutScope, scope)
            selectionGate.release()
        }
    }
}

//
//  CardFormNetworkPickWhileLoadingTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// Without the status sheet the form stays on screen during the payment, so its network picker stays reachable.
@available(iOS 15.0, *)
@MainActor
final class CardFormNetworkPickWhileLoadingTests: XCTestCase {

    func test_selectCardNetwork_whileTheFormIsLoading_changesNothingAndSendsNothing() async throws {
        let container = try await ContainerTestHelpers.createTestContainer()

        try await DIContainer.withContainer(container) {
            let detection = MockCardNetworkDetectionInteractor()
            let gate = NetworkSelectionGate()
            let scope = DefaultCardFormScope(
                checkoutScope: await ContainerTestHelpers.createMockCheckoutScope(),
                processCardPaymentInteractor: MockProcessCardPaymentInteractor(),
                cardNetworkDetectionInteractor: detection,
                configurationService: MockConfigurationService.withDefaultConfiguration()
            )
            scope.waitForNetworkSelection = gate.wait
            let session = PrimerCardFormSession(scope: scope)
            detection.emitNetworks([.visa, .cartesBancaires])
            try await releaseSelections(afterHolding: 1, on: gate)
            try await withTimeout(2.0) {
                while detection.selectNetworkCallCount < 1 { await Task.yield() }
            }

            scope.structuredState.isLoading = true
            session.selectCardNetwork(PrimerCardNetwork(network: .cartesBancaires))
            for _ in 0 ..< 20 { await Task.yield() }

            XCTAssertEqual(scope.structuredState.selectedNetwork?.network, .visa)
            XCTAssertEqual(gate.heldCount, 0)
            XCTAssertEqual(detection.selectNetworkCallCount, 1)
            gate.release()
        }
    }
}

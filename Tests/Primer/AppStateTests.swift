//
//  AppStateTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import XCTest

final class AppStateTests: XCTestCase {

    func test_apiConfiguration_survivesConcurrentSetGetAndClear() {
        let previous = AppState.current
        DependencyContainer.register(AppState() as AppStateProtocol)
        defer { DependencyContainer.register(previous) }
        PrimerAPIConfigurationModule.clientToken = MockAppState.mockClientToken
        XCTAssertTrue(AppState.current is AppState)
        XCTAssertNotNil(PrimerAPIConfigurationModule.clientToken)

        let lock = NSLock()
        var unexpectedReads = 0
        DispatchQueue.concurrentPerform(iterations: 6000) { index in
            switch index % 3 {
            case 0: PrimerAPIConfigurationModule.apiConfiguration = makeConfiguration()
            case 1: PrimerAPIConfigurationModule.apiConfiguration = nil
            default:
                let config = PrimerAPIConfigurationModule.apiConfiguration
                if config != nil, config?.paymentMethods?.first?.type != "KLARNA" {
                    lock.withLock { unexpectedReads += 1 }
                }
            }
        }

        XCTAssertEqual(unexpectedReads, 0)
        let final = PrimerAPIConfigurationModule.apiConfiguration
        XCTAssertTrue(final == nil || final?.coreUrl == "core_url")

        PrimerAPIConfigurationModule.apiConfiguration = makeConfiguration()
        XCTAssertEqual(PrimerAPIConfigurationModule.apiConfiguration?.paymentMethods?.map(\.type), ["KLARNA", "PAYPAL"])
        PrimerAPIConfigurationModule.apiConfiguration = nil
        XCTAssertNil(PrimerAPIConfigurationModule.apiConfiguration)
    }

    // Fresh payment methods each time, so a racing write frees what a read is copying.
    private func makeConfiguration() -> PrimerAPIConfiguration {
        PrimerAPIConfiguration(
            coreUrl: "core_url",
            pciUrl: "pci_url",
            binDataUrl: "bindata_url",
            assetsUrl: "assets_url",
            clientSession: nil,
            paymentMethods: ["KLARNA", "PAYPAL"].map {
                PrimerPaymentMethod(id: $0, implementationType: .nativeSdk, type: $0, name: $0, processorConfigId: nil, surcharge: nil, options: nil, displayMetadata: nil)
            },
            primerAccountId: nil,
            keys: nil,
            checkoutModules: nil
        )
    }
}

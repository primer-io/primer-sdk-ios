//
//  MockCardNetworkDetectionInteractor.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK

@available(iOS 15.0, *)
final class MockCardNetworkDetectionInteractor: CardNetworkDetectionInteractor {

    private(set) var detectNetworksCallCount = 0
    private(set) var selectNetworkCallCount = 0
    private(set) var lastSelectedNetwork: CardNetwork?
    private(set) var lastDetectedNumber: String?

    private var networkStreamPair = AsyncStream<[CardNetwork]>.makeStream()
    private var binStreamPair = AsyncStream<PrimerBinData>.makeStream()
    private var didHandOutNetworkStream = false
    private var didHandOutBinStream = false

    /// Like the real repository, every access after the first returns a fresh stream, because a stream
    /// ends for good once its consumer is cancelled.
    var networkDetectionStream: AsyncStream<[CardNetwork]> {
        if didHandOutNetworkStream {
            networkStreamPair.continuation.finish()
            networkStreamPair = AsyncStream<[CardNetwork]>.makeStream()
        }
        didHandOutNetworkStream = true
        return networkStreamPair.stream
    }

    var binDataStream: AsyncStream<PrimerBinData> {
        if didHandOutBinStream {
            binStreamPair.continuation.finish()
            binStreamPair = AsyncStream<PrimerBinData>.makeStream()
        }
        didHandOutBinStream = true
        return binStreamPair.stream
    }

    /// Drives the network-detection stream so tests can simulate co-badge BIN emissions on demand.
    func emitNetworks(_ networks: [CardNetwork]) {
        networkStreamPair.continuation.yield(networks)
    }

    func emitBinData(_ binData: PrimerBinData) {
        binStreamPair.continuation.yield(binData)
    }

    func detectNetworks(for cardNumber: String) async {
        detectNetworksCallCount += 1
        lastDetectedNumber = cardNumber
    }

    func selectNetwork(_ network: CardNetwork) async {
        selectNetworkCallCount += 1
        lastSelectedNetwork = network
    }

    func reset() {
        detectNetworksCallCount = 0
        selectNetworkCallCount = 0
        lastSelectedNetwork = nil
        lastDetectedNumber = nil
    }
}

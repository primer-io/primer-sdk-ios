//
//  PrimerSwiftUIBridgeViewControllerTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import SwiftUI
import XCTest

@available(iOS 15.0, *)
@MainActor
final class PrimerSwiftUIBridgeViewControllerTests: XCTestCase {

    func test_closedBridge_isReleasedWithItsCheckout() async throws {
        // Given
        weak var bridge: PrimerSwiftUIBridgeViewController?
        do {
            let controller = PrimerSwiftUIBridgeViewController(swiftUIView: Text("Checkout"))
            controller.loadViewIfNeeded()
            bridge = controller
        }

        // When - nothing outside holds it any more, as after the presenter dismissed it
        try await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertNil(bridge)
    }

    func test_hostedView_readsItsBridge() async throws {
        // Given
        let probe = BridgeProbe()
        let bridge = PrimerSwiftUIBridgeViewController(swiftUIView: BridgeReader(probe: probe))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))

        // When
        window.rootViewController = bridge
        window.isHidden = false
        try await Task.sleep(nanoseconds: 200_000_000)

        // Then
        XCTAssertTrue(probe.controller === bridge)
        window.isHidden = true
    }
}

private final class BridgeProbe {
    weak var controller: PrimerSwiftUIBridgeViewController?
}

@available(iOS 15.0, *)
private struct BridgeReader: View {
    let probe: BridgeProbe
    @Environment(\.bridgeController) private var bridgeController

    var body: some View {
        Color.clear.onAppear { probe.controller = bridgeController }
    }
}

//
//  CheckoutScopeObserverNavigationTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// A checkout pushed onto a merchant's `NavigationStack(path:)` must stay there. A stack of its own nested in
/// the merchant's pops it, and the merchant's next path change then crashes in SwiftUI.
@available(iOS 16.0, *)
@MainActor
final class CheckoutScopeObserverNavigationTests: XCTestCase {

    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        DependencyContainer.register(PrimerSettings() as PrimerSettingsProtocol)
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_checkoutPushedOnAMerchantTypedPath_staysOnScreen() async throws {
        let scope = try await makeScope()
        let model = MerchantPathModel()
        let host = UIHostingController(rootView: MerchantTypedPathStack(scope: scope, model: model))
        show(host)

        model.path = [1]
        let appeared = Date().addingTimeInterval(10)
        while !model.appeared, Date() < appeared {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        // In the app the pop came 1-2 s after the push.
        try await Task.sleep(nanoseconds: 2_500_000_000)

        XCTAssertTrue(model.appeared, "The checkout was never pushed")
        XCTAssertFalse(model.disappeared, "The checkout popped itself off the merchant's stack")
    }

    private func show(_ host: UIViewController) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.isHidden = false
        self.window = window
    }

    /// The scope's own setup ends in `.failure` without a container, so it settles before the push.
    private func makeScope() async throws -> DefaultCheckoutScope {
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        let settled = Date().addingTimeInterval(10)
        while scope.navigationState == .loading, Date() < settled {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        return scope
    }
}

@MainActor
private final class MerchantPathModel: ObservableObject {
    @Published var path: [Int] = []
    var appeared = false
    var disappeared = false
}

@available(iOS 16.0, *)
private struct MerchantTypedPathStack: View {
    let scope: DefaultCheckoutScope
    @ObservedObject var model: MerchantPathModel

    var body: some View {
        NavigationStack(path: $model.path) {
            Text("Merchant root")
                .navigationDestination(for: Int.self) { _ in
                    CheckoutScopeObserver(scope: scope, onCompletion: nil)
                        .onAppear { model.appeared = true }
                        .onDisappear { model.disappeared = true }
                }
        }
    }
}

//
//  ProcessingSheetDismissalTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// The checkout's sheet keeps the shopper from swiping away a payment that cannot be stopped.
/// The lock lands on the presented controller, so these tests present real sheets.
@available(iOS 15.0, *)
@MainActor
final class ProcessingSheetDismissalTests: XCTestCase {

    private var window: UIWindow?

    override func tearDown() async throws {
        window?.rootViewController?.dismiss(animated: false)
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        try await super.tearDown()
    }

    func test_inlineSheet_whileProcessing_cannotBeSwipedAway() async throws {
        let scope = try await makeScope()
        let host = show(InlineFlowHost(scope: scope))
        scope.updateNavigationState(.processing)

        let isModal = try await presentedSheetIsModal(from: host)

        XCTAssertTrue(isModal)
    }

    func test_inlineSheet_onAMethodScreenBeforePay_canBeSwipedAway() async throws {
        let scope = try await makeScope()
        let host = show(InlineFlowHost(scope: scope))
        scope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue))

        let isModal = try await presentedSheetIsModal(from: host)

        XCTAssertFalse(isModal)
    }

    func test_inlineSheet_onTheErrorScreen_canBeSwipedAway() async throws {
        let scope = try await makeScope()
        let host = show(InlineFlowHost(scope: scope))
        scope.updateNavigationState(.failure(PrimerError.invalidValue(key: "test", value: nil, reason: nil)))

        let isModal = try await presentedSheetIsModal(from: host)

        XCTAssertFalse(isModal)
    }

    func test_merchantSheet_withANavigationView_whileProcessing_cannotBeSwipedAway() async throws {
        let model = MerchantSheetModel()
        let host = try await show(MerchantNavigationSheet(scope: makeScope(), model: model))

        let isModal = try await presentedSheetIsModal(from: host)
        // A later update inside the sheet must not hand the swipe back.
        model.title = "Updated"
        try await Task.sleep(nanoseconds: 500_000_000)

        XCTAssertTrue(isModal)
        XCTAssertEqual(host.presentedViewController?.isModalInPresentation, true)
    }

    func test_merchantSheet_withANavigationView_whileTheGateWaits_cannotBeSwipedAway() async throws {
        let scope = try await makeScope()
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        scope.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        let gate = Task { try await scope.invokeBeforePaymentCreate(paymentMethodType: PrimerPaymentMethodType.paymentCard.rawValue) }
        let host = show(MerchantNavigationSheet(scope: scope, model: MerchantSheetModel(isProcessing: false)))

        let isModal = try await presentedSheetIsModal(from: host)
        decide?(.abortPaymentCreation())
        _ = try? await gate.value

        XCTAssertTrue(isModal)
    }

    func test_merchantSheet_withANavigationView_afterProcessing_canBeSwipedAway() async throws {
        let model = MerchantSheetModel()
        let host = try await show(MerchantNavigationSheet(scope: makeScope(), model: model))
        _ = try await presentedSheetIsModal(from: host)

        model.isProcessing = false
        try await Task.sleep(nanoseconds: 500_000_000)

        XCTAssertEqual(host.presentedViewController?.isModalInPresentation, false)
    }

    func test_releasedLock_keepsASheetThatWasAlreadyModal() async throws {
        let model = MerchantSheetModel()
        let host = try await show(MerchantNavigationSheet(scope: makeScope(), model: model))
        _ = try await presentedSheetIsModal(from: host, alreadyModal: true)

        model.isProcessing = false
        try await Task.sleep(nanoseconds: 500_000_000)

        XCTAssertEqual(host.presentedViewController?.isModalInPresentation, true)
    }

    /// The scope's own setup ends in `.failure` without a container, so it settles before a test sets its state.
    private func makeScope() async throws -> DefaultCheckoutScope {
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        let settled = Date().addingTimeInterval(2)
        while scope.navigationState == .loading, Date() < settled {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        return scope
    }

    private func show(_ view: some View) -> UIViewController {
        let host = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.isHidden = false
        self.window = window
        return host
    }

    /// The test host runs no presentation transition, so the sheet's view goes on screen by hand.
    private func presentedSheetIsModal(from host: UIViewController, alreadyModal: Bool = false) async throws -> Bool {
        let presented = Date().addingTimeInterval(2)
        while host.presentedViewController == nil, Date() < presented {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let sheet = try XCTUnwrap(host.presentedViewController)
        if alreadyModal { sheet.isModalInPresentation = true }
        window?.addSubview(sheet.view)
        sheet.view.frame = window?.bounds ?? .zero
        let settled = Date().addingTimeInterval(1.5)
        while !sheet.isModalInPresentation, Date() < settled {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        // A value that flips back would let the shopper swipe after all.
        try await Task.sleep(nanoseconds: 500_000_000)
        return sheet.isModalInPresentation
    }
}

@MainActor
private final class MerchantSheetModel: ObservableObject {
    @Published var title = "Checkout"
    @Published var isProcessing: Bool

    init(isProcessing: Bool = true) {
        self.isProcessing = isProcessing
    }
}

/// A merchant's sheet that wraps the checkout in its own `NavigationView`, as every Debug App demo does.
@available(iOS 15.0, *)
private struct MerchantNavigationSheet: View {
    let scope: DefaultCheckoutScope
    @ObservedObject var model: MerchantSheetModel

    var body: some View {
        Color.clear.sheet(isPresented: .constant(true)) {
            NavigationView {
                Text(model.title)
                    .navigationTitle(model.title)
                    .modifier(PaymentSwipeLock(scope: scope, isProcessing: model.isProcessing))
            }
        }
    }
}

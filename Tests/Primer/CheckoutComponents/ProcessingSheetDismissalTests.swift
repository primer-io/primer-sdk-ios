//
//  ProcessingSheetDismissalTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// The checkout's sheet follows the merchant's `dismissalMechanism` and keeps the shopper from swiping
/// away a payment that cannot be stopped. The lock lands on the presented controller, so these tests
/// present real sheets.
@available(iOS 15.0, *)
@MainActor
final class ProcessingSheetDismissalTests: XCTestCase {

    private var window: UIWindow?
    private let methodScreen = CheckoutNavigationState.paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue)
    private let failure = CheckoutNavigationState.failure(PrimerError.invalidValue(key: "test", value: nil, reason: nil))

    override func tearDown() async throws {
        window?.rootViewController?.dismiss(animated: false)
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        // A rendered `PrimerCheckout` sets up the shared containers.
        DependencyContainer.register(PrimerSettings() as PrimerSettingsProtocol)
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_inlineSheet_withGestures_canBeSwipedAway() async throws {
        let isModal = try await inlineMethodSheetIsModal(dismissalMechanism: [.gestures])

        XCTAssertFalse(isModal)
    }

    func test_inlineSheet_withGesturesAndCloseButton_canBeSwipedAway() async throws {
        let isModal = try await inlineMethodSheetIsModal(dismissalMechanism: [.gestures, .closeButton])

        XCTAssertFalse(isModal)
    }

    func test_inlineSheet_withCloseButtonOnly_cannotBeSwipedAway() async throws {
        let isModal = try await inlineMethodSheetIsModal(dismissalMechanism: [.closeButton])

        XCTAssertTrue(isModal)
    }

    func test_inlineSheet_withNoMechanism_cannotBeSwipedAway() async throws {
        let isModal = try await inlineMethodSheetIsModal(dismissalMechanism: [])

        XCTAssertTrue(isModal)
    }

    func test_inlineSheet_withCloseButtonOnly_staysLockedThroughThePayment() async throws {
        let modality = try await sheetModality(dismissalMechanism: [.closeButton]) { InlineFlowHost(scope: $0) }

        XCTAssertEqual(modality, [true, true, true, true])
    }

    func test_inlineSheet_withGestures_locksOnlyWhileProcessing() async throws {
        let modality = try await sheetModality(dismissalMechanism: [.gestures]) { InlineFlowHost(scope: $0) }

        XCTAssertEqual(modality, [false, true, false, false])
    }

    func test_modalCheckout_withGestures_canBeSwipedAway() async throws {
        let isModal = try await modalCheckoutIsModal(dismissalMechanism: [.gestures])

        XCTAssertFalse(isModal)
    }

    func test_modalCheckout_withGesturesAndCloseButton_canBeSwipedAway() async throws {
        let isModal = try await modalCheckoutIsModal(dismissalMechanism: [.gestures, .closeButton])

        XCTAssertFalse(isModal)
    }

    func test_modalCheckout_withCloseButtonOnly_cannotBeSwipedAway() async throws {
        let isModal = try await modalCheckoutIsModal(dismissalMechanism: [.closeButton])

        XCTAssertTrue(isModal)
    }

    func test_modalCheckout_withNoMechanism_cannotBeSwipedAway() async throws {
        let isModal = try await modalCheckoutIsModal(dismissalMechanism: [])

        XCTAssertTrue(isModal)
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
        let host = try await show(MerchantNavigationSheet(scope: makeProcessingScope(), model: model))

        let isModal = try await presentedSheetIsModal(from: host)
        // A later update inside the sheet must not hand the swipe back.
        model.title = "Updated"
        try await Task.sleep(nanoseconds: 500_000_000)

        XCTAssertTrue(isModal)
        XCTAssertEqual(host.presentedViewController?.isModalInPresentation, true)
    }

    func test_merchantSheet_withANavigationView_whileTheGateWaits_withoutGestures_cannotBeSwipedAway() async throws {
        let scope = try await makeScope(dismissalMechanism: [.closeButton])
        let decide = try await waitAtTheGate(scope)
        let host = show(MerchantNavigationSheet(scope: scope, model: MerchantSheetModel()))

        let isModal = try await presentedSheetIsModal(from: host)
        decide?(.abortPaymentCreation())

        XCTAssertTrue(isModal)
    }

    // The swipe closes the checkout, which drops the decision.
    func test_merchantSheet_withANavigationView_whileTheGateWaits_withGestures_canBeSwipedAway() async throws {
        let scope = try await makeScope(dismissalMechanism: [.gestures])
        let decide = try await waitAtTheGate(scope)
        let host = show(MerchantNavigationSheet(scope: scope, model: MerchantSheetModel()))

        let isModal = try await presentedSheetIsModal(from: host)

        XCTAssertTrue(scope.isAwaitingPaymentDecision)
        XCTAssertFalse(isModal)
        decide?(.abortPaymentCreation())
    }

    func test_inlineSheet_whileTheGateWaits_withoutGestures_cannotBeSwipedAway() async throws {
        let scope = try await makeScope(dismissalMechanism: [.closeButton])
        let host = show(InlineFlowHost(scope: scope))
        scope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue))
        let decide = try await waitAtTheGate(scope)

        let isModal = try await presentedSheetIsModal(from: host)
        decide?(.abortPaymentCreation())

        XCTAssertTrue(isModal)
    }

    // The swipe returns to the merchant's layout, which drops the decision.
    func test_inlineSheet_whileTheGateWaits_withGestures_canBeSwipedAway() async throws {
        let scope = try await makeScope(dismissalMechanism: [.gestures])
        let host = show(InlineFlowHost(scope: scope))
        scope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue))
        let decide = try await waitAtTheGate(scope)

        let isModal = try await presentedSheetIsModal(from: host)

        XCTAssertTrue(scope.isAwaitingPaymentDecision)
        XCTAssertFalse(isModal)
        decide?(.abortPaymentCreation())
    }

    func test_merchantSheet_withANavigationView_afterProcessing_canBeSwipedAway() async throws {
        let scope = try await makeProcessingScope()
        let host = show(MerchantNavigationSheet(scope: scope, model: MerchantSheetModel()))
        _ = try await presentedSheetIsModal(from: host)

        scope.updateNavigationState(failure)
        try await Task.sleep(nanoseconds: 500_000_000)

        XCTAssertEqual(host.presentedViewController?.isModalInPresentation, false)
    }

    func test_releasedLock_keepsASheetThatWasAlreadyModal() async throws {
        let scope = try await makeProcessingScope()
        let host = show(MerchantNavigationSheet(scope: scope, model: MerchantSheetModel()))
        _ = try await presentedSheetIsModal(from: host, alreadyModal: true)

        scope.updateNavigationState(failure)
        try await Task.sleep(nanoseconds: 500_000_000)

        XCTAssertEqual(host.presentedViewController?.isModalInPresentation, true)
    }

    func test_merchantSheet_withCloseButtonOnly_staysLockedThroughThePayment() async throws {
        let modality = try await sheetModality(dismissalMechanism: [.closeButton]) {
            MerchantNavigationSheet(scope: $0, model: MerchantSheetModel())
        }

        XCTAssertEqual(modality, [true, true, true, true])
    }

    func test_merchantSheet_withGestures_locksOnlyWhileProcessing() async throws {
        let modality = try await sheetModality(dismissalMechanism: [.gestures]) {
            MerchantNavigationSheet(scope: $0, model: MerchantSheetModel())
        }

        XCTAssertEqual(modality, [false, true, false, false])
    }

    // The merchant shows the payment, so a decline, its retry and the success open no SDK sheet.
    func test_inlineHost_withoutPaymentStatusSheet_processingAndOutcomesPresentNothing() async throws {
        let scope = try await makeScope()
        scope.updateNavigationState(.paymentMethodSelection)
        let host = show(InlineFlowHost(scope: scope, showsPaymentStatusSheet: false))
        let attempts: [CheckoutNavigationState] = [
            .processing,
            .failure(PrimerError.invalidValue(key: "test", value: nil, reason: nil)),
            .processing,
            .success(PaymentResult(paymentId: "pay_1", status: .success))
        ]

        for state in attempts {
            scope.updateNavigationState(state)
            let sheet = try await presentedSheet(from: host, within: 0.5)
            XCTAssertNil(sheet, "\(state)")
        }

        // A screen that needs the shopper still opens the sheet.
        scope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue))
        let sheet = try await presentedSheet(from: host, within: 2)
        XCTAssertNotNil(sheet)
    }

    // Closing an open sheet mid-payment would send the scope back to the merchant's list.
    func test_inlineHost_withoutPaymentStatusSheet_keepsAnOpenSheetUntilTheOutcome() async throws {
        let scope = try await makeScope()
        scope.updateNavigationState(.paymentMethodSelection)
        let host = show(InlineFlowHost(scope: scope, showsPaymentStatusSheet: false))
        scope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue))
        let presented = try await presentedSheet(from: host, within: 2)
        let sheet = try XCTUnwrap(presented)
        let states: [CheckoutNavigationState] = [.processing, .failure(PrimerError.invalidValue(key: "test", value: nil, reason: nil))]

        for state in states {
            scope.updateNavigationState(state)
            try await Task.sleep(nanoseconds: 500_000_000)
            XCTAssertTrue(host.presentedViewController === sheet, "\(state)")
            XCTAssertEqual(scope.navigationState, state)
        }
    }

    // With no sheet to close, the outcome itself has to return navigation to the merchant's list,
    // or Back in the next sheet pops to a route nothing handles and the sheet stays.
    func test_inlineHost_withoutPaymentStatusSheet_backInASheetOpenedAfterAFailure_returnsToTheList() async throws {
        try await assertBackReturnsToTheList(fromASheetOpenedAfter: .failure(PrimerError.invalidValue(key: "test", value: nil, reason: nil)))
    }

    func test_inlineHost_withoutPaymentStatusSheet_backInASheetOpenedAfterASuccess_returnsToTheList() async throws {
        try await assertBackReturnsToTheList(fromASheetOpenedAfter: .success(PaymentResult(paymentId: "pay_1", status: .success)))
    }

    // The host closes its sheet on `.paymentMethodSelection`, but this test window never runs a sheet dismissal.
    private func assertBackReturnsToTheList(fromASheetOpenedAfter outcome: CheckoutNavigationState) async throws {
        let scope = try await makeScope()
        scope.updateNavigationState(.paymentMethodSelection)
        let host = show(InlineFlowHost(scope: scope, showsPaymentStatusSheet: false))
        scope.updateNavigationState(.processing)
        try await Task.sleep(nanoseconds: 300_000_000)
        scope.updateNavigationState(outcome)
        try await waitUntil(within: 2) { scope.navigationState == .paymentMethodSelection }
        XCTAssertEqual(scope.navigationState, .paymentMethodSelection, "after \(outcome)")

        scope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue))
        let sheet = try await presentedSheet(from: host, within: 2)
        XCTAssertNotNil(sheet)
        scope.checkoutNavigator.navigateBack()
        try await waitUntil(within: 2) { scope.navigationState == .paymentMethodSelection }

        XCTAssertEqual(scope.navigationState, .paymentMethodSelection, "after Back")
    }

    private func inlineMethodSheetIsModal(dismissalMechanism: [DismissalMechanism]) async throws -> Bool {
        let scope = try await makeScope(dismissalMechanism: dismissalMechanism)
        let host = show(InlineFlowHost(scope: scope))
        scope.updateNavigationState(methodScreen)

        return try await presentedSheetIsModal(from: host)
    }

    /// Reads the sheet on the method screen, while processing, on the error screen and back on the method screen.
    private func sheetModality<Host: View>(
        dismissalMechanism: [DismissalMechanism],
        host makeHost: (DefaultCheckoutScope) -> Host
    ) async throws -> [Bool] {
        let scope = try await makeScope(dismissalMechanism: dismissalMechanism)
        let host = show(makeHost(scope))
        scope.updateNavigationState(methodScreen)
        let sheet = try await presentedSheet(from: host)

        var modality = try await [settledModality(of: sheet)]
        for state in [CheckoutNavigationState.processing, failure, methodScreen] {
            scope.updateNavigationState(state)
            try await modality.append(settledModality(of: sheet))
        }
        return modality
    }

    /// The test token fails the SDK setup, so the checkout stays on its own screens without a scope.
    private func modalCheckoutIsModal(dismissalMechanism: [DismissalMechanism]) async throws -> Bool {
        let settings = PrimerSettings(uiOptions: PrimerUIOptions(dismissalMechanism: dismissalMechanism))
        let host = show(Color.clear.sheet(isPresented: .constant(true)) {
            PrimerCheckout(clientToken: TestData.Tokens.valid, primerSettings: settings)
        })

        return try await presentedSheetIsModal(from: host)
    }

    /// The scope's own setup ends in `.failure` without a container, so it settles before a test sets its state.
    private func makeScope(dismissalMechanism: [DismissalMechanism] = [.gestures]) async throws -> DefaultCheckoutScope {
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(dismissalMechanism: dismissalMechanism)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        let settled = Date().addingTimeInterval(2)
        while scope.navigationState == .loading, Date() < settled {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        return scope
    }

    private func makeProcessingScope() async throws -> DefaultCheckoutScope {
        let scope = try await makeScope()
        scope.updateNavigationState(.processing)
        return scope
    }

    /// Starts a card payment's gate and returns the merchant's decision handler once the gate waits.
    private func waitAtTheGate(_ scope: DefaultCheckoutScope) async throws -> ((PrimerPaymentCreationDecision) -> Void)? {
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        scope.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        Task { try await scope.invokeBeforePaymentCreate(paymentMethodType: PrimerPaymentMethodType.paymentCard.rawValue) }
        _ = try await awaitValue(scope.isAwaitingPaymentDecisionStream, equalTo: true)
        return decide
    }

    private func show(_ view: some View) -> UIViewController {
        let host = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.isHidden = false
        self.window = window
        return host
    }

    private func presentedSheet(from host: UIViewController, within seconds: TimeInterval) async throws -> UIViewController? {
        try await waitUntil(within: seconds) { host.presentedViewController != nil }
        return host.presentedViewController
    }

    private func waitUntil(within seconds: TimeInterval, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private func presentedSheetIsModal(from host: UIViewController, alreadyModal: Bool = false) async throws -> Bool {
        try await settledModality(of: presentedSheet(from: host, alreadyModal: alreadyModal))
    }

    /// The test host runs no presentation transition, so the sheet's view goes on screen by hand.
    private func presentedSheet(from host: UIViewController, alreadyModal: Bool = false) async throws -> UIViewController {
        let presented = Date().addingTimeInterval(2)
        while host.presentedViewController == nil, Date() < presented {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let sheet = try XCTUnwrap(host.presentedViewController)
        if alreadyModal { sheet.isModalInPresentation = true }
        window?.addSubview(sheet.view)
        sheet.view.frame = window?.bounds ?? .zero
        return sheet
    }

    private func settledModality(of sheet: UIViewController) async throws -> Bool {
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
                    .modifier(PaymentSwipeLock(scope: scope, dismissalMechanism: scope.dismissalMechanism))
            }
        }
    }
}

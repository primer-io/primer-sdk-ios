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
/// away a payment that cannot be stopped, but not a wait for the shopper's app. The lock lands on the
/// presented controller, so these tests present real sheets.
@available(iOS 15.0, *)
@MainActor
final class ProcessingSheetDismissalTests: XCTestCase {

    private var window: UIWindow?
    private let methodScreen = CheckoutNavigationState.paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue)
    private let failure = CheckoutNavigationState.failure(PrimerError.invalidValue(key: "test", value: nil, reason: nil))
    private var interactor: MockProcessFormRedirectPaymentInteractor!

    override func setUp() async throws {
        try await super.setUp()
        interactor = MockProcessFormRedirectPaymentInteractor()
        interactor.shouldCallOnPollingStarted = true
        interactor.shouldHold = true
    }

    override func tearDown() async throws {
        interactor.release()
        interactor = nil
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

    // Apple Pay after authorization and ACH after the mandate complete on their own screen, not the processing one.

    func test_modal_whileApplePayOrAchCompletes_cannotBeSwipedAway() async throws {
        let scope = try await makeScope()
        let host = showModal(scope)
        scope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.applePay.rawValue))
        scope.isCompletingPayment = true

        let isModal = try await presentedSheetIsModal(from: host)

        XCTAssertTrue(isModal)
    }

    func test_modal_onAMethodScreenBeforePay_canBeSwipedAway() async throws {
        let scope = try await makeScope()
        let host = showModal(scope)
        scope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.applePay.rawValue))

        let isModal = try await presentedSheetIsModal(from: host)

        XCTAssertFalse(isModal)
    }

    // Inline the session stays, so the outcome still arrives after a swipe.
    func test_inlineSheet_whileApplePayOrAchCompletes_canBeSwipedAway() async throws {
        let scope = try await makeScope()
        let host = show(InlineFlowHost(scope: scope))
        scope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.stripeAch.rawValue))
        scope.isCompletingPayment = true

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

    // MARK: - Waiting for the shopper's app, as the Drop-in's pending screen

    func test_inlineSheet_whileTheShopperApprovesInTheirApp_canBeSwipedAway() async throws {
        let scope = try await makeScope()
        let host = show(InlineFlowHost(scope: scope))
        _ = try await startBlikWait(in: scope, interactor: interactor)

        let isModal = try await presentedSheetIsModal(from: host)

        XCTAssertFalse(isModal)
    }

    func test_inlineSheet_afterThePollCompletes_cannotBeSwipedAway() async throws {
        interactor.shouldHoldResume = true
        let scope = try await makeScope()
        let host = show(InlineFlowHost(scope: scope))
        let methodScope = try await startBlikWait(in: scope, interactor: interactor)
        interactor.release()
        _ = try await awaitValue(methodScope.state, matching: { $0.status == .submitting })

        let isModal = try await presentedSheetIsModal(from: host)

        XCTAssertTrue(isModal)
    }

    // Without `.gestures` the merchant keeps the swipe off, as the Drop-in does.

    func test_inlineSheet_whileTheShopperApproves_withCloseButtonOnly_cannotBeSwipedAway() async throws {
        let scope = try await makeScope(dismissalMechanism: [.closeButton])
        let host = show(InlineFlowHost(scope: scope))
        _ = try await startBlikWait(in: scope, interactor: interactor)

        let isModal = try await presentedSheetIsModal(from: host)

        XCTAssertTrue(isModal)
    }

    func test_inlineSheet_whileTheShopperApproves_withNoDismissal_cannotBeSwipedAway() async throws {
        let scope = try await makeScope(dismissalMechanism: [])
        let host = show(InlineFlowHost(scope: scope))
        _ = try await startBlikWait(in: scope, interactor: interactor)

        let isModal = try await presentedSheetIsModal(from: host)

        XCTAssertTrue(isModal)
    }

    // The test host never finishes presenting a sheet, so a swipe of the inline sheet cannot run here.
    // What it stops is covered in `FormRedirectExternalCompletionTests`.

    func test_inlineSheet_approvalDuringTheClose_resumesNothingAndLeavesTheMethod() async throws {
        // Given - the sheet's content never renders in a presented sheet here, so it is hosted directly
        let scope = try await makeScope()
        let sheet = show(InlineFlowHost(scope: scope).makeSheetContent(for: .processing))
        _ = try await startBlikWait(in: scope, interactor: interactor)

        // When - the swipe starts and the shopper approves in their app before the sheet's onDismiss runs
        try await closeObserver(in: sheet).onWillClose()
        interactor.release()
        // why: asserting that the payment does not resume, so give the run time to reach the resume
        try await Task.sleep(nanoseconds: 100_000_000)

        // Then - onDismiss still finds the wait, so it leaves the method, and nothing resumes after it
        XCTAssertTrue(scope.endExternalCompletionWait(), "onDismiss would keep the method while the payment resumes")
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(scope.navigationState, .processing, "The payment resumed although the sheet closed")
    }

    // The modal's root view sets the lock on the controller that hosts it, which the merchant's sheet presents.

    func test_modal_beforeTheWait_cannotBeSwipedAway() async throws {
        interactor.shouldCallOnPollingStarted = false
        let scope = try await makeScope()
        let host = showModal(scope)
        _ = try await startBlikWait(in: scope, interactor: interactor)

        let isModal = try await presentedSheetIsModal(from: host)

        XCTAssertTrue(isModal)
    }

    func test_modal_whileTheShopperApprovesInTheirApp_canBeSwipedAway() async throws {
        let scope = try await makeScope()
        let host = showModal(scope)
        _ = try await startBlikWait(in: scope, interactor: interactor)

        let isModal = try await presentedSheetIsModal(from: host)

        XCTAssertFalse(isModal)
    }

    func test_modal_whileTheShopperApproves_withCloseButtonOnly_cannotBeSwipedAway() async throws {
        let scope = try await makeScope(dismissalMechanism: [.closeButton])
        let host = showModal(scope)
        _ = try await startBlikWait(in: scope, interactor: interactor)

        let isModal = try await presentedSheetIsModal(from: host)

        XCTAssertTrue(isModal)
    }

    func test_modal_whileTheShopperApproves_withNoDismissal_cannotBeSwipedAway() async throws {
        let scope = try await makeScope(dismissalMechanism: [])
        let host = showModal(scope)
        _ = try await startBlikWait(in: scope, interactor: interactor)

        let isModal = try await presentedSheetIsModal(from: host)

        XCTAssertTrue(isModal)
    }

    // A swipe that starts as the poll completes must find the sheet locked, while SwiftUI renders the lock only a pass later.

    func test_modal_pollCompletingAsTheSwipeStarts_isLockedInThatStep() async throws {
        let scope = try await makeScope()

        let isModal = try await isModalAsThePollCompletes(in: showModal(scope), scope: scope)

        XCTAssertEqual(isModal, true)
    }

    func test_inlineSheet_pollCompletingAsTheSwipeStarts_isLockedInThatStep() async throws {
        let scope = try await makeScope()

        let isModal = try await isModalAsThePollCompletes(in: show(InlineFlowHost(scope: scope)), scope: scope)

        XCTAssertEqual(isModal, true)
    }

    func test_modal_resumeFailingAfterTheLock_leavesTheErrorScreenSwipeable() async throws {
        interactor.shouldHoldResume = true
        let scope = try await makeScope()
        let host = showModal(scope)
        let methodScope = try await startBlikWait(in: scope, interactor: interactor)
        let sheet = try await presentedSheet(from: host)
        interactor.release()
        _ = try await awaitValue(methodScope.state, matching: { $0.status == .submitting })
        let isModalWhileResuming = try await settledModality(of: sheet)
        interactor.executeResult = .failure(TestError.unknown)

        interactor.release()
        _ = try await awaitValue(scope.navigationStateStream, matching: { if case .failure = $0 { true } else { false } })
        let isModal = try await settledModality(of: sheet)

        XCTAssertTrue(isModalWhileResuming)
        XCTAssertFalse(isModal)
    }

    // The lock follows the coordinator in each step it navigates, with no SwiftUI render in between, as when the
    // outcome lands before SwiftUI renders the resume's lock.

    func test_lock_followsTheProcessingScreenInEachStep() async throws {
        let coordinator = CheckoutCoordinator()
        let (_, sheet) = try await showLock(following: coordinator)
        var modality: [Bool] = []

        coordinator.navigate(to: .processing)
        modality.append(sheet.isModalInPresentation)
        coordinator.showExternalCompletionWait()
        modality.append(sheet.isModalInPresentation)
        coordinator.showExternalCompletionWait(false)
        modality.append(sheet.isModalInPresentation)
        coordinator.handlePaymentFailure(PrimerError.invalidValue(key: "test", value: nil, reason: nil))
        modality.append(sheet.isModalInPresentation)

        XCTAssertEqual(modality, [true, false, true, false])
    }

    func test_lock_leavingTheProcessingScreen_keepsTheLockSwiftUIHolds() async throws {
        let coordinator = CheckoutCoordinator()
        let (lock, sheet) = try await showLock(following: coordinator)
        coordinator.navigate(to: .processing)
        lock.isLocked = true

        coordinator.handlePaymentFailure(PrimerError.invalidValue(key: "test", value: nil, reason: nil))

        XCTAssertTrue(sheet.isModalInPresentation)
    }

    func test_lock_leavingTheProcessingScreen_keepsASheetThatWasAlreadyModal() async throws {
        let coordinator = CheckoutCoordinator()
        let (_, sheet) = try await showLock(following: coordinator, alreadyModal: true)
        coordinator.navigate(to: .processing)

        coordinator.handlePaymentFailure(PrimerError.invalidValue(key: "test", value: nil, reason: nil))

        XCTAssertTrue(sheet.isModalInPresentation)
    }

    // What a closed modal stops and reports is covered with the whole checkout in `ModalCheckoutCloseTests`.

    /// Reads the sheet's lock right after the poll completes, in that main-actor step, once the wait settled swipeable.
    private func isModalAsThePollCompletes(in host: UIViewController, scope: DefaultCheckoutScope) async throws -> Bool? {
        _ = try await startBlikWait(in: scope, interactor: interactor)
        let sheet = try await presentedSheet(from: host)
        // why: SwiftUI renders the swipeable wait a pass after it starts
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertFalse(sheet.isModalInPresentation, "The wait for the shopper's app should be swipeable")
        var isModal: Bool?
        interactor.onPollingCompletedReturned = { isModal = sheet.isModalInPresentation }

        interactor.release()
        let resumed = Date().addingTimeInterval(2)
        while isModal == nil, Date() < resumed {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        return isModal
    }

    /// A lock alone on its sheet, so no SwiftUI lock sets the sheet too.
    private func showLock(
        following coordinator: CheckoutCoordinator,
        alreadyModal: Bool = false
    ) async throws -> (ModalPresentationLock.LockView, UIViewController) {
        let sheet = try await presentedSheet(from: show(Color.clear.sheet(isPresented: .constant(true)) { Color.clear }), alreadyModal: alreadyModal)
        let lock = ModalPresentationLock.LockView()
        sheet.view.addSubview(lock)
        lock.follow(coordinator)
        return (lock, sheet)
    }

    /// SwiftUI adds the observer's controller below the one that hosts the view once it renders.
    private func closeObserver(in host: UIViewController) async throws -> SheetCloseObserver.Controller {
        func find(in controller: UIViewController) -> SheetCloseObserver.Controller? {
            controller as? SheetCloseObserver.Controller ?? controller.children.lazy.compactMap(find).first
        }
        let rendered = Date().addingTimeInterval(2)
        while find(in: host) == nil, Date() < rendered {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        return try XCTUnwrap(find(in: host))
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

    /// A merchant's sheet around the modal flow, wrapped in the same lock as `PrimerCheckout` wraps it.
    private func showModal(_ scope: DefaultCheckoutScope) -> UIViewController {
        show(Color.clear.sheet(isPresented: .constant(true)) {
            CheckoutScopeObserver(scope: scope, onCompletion: nil)
                .modifier(PaymentSwipeLock(scope: scope, dismissalMechanism: scope.dismissalMechanism, locksWhileCompleting: true))
        })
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

    private func settledModality(of controller: UIViewController) async throws -> Bool {
        let settled = Date().addingTimeInterval(1.5)
        while !controller.isModalInPresentation, Date() < settled {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        // A value that flips back would let the shopper swipe after all.
        try await Task.sleep(nanoseconds: 500_000_000)
        return controller.isModalInPresentation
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

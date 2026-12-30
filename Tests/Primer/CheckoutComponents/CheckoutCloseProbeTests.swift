//
//  CheckoutCloseProbeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// The test host never presents or pops with a transition, so a fake container stands in for the one that closes.
@available(iOS 15.0, *)
@MainActor
final class CheckoutCloseProbeTests: XCTestCase {

    private var closes = 0
    /// A parent holds its children, while a child's `parent` is weak.
    private var container: FakeContainer?

    func test_aContainerThatStartsToClose_reportsTheCloseAtOnce() {
        let probe = probe(in: FakeContainer(isBeingDismissed: true))

        probe.viewWillDisappear(true)

        XCTAssertEqual(closes, 1)
    }

    func test_aContainerPoppedFromItsStack_reportsTheClose() {
        let probe = probe(in: FakeContainer(isMovingFromParent: true))

        probe.viewWillDisappear(true)

        XCTAssertEqual(closes, 1)
    }

    /// A real stack, because it shows the pop only by letting the screen go. The app keeps the screen here.
    func test_aScreenPoppedButKeptByTheApp_reportsTheClose() async {
        let screen = UIHostingController(rootView: Color.clear.background(CheckoutCloseProbe { self.closes += 1 }))
        let navigation = UINavigationController()
        navigation.viewControllers = [UIViewController(), screen]
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = navigation
        window.isHidden = false
        try? await Task.sleep(nanoseconds: 300_000_000)

        navigation.popViewController(animated: false)
        try? await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(closes, 1)
        XCTAssertNil(screen.parent)
        window.isHidden = true
    }

    func test_aTabSwitchOrAScreenPushedOver_isNotAClose() {
        let probe = probe(in: FakeContainer())

        probe.viewWillDisappear(true)
        probe.viewDidDisappear(true)

        XCTAssertEqual(closes, 0)
    }

    func test_aSwipeTheShopperDragsBack_isNotAClose() {
        let probe = probe(in: FakeContainer(isBeingDismissed: true, transition: FakeTransition(isCancelled: true)))

        probe.viewWillDisappear(true)

        XCTAssertEqual(closes, 0)
    }

    func test_aSwipeThatEnds_reportsTheClose() {
        let probe = probe(in: FakeContainer(isBeingDismissed: true, transition: FakeTransition(isCancelled: false)))

        probe.viewWillDisappear(true)

        XCTAssertEqual(closes, 1)
    }

    func test_theViewLeavingTheHierarchy_reportsTheCloseAfterSwiftUIRemovedIt() async {
        let probe = probe(in: FakeContainer())

        CheckoutCloseProbe.dismantleUIViewController(probe, coordinator: ())
        XCTAssertEqual(closes, 0)
        await nextRunLoopTurn()

        XCTAssertEqual(closes, 1)
    }

    func test_aCloseThatStartedEarly_isReportedOnce() async {
        let probe = probe(in: FakeContainer(isBeingDismissed: true))

        probe.viewWillDisappear(true)
        CheckoutCloseProbe.dismantleUIViewController(probe, coordinator: ())
        await nextRunLoopTurn()

        XCTAssertEqual(closes, 1)
    }

    func test_aCheckoutPresentedAgainAfterAClose_reportsItsNextClose() {
        let probe = probe(in: FakeContainer(isBeingDismissed: true))

        probe.viewWillDisappear(true)
        probe.viewDidAppear(true)
        probe.viewWillDisappear(true)

        XCTAssertEqual(closes, 2)
    }

    /// Nests the probe one controller below the container, as SwiftUI hosts it inside the container's own controller.
    private func probe(in container: FakeContainer) -> CheckoutCloseProbe.Controller {
        let content = UIViewController()
        let probe = CheckoutCloseProbe.Controller()
        self.container = container
        container.addChild(content)
        content.addChild(probe)
        probe.onClose = { self.closes += 1 }
        return probe
    }

    private func nextRunLoopTurn() async {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    }
}

@available(iOS 15.0, *)
private final class FakeContainer: UIViewController {
    private let dismissing: Bool
    private let popping: Bool
    private let fakeTransition: UIViewControllerTransitionCoordinator?

    init(isBeingDismissed: Bool = false, isMovingFromParent: Bool = false, transition: UIViewControllerTransitionCoordinator? = nil) {
        dismissing = isBeingDismissed
        popping = isMovingFromParent
        fakeTransition = transition
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isBeingDismissed: Bool { dismissing }
    override var isMovingFromParent: Bool { popping }
    override var transitionCoordinator: UIViewControllerTransitionCoordinator? { fakeTransition }
}

/// An interactive swipe that ends at once, cancelled or not, as UIKit does when the shopper lifts the finger.
@MainActor
private final class FakeTransition: NSObject, UIViewControllerTransitionCoordinator {
    let isCancelled: Bool

    init(isCancelled: Bool) {
        self.isCancelled = isCancelled
    }

    func animate(
        alongsideTransition animation: ((UIViewControllerTransitionCoordinatorContext) -> Void)?,
        completion: ((UIViewControllerTransitionCoordinatorContext) -> Void)? = nil
    ) -> Bool {
        completion?(self)
        return true
    }

    func animateAlongsideTransition(
        in view: UIView?,
        animation: ((UIViewControllerTransitionCoordinatorContext) -> Void)?,
        completion: ((UIViewControllerTransitionCoordinatorContext) -> Void)? = nil
    ) -> Bool { false }

    func notifyWhenInteractionEnds(_ handler: @escaping (UIViewControllerTransitionCoordinatorContext) -> Void) {}
    func notifyWhenInteractionChanges(_ handler: @escaping (UIViewControllerTransitionCoordinatorContext) -> Void) {}

    var isAnimated: Bool { true }
    var presentationStyle: UIModalPresentationStyle { .pageSheet }
    var initiallyInteractive: Bool { true }
    var isInterruptible: Bool { false }
    var isInteractive: Bool { true }
    var transitionDuration: TimeInterval { 0 }
    var percentComplete: CGFloat { 0 }
    var completionVelocity: CGFloat { 0 }
    var completionCurve: UIView.AnimationCurve { .linear }
    var containerView: UIView { UIView() }
    var targetTransform: CGAffineTransform { .identity }
    func viewController(forKey key: UITransitionContextViewControllerKey) -> UIViewController? { nil }
    func view(forKey key: UITransitionContextViewKey) -> UIView? { nil }
}

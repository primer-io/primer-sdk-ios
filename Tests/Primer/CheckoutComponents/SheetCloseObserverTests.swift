//
//  SheetCloseObserverTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import UIKit
import XCTest

/// The test host never presents a sheet, so a fake sheet controller stands in for the one UIKit swipes away.
@available(iOS 15.0, *)
@MainActor
final class SheetCloseObserverTests: XCTestCase {

    private var closes = 0
    private var stays = 0
    /// A parent holds its children, while a child's `parent` is weak.
    private var sheet: FakeSheet?

    func test_aSheetThatStartsToClose_reportsTheClose() {
        let observer = observer(in: FakeSheet(isBeingDismissed: true))

        observer.viewWillDisappear(true)

        XCTAssertEqual(closes, 1)
        XCTAssertEqual(stays, 0)
    }

    func test_aScreenPresentedOverTheSheet_isNotAClose() {
        let observer = observer(in: FakeSheet(isBeingDismissed: false))

        observer.viewWillDisappear(true)

        XCTAssertEqual(closes, 0)
    }

    func test_aSwipeTheShopperDragsBack_reportsTheStay() {
        let observer = observer(in: FakeSheet(isBeingDismissed: true, transition: FakeTransition(isCancelled: true)))

        observer.viewWillDisappear(true)

        XCTAssertEqual(closes, 1)
        XCTAssertEqual(stays, 1)
    }

    func test_aSheetThatAppearsAgainWithoutATransition_reportsTheStayOnce() {
        let observer = observer(in: FakeSheet(isBeingDismissed: true))

        observer.viewWillDisappear(true)
        observer.viewDidAppear(true)
        observer.viewDidAppear(true)

        XCTAssertEqual(stays, 1)
    }

    func test_aSwipeDraggedBack_reportsTheStayOnceWhenTheSheetAppearsAgain() {
        let observer = observer(in: FakeSheet(isBeingDismissed: true, transition: FakeTransition(isCancelled: true)))

        observer.viewWillDisappear(true)
        observer.viewDidAppear(true)

        XCTAssertEqual(stays, 1)
    }

    func test_appearingWithoutAClose_reportsNoStay() {
        let observer = observer(in: FakeSheet(isBeingDismissed: false))

        observer.viewDidAppear(true)

        XCTAssertEqual(stays, 0)
    }

    func test_aFinishedClose_reportsNoStay() {
        let observer = observer(in: FakeSheet(isBeingDismissed: true, transition: FakeTransition(isCancelled: false)))

        observer.viewWillDisappear(true)

        XCTAssertEqual(stays, 0)
    }

    /// Nests the observer one controller below the sheet, as SwiftUI hosts it inside the sheet's own controller.
    private func observer(in sheet: FakeSheet) -> SheetCloseObserver.Controller {
        let content = UIViewController()
        let observer = SheetCloseObserver.Controller()
        self.sheet = sheet
        sheet.addChild(content)
        content.addChild(observer)
        observer.onWillClose = { self.closes += 1 }
        observer.onStay = { self.stays += 1 }
        return observer
    }
}

@available(iOS 15.0, *)
private final class FakeSheet: UIViewController {
    private let closing: Bool
    private let fakeTransition: UIViewControllerTransitionCoordinator?

    init(isBeingDismissed: Bool, transition: UIViewControllerTransitionCoordinator? = nil) {
        closing = isBeingDismissed
        fakeTransition = transition
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isBeingDismissed: Bool { closing }
    override var transitionCoordinator: UIViewControllerTransitionCoordinator? { fakeTransition }
}

/// Ends at once, cancelled or not, as UIKit does when the shopper lifts the finger.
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
    var isInteractive: Bool { false }
    var transitionDuration: TimeInterval { 0 }
    var percentComplete: CGFloat { 0 }
    var completionVelocity: CGFloat { 0 }
    var completionCurve: UIView.AnimationCurve { .linear }
    var containerView: UIView { UIView() }
    var targetTransform: CGAffineTransform { .identity }
    func viewController(forKey key: UITransitionContextViewControllerKey) -> UIViewController? { nil }
    func view(forKey key: UITransitionContextViewKey) -> UIView? { nil }
}

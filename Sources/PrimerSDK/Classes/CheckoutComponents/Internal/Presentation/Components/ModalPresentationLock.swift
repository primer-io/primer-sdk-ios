//
//  ModalPresentationLock.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import SwiftUI

/// Keeps the presented controller that hosts this view from being swiped away. It goes through UIKit,
/// because a merchant's `NavigationView` around the checkout drops `interactiveDismissDisabled`.
@available(iOS 15.0, *)
struct ModalPresentationLock: UIViewRepresentable {
  let isLocked: Bool

  func makeUIView(context _: Context) -> LockView {
    let view = LockView()
    view.isUserInteractionEnabled = false
    return view
  }

  func updateUIView(_ view: LockView, context _: Context) {
    view.isLocked = isLocked
  }

  final class LockView: UIView {
    var isLocked = false {
      didSet { update() }
    }

    private weak var lockedController: UIViewController?
    private var wasModal = false

    private var presentedController: UIViewController? {
      var controller = sequence(first: self as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first
      while let parent = controller?.parent { controller = parent }
      return controller?.presentingViewController == nil ? nil : controller
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      update()
    }

    /// Hands back the controller's own setting on release, such as the presenter's `dismissalMechanism`.
    private func update() {
      let controller = isLocked && window != nil ? presentedController : nil
      guard controller !== lockedController else { return }
      lockedController?.isModalInPresentation = wasModal
      wasModal = controller?.isModalInPresentation ?? false
      controller?.isModalInPresentation = true
      lockedController = controller
    }
  }
}

//
//  SheetCloseObserver.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import SwiftUI

/// Reports when the sheet that presents this view starts to close, and when the shopper drags a swipe back.
/// UIKit tells the sheet's view controllers as the swipe starts, while `onDisappear` runs only once the close finished.
@available(iOS 15.0, *)
struct SheetCloseObserver: UIViewControllerRepresentable {
  let onWillClose: () -> Void
  let onStay: () -> Void

  func makeUIViewController(context _: Context) -> Controller {
    Controller()
  }

  func updateUIViewController(_ controller: Controller, context _: Context) {
    controller.onWillClose = onWillClose
    controller.onStay = onStay
  }

  final class Controller: UIViewController {
    var onWillClose: (() -> Void)?
    var onStay: (() -> Void)?
    private var isClosing = false

    override func viewDidLoad() {
      super.viewDidLoad()
      view.isUserInteractionEnabled = false
    }

    override func viewWillDisappear(_ animated: Bool) {
      super.viewWillDisappear(animated)
      var sheet: UIViewController = self
      while let parent = sheet.parent { sheet = parent }
      // A screen the merchant presents over the checkout is not a close.
      guard sheet.isBeingDismissed else { return }
      isClosing = true
      onWillClose?()
      sheet.transitionCoordinator?.animate(alongsideTransition: nil) { [weak self] context in
        if context.isCancelled { self?.stay() }
      }
    }

    /// A sheet dragged back appears again, so the stay is reported even when no transition reported the cancel.
    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      stay()
    }

    private func stay() {
      guard isClosing else { return }
      isClosing = false
      onStay?()
    }
  }
}

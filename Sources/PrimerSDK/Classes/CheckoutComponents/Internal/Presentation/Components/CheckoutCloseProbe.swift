//
//  CheckoutCloseProbe.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import SwiftUI

/// Reports once that the view hosting it left the hierarchy for good: a closed sheet, a pop or a removed view.
/// A tab switch, a screen pushed over it or the app going to the background are not a close, while `onDisappear` fires on them too.
@available(iOS 15.0, *)
struct CheckoutCloseProbe: UIViewControllerRepresentable {
  let onClose: () -> Void

  func makeUIViewController(context _: Context) -> Controller {
    Controller()
  }

  func updateUIViewController(_ controller: Controller, context _: Context) {
    controller.onClose = onClose
  }

  static func dismantleUIViewController(_ controller: Controller, coordinator _: ()) {
    // SwiftUI calls this while it tears its graph down, where changing observed state is an access conflict.
    DispatchQueue.main.async { controller.close() }
  }

  final class Controller: UIViewController {
    var onClose: (() -> Void)?
    private var isClosed = false
    private weak var topAncestor: UIViewController?
    private var ancestors: [UIViewController] { Array(sequence(first: self as UIViewController, next: \.parent)) }

    override func viewDidLoad() {
      super.viewDidLoad()
      view.isUserInteractionEnabled = false
    }

    /// An app can present the same hosting controller again after a close, and the next close counts too.
    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      isClosed = false
    }

    /// The container starts to close before SwiftUI removes the view, so the payment stops as the close starts.
    override func viewWillDisappear(_ animated: Bool) {
      super.viewWillDisappear(animated)
      topAncestor = ancestors.last
      guard let leaving = ancestors.first(where: { $0.isBeingDismissed || $0.isMovingFromParent }) else { return }
      // A swipe the shopper drags back is no close.
      guard let coordinator = leaving.transitionCoordinator, coordinator.isInteractive else { return close() }
      coordinator.animate(alongsideTransition: nil) { [weak self] context in
        if !context.isCancelled { self?.close() }
      }
    }

    /// UIKit does not mark a popped screen as leaving here, and SwiftUI removes nothing while the app keeps that screen.
    override func viewDidDisappear(_ animated: Bool) {
      super.viewDidDisappear(animated)
      if ancestors.last !== topAncestor { close() }
    }

    func close() {
      guard !isClosed else { return }
      isClosed = true
      onClose?()
    }
  }
}

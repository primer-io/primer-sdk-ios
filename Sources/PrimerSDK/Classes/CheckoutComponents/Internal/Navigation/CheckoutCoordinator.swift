//
//  CheckoutCoordinator.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
@MainActor
final class CheckoutCoordinator: ObservableObject, LogReporter {

  @Published var navigationStack: [CheckoutRoute] = [] {
    // Any navigation leaves the screen of the wait.
    didSet { isAwaitingExternalCompletion = false }
  }

  /// The processing screen waits for the shopper to approve in the method's app, where a swipe may end the wait, as in the Drop-in.
  @Published private(set) var isAwaitingExternalCompletion = false
  /// Apple Pay after authorization or ACH after the mandate completes a payment off the processing screen.
  @Published var isCompletingPayment = false
  /// The presenter's sheet closed while the payment ran on, so the presenter still owes its outcome to the delegate.
  var owesOutcome = false
  /// Whether a close leaves the payment running, such as a backend-driven one past its pay request. Set by the scope.
  var paymentOutlivesClose: () -> Bool = { false }
  /// This checkout's own legacy session id, which the presenter ends on a close. The global may hold another checkout's.
  var checkoutSessionId: String?
  private(set) var lastPaymentMethodRoute: CheckoutRoute?

  var currentRoute: CheckoutRoute {
    navigationStack.last ?? .splash
  }

  func showExternalCompletionWait(_ isShown: Bool = true) {
    isAwaitingExternalCompletion = isShown && currentRoute == .processing
  }

  func navigate(to route: CheckoutRoute) {
    guard currentRoute != route else { return }

    let previousRoute = currentRoute

    if case .paymentMethod = previousRoute {
      lastPaymentMethodRoute = previousRoute
    }

    var behavior = route.navigationBehavior
    // A push after the error screen replaces it, so Back never lands on an old error.
    if case .failure = previousRoute, behavior == .push { behavior = .replace }
    // An error raised on the list goes over it, so the method a retry opens can go back to it.
    if case .failure = route, previousRoute == .paymentMethodSelection { behavior = .push }

    switch behavior {
    case .push:
      navigationStack.append(route)
    case .reset:
      navigationStack = route == .splash ? [] : [route]
    case .replace:
      if !navigationStack.isEmpty {
        navigationStack[navigationStack.count - 1] = route
      } else {
        navigationStack = [route]
      }
    }

    logger.debug(message: "[CheckoutCoordinator] \(previousRoute) -> \(route)")
  }

  func goBack() {
    guard !navigationStack.isEmpty else { return }
    navigationStack.removeLast()
  }

  func dismiss() {
    navigationStack = []
  }

  func handlePaymentFailure(_ error: PrimerError, checkoutData: PrimerCheckoutData? = nil) {
    navigate(to: .failure(error, checkoutData: checkoutData))
  }
}

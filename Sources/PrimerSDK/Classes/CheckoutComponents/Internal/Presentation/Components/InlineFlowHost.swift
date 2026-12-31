//
//  InlineFlowHost.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

/// Presents follow-up checkout screens in a sheet when a Primer composable is embedded inline via
/// `.primerCheckoutSession`.
///
/// Inline embedding mounts no navigation observer of its own, so when the merchant's inline view
/// (e.g. ``PrimerCardForm``) triggers a payment that needs a follow-up screen — a native APM
/// (Klarna / ACH / QR / form-redirect) or the shared processing / success / failure screens — the
/// scope's navigation state flips but nothing in the merchant's tree renders it. This host overlays
/// the merchant content, observes the scope's navigation stream, and presents those in-tree SwiftUI
/// screens via a `.sheet` (leaving the merchant content intact underneath).
///
/// Web-redirect, PayPal and Apple Pay auto-launch their own window-level UI (e.g.
/// `ASWebAuthenticationSession` / the PassKit sheet) the moment they're selected — there is no
/// intermediate "Continue" screen; the host shows a processing spinner in the sheet underneath
/// while that UI is open. (3DS challenges open similarly, but mid-processing.)
@available(iOS 15.0, *)
@MainActor
struct InlineFlowHost: View, LogReporter {
  let scope: any CheckoutScopeInternal

  private let theme: PrimerCheckoutTheme
  private let appearanceMode: PrimerAppearanceMode
  @State private var sheetItem: FlowSheetItem?
  @Environment(\.bridgeController) private var bridgeController
  @StateObject private var designTokensManager = DesignTokensManager()
  @Environment(\.colorScheme) private var colorScheme

  init(
    scope: any CheckoutScopeInternal,
    theme: PrimerCheckoutTheme = PrimerCheckoutTheme(),
    appearanceMode: PrimerAppearanceMode = .system
  ) {
    self.scope = scope
    self.theme = theme
    self.appearanceMode = appearanceMode
  }

  var body: some View {
    // In a modal context (`PrimerCheckout`) the CheckoutScopeObserver owns presentation — no-op
    // here to avoid double-presenting the same flow screens.
    if bridgeController == nil {
      Color.clear
        .sheet(item: $sheetItem, onDismiss: handleSheetDismiss) { item in
          makeSheetContent(for: item.navigationState)
        }
        .task {
          for await newState in scope.navigationStateStream {
            handle(newState)
          }
        }
        // Keyed on the theme so the sheet follows a theme change made after the host first appeared.
        .task(id: theme) {
          designTokensManager.applyTheme(theme)
          await loadDesignTokens(for: colorScheme)
        }
        .onChange(of: colorScheme) { newColorScheme in
          Task { await loadDesignTokens(for: newColorScheme) }
        }
    }
  }

  func makeSheetContent(for state: CheckoutNavigationState) -> some View {
    BackportedNavigationStack {
      FlowScreenFactory(
        scope: scope,
        theme: theme,
        onCompletion: { _ in dismissFlow() },
        isInlineFlow: true
      )
      .view(for: state)
    }
    .environment(\.diContainer, DIContainer.currentSync)
    .environment(\.designTokens, designTokensManager.tokens)
    .environment(\.primerCheckoutScope, scope)
    .environment(\.layoutDirection, RTLSupport.layoutDirection)
    // The sheet is SDK UI, so it follows a forced appearance the way `PrimerCheckout` does.
    .applyAppearanceMode(appearanceMode)
    .modifier(PaymentSwipeLock(scope: scope, dismissalMechanism: scope.dismissalMechanism))
    // The swipe starts the close well before `handleSheetDismiss`.
    .background(SheetCloseObserver(
      onWillClose: {
        scope.holdExternalCompletionWait(true)
        handleSheetWillClose()
      },
      onStay: {
        scope.holdExternalCompletionWait(false)
        scope.checkoutDidStay()
      }
    ))
  }

  /// FLOW states need a follow-up screen presented in the sheet. NON-FLOW states are owned by the
  /// merchant's inline content, so the sheet stays dismissed. `sheetItem` is the single source of
  /// truth — driving `.sheet(item:)` keeps presentation and content in lockstep, so the first
  /// selection never lands on a stale loading splash.
  private func handle(_ state: CheckoutNavigationState) {
    sheetItem = state.presentsInlineFlowSheet ? FlowSheetItem(navigationState: state) : nil
  }

  /// Programmatic dismissal once the success / failure screen finishes. The merchant `onCompletion`
  /// is already delivered via the session's state loop, so the host only closes the sheet here,
  /// leaving the merchant's inline content intact.
  private func dismissFlow() {
    sheetItem = nil
  }

  /// Any sheet dismissal (swipe, back, or programmatic) returns the scope to the merchant's embedded
  /// list and resets the active method's one-shot start guard, so the next selection re-presents
  /// cleanly. Modeling this as a coordinator stack-pop double-popped the stack (the screen's back
  /// already pops), which emptied it and left "back" doing nothing.
  /// A payment in flight still ends in success or failure, so swiping its sheet away does not abandon it.
  /// A wait for the shopper's app ends with the sheet, as in the Drop-in, so that method is left.
  func handleSheetDismiss() {
    // This runs after the sheet animated away, when the merchant may already pay again from `onCompletion`.
    if showsNoDecision, scope.isAwaitingPaymentDecision || scope.isLaunchingPaymentMethod { return }
    let endedWait = scope.endExternalCompletionWait()
    scope.cancelActivePaymentMethod(returnToSelection: true, abandonsMethod: endedWait || !scope.isPaymentInProgress)
  }

  /// A swipe drops the merchant's decision as it starts, as on the modal, so an answer during the close animation starts nothing.
  func handleSheetWillClose() {
    // A sheet the SDK closes for an outcome or a screen change is not the shopper leaving a decision.
    guard scope.currentNavigationState.presentsInlineFlowSheet, !showsNoDecision else { return }
    scope.checkoutWillClose()
  }

  /// A success, or a failure without the SDK error screen and its Retry, which closes on its own.
  private var showsNoDecision: Bool {
    switch scope.currentNavigationState {
    case .success: true
    case .failure: !scope.isErrorScreenEnabled
    default: false
    }
  }

  private func loadDesignTokens(for colorScheme: ColorScheme) async {
    logger.info(
      message: "Loading design tokens for color scheme: \(colorScheme == .dark ? "dark" : "light")")
    do {
      try await designTokensManager.fetchTokens(for: appearanceMode.colorScheme(orSystem: colorScheme))
      logger.info(message: "Design tokens loaded successfully")
    } catch {
      logger.error(message: "Failed to load design tokens: \(error)")
    }
  }

  /// Single source of truth for the inline sheet. The `id` is stable so the one presentation lives
  /// across the in-sheet flow lifecycle (paymentMethod → processing → success / failure): content
  /// swaps in place instead of dismissing and re-presenting on every transition.
  private struct FlowSheetItem: Identifiable {
    let navigationState: CheckoutNavigationState
    let id = "inline-flow"
  }
}

/// Without `.gestures` the sheet never swipes away, as on the presenter and in the Drop-in. With it, the sheet
/// stays while the processing runs, except while it waits for the shopper's app, and a swipe while the merchant
/// gate waits drops the decision as Back and Close do. The scope's state is read here because a presented sheet
/// does not pick up later state of the view that presents it.
@available(iOS 15.0, *)
struct PaymentSwipeLock: ViewModifier {
  let scope: (any CheckoutScopeInternal)?
  let dismissalMechanism: [DismissalMechanism]
  /// Inline keeps the swipe while Apple Pay or ACH completes, because its session still gets the outcome.
  var locksWhileCompleting = false
  @State private var isProcessing = false
  @State private var isAwaitingExternalCompletion = false
  @State private var isCompletingPayment = false

  func body(content: Content) -> some View {
    content
      .background(ModalPresentationLock(
        isLocked: !dismissalMechanism.contains(.gestures) || (isProcessing && !isAwaitingExternalCompletion)
          || (locksWhileCompleting && isCompletingPayment),
        coordinator: scope?.checkoutNavigator.checkoutCoordinator
      ))
      .task(id: scope.map(ObjectIdentifier.init)) {
        guard let scope else { return }
        for await state in scope.navigationStateStream {
          isProcessing = state == .processing
        }
      }
      .task(id: scope.map(ObjectIdentifier.init)) {
        guard let scope else { return }
        for await isAwaiting in scope.checkoutNavigator.checkoutCoordinator.$isAwaitingExternalCompletion.values {
          isAwaitingExternalCompletion = isAwaiting
        }
      }
      .task(id: scope.map(ObjectIdentifier.init)) {
        guard locksWhileCompleting, let scope else { return }
        for await isCompleting in scope.checkoutNavigator.checkoutCoordinator.$isCompletingPayment.values {
          isCompletingPayment = isCompleting
        }
      }
  }
}

//
//  PrimerCheckoutSessionModifier.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
public extension View {

  /// Wires a ``PrimerCheckoutSession`` into the SwiftUI environment, bootstraps it on appear, and
  /// tears it down when the view leaves the hierarchy: a closed sheet, a pop or a removed view. A tab
  /// switch, a screen pushed over the view or the app going to the background keep the session.
  /// Apply once around the Primer composable views embedded in the merchant's own layout.
  /// ``PrimerCheckout`` does not need it.
  ///
  /// ```swift
  /// @StateObject private var session = PrimerCheckoutSession(clientToken: token)
  ///
  /// ScrollView {
  ///   PrimerCardForm()
  /// }
  /// .primerCheckoutSession(session) { state in handle(state) }
  /// ```
  ///
  /// - Parameter theme: Overrides the theme the session was built with, and re-themes on every
  ///   change. Pass a value that follows your own app state to switch appearance without rebuilding
  ///   the session. Leave it out to keep the session's own theme.
  /// - Parameter onCompletion: Receives `.failure` once per failed attempt, and the checkout stays
  ///   usable so the shopper can retry. Then `.success` or `.dismissed` arrives at most once and ends
  ///   the session. A `.failure` while the session starts ends it too. A view that leaves the hierarchy
  ///   with no payment running reports nothing. When the view appears again, an ended session starts
  ///   again and can deliver a new outcome. After `.success` it stays ended until you call `cancel()`
  ///   or the view leaves the hierarchy.
  func primerCheckoutSession(
    _ session: PrimerCheckoutSession,
    theme: PrimerCheckoutTheme? = nil,
    onCompletion: ((PrimerCheckoutState) -> Void)? = nil
  ) -> some View {
    modifier(
      PrimerCheckoutSessionModifier(session: session, themeOverride: theme, onCompletion: onCompletion))
  }
}

@available(iOS 15.0, *)
private struct PrimerCheckoutSessionModifier: ViewModifier, LogReporter {

  @ObservedObject var session: PrimerCheckoutSession
  let themeOverride: PrimerCheckoutTheme?
  let onCompletion: ((PrimerCheckoutState) -> Void)?
  @Environment(\.colorScheme) private var colorScheme
  @StateObject private var designTokensManager = DesignTokensManager()

  private var theme: PrimerCheckoutTheme { themeOverride ?? session.theme }

  func body(content: Content) -> some View {
    content
      .environment(\.primerCheckoutSession, session)
      .environment(\.primerCardFormSession, session.cardForm)
      .environment(\.primerSelectionSession, session.selection)
      // Mirror the managed path's CheckoutScopeObserver so inline composables behave identically:
      // the DI container resolves their services (without it, input fields render disabled
      // placeholders), the design tokens apply the merchant's theme (without them, a custom theme
      // is silently ignored inline), and the checkout scope is exposed for parity.
      .environment(\.diContainer, DIContainer.currentSync)
      .environment(\.designTokens, designTokensManager.tokens)
      .environment(\.designTokensColorScheme, session.appearanceMode.colorScheme(orSystem: colorScheme))
      .environment(\.primerCheckoutScope, session.internalScope)
      .overlay {
        if session.phase == .ready, let scope = session.internalScope {
          InlineFlowHost(scope: scope, theme: theme, appearanceMode: session.appearanceMode)
        }
      }
      .task {
        // SwiftUI can run this only after `onDisappear` cancelled it.
        guard !Task.isCancelled else { return }
        session.setCompletionHandler(onCompletion)
        await session.start()
      }
      // Keyed on the theme so a new one re-resolves the tokens.
      .task(id: theme) {
        designTokensManager.applyTheme(theme)
        await loadDesignTokens(for: colorScheme)
      }
      .onChange(of: colorScheme) { newColorScheme in
        Task { await loadDesignTokens(for: newColorScheme) }
      }
      // `onDisappear` also fires on a tab switch or a push, which leave a payment running.
      .background(CheckoutCloseProbe { [session] in session.cancel() })
  }

  /// The merchant's own layout keeps its scheme; only the SDK tokens follow a forced `appearanceMode`.
  private func loadDesignTokens(for colorScheme: ColorScheme) async {
    do {
      try await designTokensManager.fetchTokens(for: session.appearanceMode.colorScheme(orSystem: colorScheme))
    } catch {
      logger.error(message: "Failed to load design tokens: \(error)")
    }
  }
}

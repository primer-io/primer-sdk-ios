//
//  PrimerCheckout.swift
//
//  Copyright © 2027 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

/// Pure SwiftUI implementation for CheckoutComponents SDK — the prebuilt, fully managed modal flow.
///
/// Example usage (minimal):
/// ```swift
/// PrimerCheckout(clientToken: "your_client_token")
/// ```
///
/// This modal renders the SDK's default screens; it does not expose the composable views or their
/// `@ViewBuilder` slots. To customize the UI, embed the composable views (e.g. ``PrimerCardForm``)
/// inline in your own layout and wire them up with `.primerCheckoutSession(_:)`, which injects the
/// session those views resolve from the environment:
/// ```swift
/// @StateObject private var session = PrimerCheckoutSession(clientToken: "your_client_token")
///
/// ScrollView {
///     PrimerCardForm(submitButton: { session in
///         MyPayButton(isLoading: session.state.isLoading) { session.submit() }
///     })
/// }
/// .primerCheckoutSession(session) { state in handle(state) }
/// ```
@available(iOS 15.0, *)
@MainActor
public struct PrimerCheckout: View {

  let handlers: CheckoutHandlers
  private let clientToken: String
  private let settings: PrimerSettings
  private let theme: PrimerCheckoutTheme
  private let onCompletion: ((PrimerCheckoutState) -> Void)?
  @StateObject private var navigator: CheckoutNavigator
  private let presentationContext: PresentationContext
  private let integrationType: CheckoutComponentsIntegrationType

  /// Creates a PrimerCheckout view.
  /// - Parameters:
  ///   - clientToken: The client token obtained from your backend.
  ///   - primerSettings: Configuration settings including payment options and UI preferences. Default: `PrimerSettings()`
  ///   - primerTheme: Theme configuration for design tokens. Default: `PrimerCheckoutTheme()`
  ///   - onCompletion: Receives `.failure` once per failed attempt, including a failed initialization,
  ///     while the checkout stays open for a retry. Then `.success` or `.dismissed` at most once. A swipe
  ///     that closes your own sheet before any payment or `onBeforePaymentCreate` call reports nothing.
  ///     The same view presented again after a close starts a new checkout with its own outcome, unless
  ///     the earlier payment still runs.
  ///   - onShippingAddressChange: Express Checkout shipping options for the shopper's address. Default: `nil`
  ///   - onShippingOptionChange: Express Checkout commit of the selected option. Default: `nil`
  ///   - onBeforePaymentCreate: Called before each payment is created. Answer the decision handler to continue,
  ///     optionally with an idempotency key, or to abort. Until you answer, the sheet can be swiped away only with `.gestures`
  ///     in `dismissalMechanism`, and the swipe drops the decision and reports `.dismissed`. A swipe the shopper drags back
  ///     drops it too, so the next pay tap asks you again; while the sheet opens its only method, and for a method that asks
  ///     as it opens, such as a backend-driven one, it asks you again at once.
  ///     Default: `nil`
  public init(
    clientToken: String,
    primerSettings: PrimerSettings = PrimerSettings(),
    primerTheme: PrimerCheckoutTheme = PrimerCheckoutTheme(),
    onCompletion: ((PrimerCheckoutState) -> Void)? = nil,
    onShippingAddressChange: ShippingAddressChangeHandler? = nil,
    onShippingOptionChange: ShippingOptionChangeHandler? = nil,
    onBeforePaymentCreate: BeforePaymentCreateHandler? = nil
  ) {
    self.clientToken = clientToken
    settings = primerSettings
    theme = primerTheme
    handlers = CheckoutHandlers(
      onBeforePaymentCreate: onBeforePaymentCreate,
      onShippingAddressChange: onShippingAddressChange,
      onShippingOptionChange: onShippingOptionChange
    )
    self.onCompletion = onCompletion
    _navigator = StateObject(wrappedValue: CheckoutNavigator())
    presentationContext = .fromPaymentSelection
    integrationType = .swiftUI
  }

  init(
    clientToken: String,
    primerSettings: PrimerSettings,
    primerTheme: PrimerCheckoutTheme,
    navigator: CheckoutNavigator,
    presentationContext: PresentationContext,
    integrationType: CheckoutComponentsIntegrationType,
    onCompletion: ((PrimerCheckoutState) -> Void)? = nil,
    handlers: CheckoutHandlers
  ) {
    self.clientToken = clientToken
    settings = primerSettings
    theme = primerTheme
    self.handlers = handlers
    self.onCompletion = onCompletion
    _navigator = StateObject(wrappedValue: navigator)
    self.presentationContext = presentationContext
    self.integrationType = integrationType
  }

  public var body: some View {
    InternalCheckout(
      clientToken: clientToken,
      settings: settings,
      theme: theme,
      navigator: navigator,
      presentationContext: presentationContext,
      integrationType: integrationType,
      handlers: handlers,
      onCompletion: onCompletion
    )
  }
}

// MARK: - Internal Implementation

@available(iOS 15.0, *)
@MainActor
struct InternalCheckout: View, LogReporter {
  private let clientToken: String
  private let settings: PrimerSettings
  private let theme: PrimerCheckoutTheme
  private let navigator: CheckoutNavigator
  private let presentationContext: PresentationContext
  private let integrationType: CheckoutComponentsIntegrationType
  private let handlers: CheckoutHandlers
  private let onCompletion: ((PrimerCheckoutState) -> Void)?
  private let reportInitFailure: (PrimerError) -> Void

  @State private var checkoutScope: DefaultCheckoutScope?
  @State private var initializationState: InitializationState = .idle
  @State private var outcomeRelay = CheckoutOutcomeRelay()
  /// The one that ran `initialize()`, a new one for every start, so the cleanup of an ended start leaves the next one alone.
  @State private var activeInitializer: CheckoutSDKInitializer?
  /// Its own per new start, because a load the close did not stop can still use the closed checkout's.
  @State private var navigatorAfterClose: CheckoutNavigator?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.bridgeController) private var bridgeController

  // Design tokens state for early theme application (splash screen)
  @StateObject private var designTokensManager = DesignTokensManager()

  enum InitializationState {
    case idle
    case initializing
    case retrying
    case initialized
    /// Another checkout took over the setup, and this one waits to set itself up again.
    case replaced
    case failed(PrimerError)
    case dismissed
  }

  init(
    clientToken: String,
    settings: PrimerSettings,
    theme: PrimerCheckoutTheme,
    navigator: CheckoutNavigator,
    presentationContext: PresentationContext,
    integrationType: CheckoutComponentsIntegrationType,
    handlers: CheckoutHandlers,
    onCompletion: ((PrimerCheckoutState) -> Void)?,
    reportInitFailure: @escaping (PrimerError) -> Void = { CheckoutAnalyticsTracker.logInitFailed($0) },
    checkoutScope: DefaultCheckoutScope? = nil
  ) {
    self.clientToken = clientToken
    self.settings = settings
    self.theme = theme
    self.navigator = navigator
    self.presentationContext = presentationContext
    self.integrationType = integrationType
    self.handlers = handlers
    self.onCompletion = onCompletion
    self.reportInitFailure = reportInitFailure
    // A scope passed in is already initialized, so tests can host a running checkout.
    _checkoutScope = State(initialValue: checkoutScope)
    _initializationState = State(initialValue: checkoutScope == nil ? .idle : .initialized)
    if checkoutScope != nil { _activeInitializer = State(initialValue: makeInitializer()) }
  }

  private func makeInitializer() -> CheckoutSDKInitializer {
    CheckoutSDKInitializer(
      clientToken: clientToken,
      primerSettings: settings,
      primerTheme: theme,
      navigator: navigatorAfterClose ?? navigator,
      presentationContext: presentationContext
    )
  }

  var body: some View {
    VStack(spacing: 0) {
      switch initializationState {
      case .idle, .initializing, .replaced:
        splashContent
      case .retrying:
        loadingContent
      case .initialized:
        if let checkoutScope {
          CheckoutScopeObserver(
            scope: checkoutScope,
            theme: theme,
            onCompletion: { [outcomeRelay] in outcomeRelay.deliver($0, to: onCompletion) }
          )
          // The observer follows the scope it appeared with, so a new scope needs a new one.
          .id(ObjectIdentifier(checkoutScope))
        } else {
          splashContent
        }
      case let .failed(error):
        // The failure already reached `onCompletion`; with the error screen off the merchant owns what shows.
        if settings.uiOptions.isErrorScreenEnabled {
          errorContent(error: error)
        } else {
          Color.clear
        }
      case .dismissed:
        // `.dismissed` ended the checkout, so nothing here may start it again.
        Color.clear
      }
    }
    .background(backgroundColor)
    // Wraps the splash too, and stays the only lock on the sheet that hosts the checkout.
    .modifier(PaymentSwipeLock(
      scope: checkoutScope,
      dismissalMechanism: settings.uiOptions.dismissalMechanism,
      locksWhileCompleting: true
    ))
    .environment(\.designTokens, designTokensManager.tokens)
    .applyAppearanceMode(settings.uiOptions.appearanceMode)
    .environment(\.layoutDirection, RTLSupport.layoutDirection)
    .task {
      await startOverAfterClose()
      await LoggingSessionContext.shared.recordInitStartTime()
      await LoggingSessionContext.shared.initialize(
        clientToken: clientToken, integrationType: integrationType)
      await setupDesignTokens()
      await initializeSDK()
    }
    .task(id: checkoutScope.map(ObjectIdentifier.init)) {
      // The flow screens report only when a result screen finishes, so failures come from the scope.
      guard let checkoutScope else { return }
      // The scope's own relay, which knows the failures the app already heard.
      let relay = outcomeRelay
      for await state in checkoutScope.state {
        if case .failure = state { relay.deliver(state, to: onCompletion) }
        if case .ready = state { relay.reachedReady = true }
      }
    }
    .onColorSchemeChange(of: colorScheme) { newColorScheme in
      Task {
        await loadDesignTokens(for: newColorScheme)
      }
    }
    // The merchant's decision drops as a swipe starts, so an answer during the close animation starts no payment.
    .background(SheetCloseObserver(
      onWillClose: { checkoutScope?.checkoutWillClose() },
      onStay: { checkoutScope?.checkoutDidStay() }
    ))
    // The probe gets the values, because SwiftUI may reset this view's state before it reports the close.
    .background(CheckoutCloseProbe { [checkoutScope, outcomeRelay, bridgeController, onCompletion, activeInitializer] in
      // The presenter's sheet disappears only when it closes, so `onDisappear` ends the checkout there.
      guard bridgeController == nil else { return }
      // Closing while the merchant decides or while the shopper pays in another app ends the checkout as Close does.
      // Read before `end`, which stops the wait.
      let isPayingElsewhere = checkoutScope?.isPayingElsewhere == true
      if checkoutScope?.cancelPendingLaunch() == true || isPayingElsewhere {
        outcomeRelay.deliver(.dismissed, to: onCompletion)
      } else if let checkoutScope, checkoutScope.outlivesClose {
        // The close does not stop a payment under way, so its outcome still reaches the app.
        checkoutScope.relayOutcome { outcomeRelay.deliver($0, to: onCompletion) }
      }
      Self.end(checkoutScope, activeInitializer, outcomeRelay)
    })
    .onDisappear {
      // A SwiftUI host may only hide the view, on a tab switch or a push, so the close probe ends the checkout there.
      // A full-screen merchant screen over the presenter's sheet is not a close either: the checkout and its decision stay.
      guard let bridgeController, bridgeController.isClosing else { return }
      // The presenter reports its own dismissal.
      checkoutScope?.cancelPendingLaunch()
      if let checkoutScope, checkoutScope.outlivesClose {
        // Also owed when the payment started after `dismiss()` looked, such as Apple Pay authorized during the close.
        navigator.checkoutCoordinator.owesOutcome = true
        checkoutScope.relayOutcome { [outcomeRelay, onCompletion] in outcomeRelay.deliver($0, to: onCompletion) }
      }
      Self.end(checkoutScope, activeInitializer, outcomeRelay)
    }
  }

  /// Stops the running method and releases what the closed checkout holds. The scope keeps analytics alive until sent.
  private static func end(_ scope: DefaultCheckoutScope?, _ initializer: CheckoutSDKInitializer?, _ relay: CheckoutOutcomeRelay) {
    relay.isClosed = true
    scope?.checkoutDidClose()
    Task { await scope?.trackFlowExit() }
    initializer?.cleanup(keepingClientToken: scope?.outlivesClose == true)
  }

  /// An app can present the same view again after a close, which starts a new checkout. A tab switch is no close.
  private func startOverAfterClose() async {
    guard outcomeRelay.isClosed else { return }
    // The payment the close did not stop still runs, so its screen stays until it ends.
    if checkoutScope?.outlivesClose == true {
      outcomeRelay.isClosed = false
      await activeInitializer?.restoreSetup()
      return
    }
    checkoutScope?.end(reportsDismissal: false)
    checkoutScope = nil
    outcomeRelay = CheckoutOutcomeRelay()
    navigatorAfterClose = CheckoutNavigator()
    initializationState = .idle
  }

  // MARK: - Design Token Management

  /// Background color that uses theme override first, then loaded tokens, then system default.
  /// This ensures the background color is correct from the first render.
  private var backgroundColor: Color {
    // Priority 1: Theme override (available immediately)
    if let themeBackground = theme.resolvedColors(for: colorScheme)?.primerColorBackgroundPrimary {
      return themeBackground
    }
    // Priority 2: Loaded design tokens (available after async load)
    if let tokens = designTokensManager.tokens {
      return CheckoutColors.background(tokens: tokens)
    }
    // Priority 3: the shipped background token, before the async load lands
    return colorScheme == .dark ? Color(red: 0.090, green: 0.086, blue: 0.098) : .white
  }

  private func setupDesignTokens() async {
    designTokensManager.applyTheme(theme)
    await loadDesignTokens(for: colorScheme)
  }

  private func loadDesignTokens(for colorScheme: ColorScheme) async {
    do {
      try await designTokensManager.fetchTokens(for: colorScheme)
    } catch {
      logger.error(message: "[InternalCheckout] Failed to load design tokens: \(error)")
    }
  }

  // MARK: - Content Builders

  private var splashContent: some View {
    SplashScreen()
  }

  private var loadingContent: some View {
    DefaultLoadingScreen()
  }

  private func errorContent(error: PrimerError) -> some View {
    SDKInitializationErrorView(error: error, onClose: closeAction) {
      Task {
        await initializeSDK(isRetry: true)
      }
    }
  }

  /// The merchant's close button. With no checkout to go back to, it ends the checkout.
  var closeAction: (() -> Void)? {
    guard settings.uiOptions.dismissalMechanism.contains(.closeButton) else { return nil }
    return {
      initializationState = .dismissed
      outcomeRelay.deliver(.dismissed, to: onCompletion)
    }
  }

  // MARK: - Private Methods

  private func initializeSDK(isRetry: Bool = false) async {
    switch initializationState {
    case .idle, .failed: break
    case .initialized: guard await endReplacedCheckout() else { return }
    // The tab was left during the wait, so it goes on now.
    case .replaced: guard await activeInitializer?.waitForClientToken() == true else { return }
    default: return
    }

    initializationState = isRetry ? .retrying : .initializing
    let initializer = makeInitializer()
    activeInitializer = initializer
    let relay = outcomeRelay
    // Setting up a ready checkout again after another replaced it is no failed start.
    initializer.reportInitFailure = { [reportInitFailure] in if !relay.reachedReady { reportInitFailure($0) } }
    // The first start is timed from `.task`, a retry from here.
    if isRetry { await LoggingSessionContext.shared.recordInitStartTime() }

    do {
      let scope = try await initializer.initialize().checkoutScope
      guard !relay.isClosed else {
        scope.onDismiss()
        // The container and the client token can arrive after the close cleared them.
        initializer.cleanup()
        return
      }
      handlers.apply(to: scope)
      checkoutScope = scope

      initializationState = .initialized
    } catch {
      guard !relay.isClosed else {
        initializer.cleanup()
        return
      }
      let primerError = error as? PrimerError ?? PrimerError.underlyingErrors(errors: [error])
      // After the close check, so a start the shopper left sends no failure log.
      initializer.reportInitFailure(primerError)
      initializationState = .failed(primerError)
      outcomeRelay.deliver(.failure(primerError), to: onCompletion)
    }
  }

  /// Ends, without an outcome, a checkout whose payments would run on the one that replaced its setup while it was hidden.
  /// - Returns: true when the checkout must set itself up again and no other one needs the client token.
  private func endReplacedCheckout() async -> Bool {
    // Only an initializer that installed a container can have lost it.
    guard let scope = checkoutScope, let initializer = activeInitializer, initializer.installedContainer != nil,
          await initializer.mustSetUpAgain, !Task.isCancelled, checkoutScope === scope,
          !outcomeRelay.hasEnded, !scope.isPayingOrOver else { return false }
    checkoutScope = nil
    initializationState = .replaced
    scope.end(reportsDismissal: false)
    initializer.cleanup()
    return await initializer.waitForClientToken()
  }
}

/// Gives `PrimerCheckout` the session's completion contract: `.failure` once per failed attempt, then
/// `.success` or `.dismissed` at most once.
@available(iOS 15.0, *)
@MainActor
final class CheckoutOutcomeRelay {
  private(set) var hasEnded = false
  /// The checkout left the screen for good, with or without an outcome.
  var isClosed = false
  /// The checkout reached `.ready`, so setting it up again after another replaced it is no failed start.
  var reachedReady = false
  private var lastFailureId: String?

  func deliver(_ state: PrimerCheckoutState, to onCompletion: ((PrimerCheckoutState) -> Void)?) {
    guard !hasEnded else { return }
    switch state {
    case let .failure(error, _):
      // The scope stream and a disabled error screen both report the same failure.
      guard error.diagnosticsId != lastFailureId else { return }
      lastFailureId = error.diagnosticsId
      onCompletion?(state)
    case .success, .dismissed:
      hasEnded = true
      onCompletion?(state)
    case .initializing, .ready:
      break
    }
  }
}

@available(iOS 15.0, *)
extension DefaultCheckoutScope {
  /// A payment of its own runs, also in the shopper's app, or the checkout is over, so it must not start again.
  var isPayingOrOver: Bool { outlivesClose || isPayingElsewhere || hasPaid || currentState == .dismissed }

  /// Reports the outcome of a payment a close did not stop, or `.dismissed` when it did. Holds the scope until then,
  /// because the payment method holds it weakly.
  /// - Parameter reportedFailureId: the failure the app already heard, so the payment that runs behind it is still owed.
  func relayOutcome(after reportedFailureId: String? = nil, to deliver: @escaping (PrimerCheckoutState) -> Void) {
    var reportedFailureIds: Set = [reportedFailureId]
    // A failure behind another running payment does not move navigation, so it comes from the checkout's state.
    let failuresOffScreen = Task {
      for await value in state {
        guard case let .failure(error, checkoutData) = value,
              currentNavigationState != .failure(error, checkoutData: checkoutData),
              reportedFailureIds.insert(error.diagnosticsId).inserted else { continue }
        deliver(value)
      }
    }
    Task {
      defer {
        failuresOffScreen.cancel()
        stopObservingNavigation()
      }
      // Reads the state now, not the one yielded: a method can publish `.processing` right before its outcome.
      for await _ in navigationStateStream {
        switch currentNavigationState {
        case let .success(result): return deliver(.success(result))
        case let .failure(error, checkoutData) where reportedFailureIds.insert(error.diagnosticsId).inserted:
          deliver(.failure(error, checkoutData: checkoutData))
          // Another payment can still run behind the failed one.
          if !outlivesClose { return }
        default: if !outlivesClose { return deliver(.dismissed) }
        }
      }
    }
  }
}

// MARK: - Appearance Mode Support

extension PrimerAppearanceMode {
  /// The scheme the SDK's tokens follow: the merchant's forced one, else the system's.
  func colorScheme(orSystem system: ColorScheme) -> ColorScheme {
    switch self {
    case .system: system
    case .light: .light
    case .dark: .dark
    }
  }
}

@available(iOS 15.0, *)
extension View {
  @ViewBuilder
  func applyAppearanceMode(_ mode: PrimerAppearanceMode) -> some View {
    switch mode {
    case .system:
      self
    case .light:
      preferredColorScheme(.light)
    case .dark:
      preferredColorScheme(.dark)
    }
  }

  /// Reacts to color-scheme changes, using the two-parameter `onChange` on iOS 17+ to avoid the
  /// single-parameter form deprecated there, and falling back to the original form on earlier OS.
  @ViewBuilder
  fileprivate func onColorSchemeChange(
    of colorScheme: ColorScheme,
    _ action: @escaping (ColorScheme) -> Void
  ) -> some View {
    if #available(iOS 17.0, *) {
      onChange(of: colorScheme) { _, newColorScheme in action(newColorScheme) }
    } else {
      onChange(of: colorScheme) { newColorScheme in action(newColorScheme) }
    }
  }
}

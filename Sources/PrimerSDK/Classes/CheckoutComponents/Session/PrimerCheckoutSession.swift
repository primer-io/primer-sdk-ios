//
//  PrimerCheckoutSession.swift
//
//  Copyright © 2027 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

/// The owner of a CheckoutComponents session.
///
/// A merchant holds a `PrimerCheckoutSession` (typically via `@StateObject`) and wires it into the
/// view hierarchy with the `.primerCheckoutSession(_:onCompletion:)` modifier. The session builds the
/// SDK, runs client-token initialization, creates the checkout scope, and bridges per-method scopes
/// into observable `*Session` objects that the composable views (e.g. ``PrimerCardForm``) consume.
///
/// Any Primer composable view placed under the modifier resolves its session from the environment.
/// The modal ``PrimerCheckout`` does not use a session; it builds its own checkout.
@available(iOS 15.0, *)
@MainActor
public final class PrimerCheckoutSession: ObservableObject {

  /// Lifecycle phase of the session (Loading / Ready).
  /// Outcomes (success / failure / dismissed) are delivered via the modifier's `onCompletion`, not here.
  public enum Phase: Equatable {
    case initializing
    case ready
  }

  @Published public private(set) var phase: Phase = .initializing

  /// Client session backing the current checkout — amount, currency, order, line items, fees and
  /// customer. Non-nil from `.ready` onwards, refreshed by `refresh()`, `nil` again after `cancel()`.
  ///
  /// Publishes the backend's response after every client-session update the SDK makes mid-checkout,
  /// such as a card network or payment method selection (which can add a surcharge), a billing
  /// address, or an Apple Pay shipping change. Each update publishes a new value, even when nothing
  /// in it changed. An update your backend makes on its own needs `refresh()`.
  @Published public private(set) var clientSession: PrimerClientSession?

  /// Called before a payment is created. Use the decision handler to provide an idempotency key or
  /// abort payment creation. Mutations are forwarded to the checkout scope immediately, so assigning
  /// after the session reaches `.ready` still takes effect for the next payment attempt.
  public var onBeforePaymentCreate: BeforePaymentCreateHandler? {
    didSet { checkoutScope?.onBeforePaymentCreate = onBeforePaymentCreate }
  }

  /// Express Checkout: supplies the shipping options while the Apple Pay sheet is open. Mutations are
  /// forwarded to the checkout scope immediately, so post-`.ready` assignment still applies.
  public var onShippingAddressChange: ShippingAddressChangeHandler? {
    didSet { checkoutScope?.onShippingAddressChange = onShippingAddressChange }
  }

  /// Express Checkout: commits the option the shopper picked, through your backend. Mutations are
  /// forwarded to the checkout scope immediately, so post-`.ready` assignment still applies.
  public var onShippingOptionChange: ShippingOptionChangeHandler? {
    didSet { checkoutScope?.onShippingOptionChange = onShippingOptionChange }
  }

  /// Declarative idempotency-key provider, invoked once per payment attempt just before the SDK
  /// creates the payment; return nil (default) to opt out. Used when `onBeforePaymentCreate` is not
  /// set, or when it continues without a key.
  /// Mutations are forwarded to the checkout scope immediately, so post-`.ready` assignment still applies.
  public var idempotencyKey: @Sendable () -> String? {
    didSet { checkoutScope?.idempotencyKeyProvider = idempotencyKey }
  }

  private let clientToken: String
  private let settings: PrimerSettings
  let theme: PrimerCheckoutTheme
  let presentationContext: PresentationContext = .fromPaymentSelection
  var initializer: CheckoutSDKInitializer?
  /// The initializer of a setup that ended, such as one another checkout replaced, until this session sets itself up again.
  private var endedInitializer: CheckoutSDKInitializer?
  /// The backend the initializer of each `start()` uses; tests hold it to act mid-initialization.
  var configurationModule: PrimerAPIConfigurationModuleProtocol & AnalyticsSessionConfigProviding = PrimerAPIConfigurationModule()
  /// Sends the failure log of a start the merchant hears about; tests read it instead.
  var reportInitFailure: (PrimerError) -> Void = { CheckoutAnalyticsTracker.logInitFailed($0) }
  /// The checkout reached `.ready`, so setting it up again after another checkout replaced it is no failed start.
  private var reachedReady = false
  private(set) var checkoutScope: DefaultCheckoutScope?
  private var sessionCache: [String: AnyObject] = [:]
  private var isRefreshing = false
  private var hasCompleted = false
  private var onCompletion: ((PrimerCheckoutState) -> Void)?
  /// Reports what `checkoutScope` does, one per scope. The session owns it, so hiding the host does not stop it.
  private var observation: Task<Void, Never>?
  private var lastFailureId: String?

  public init(
    clientToken: String,
    settings: PrimerSettings = PrimerSettings(),
    theme: PrimerCheckoutTheme = PrimerCheckoutTheme(),
    idempotencyKey: @escaping @Sendable () -> String? = { nil },
    onShippingAddressChange: ShippingAddressChangeHandler? = nil,
    onShippingOptionChange: ShippingOptionChangeHandler? = nil
  ) {
    self.clientToken = clientToken
    self.settings = settings
    self.theme = theme
    self.onShippingAddressChange = onShippingAddressChange
    self.onShippingOptionChange = onShippingOptionChange
    self.idempotencyKey = idempotencyKey
  }

  deinit { observation?.cancel() }

  /// The internal checkout scope, exposed module-internally so the inline flow host can observe
  /// navigation and render follow-up screens. Non-nil only once `phase == .ready`.
  var internalScope: (any CheckoutScopeInternal)? { checkoutScope }

  var appearanceMode: PrimerAppearanceMode { settings.uiOptions.appearanceMode }

  /// Sets the sink the `.primerCheckoutSession(_:onCompletion:)` modifier uses to deliver outcomes.
  func setCompletionHandler(_ handler: ((PrimerCheckoutState) -> Void)?) {
    onCompletion = handler
  }

  /// Builds the SDK and drives the session to `.ready`. Calling it again while the session starts or
  /// runs is safe: there is still one checkout and one outcome, so a view that appears again after a
  /// tab switch keeps the running session. Readiness is gated on the checkout scope's own `.ready`
  /// emission, which only fires after the payment-method scope cache is populated. When the calling
  /// task is already cancelled, it returns at once and builds nothing.
  ///
  /// If another checkout has taken over meanwhile, the session starts again from the beginning, once no
  /// payment of that checkout is under way. If a payment of this session is processing, the session
  /// keeps running instead.
  ///
  /// A call after a failed start, or after the session ended with `.dismissed`, builds a new checkout,
  /// whose outcome arrives as usual. A session that ended with `.success` stays ended until `cancel()`.
  public func start() async {
    // Unlike a setup again of the running checkout, a new checkout reports its own failed start.
    reachedReady = reachedReady && !hasCompleted && (checkoutScope != nil || endedInitializer != nil)
    // A failed initialization or a dismissal ended the session, so a new start builds a new one. A paid session stays ended.
    if hasCompleted, phase == .initializing || checkoutScope?.hasPaid == false { endToSetUpAgain() }
    // A host shown again after a tab switch or a push waits for the running session, which reported meanwhile too.
    if let running = checkoutScope, !hasCompleted {
      // Another checkout may have replaced the container and session id this one runs on, so it ends and builds again.
      // A payment under way keeps them, because its 3DS or redirect step reads them, and a paid one has nothing left to run.
      var mustSetUpAgain = false
      if !running.isPaymentInProgress, !running.hasPaid, let initializer { mustSetUpAgain = await initializer.mustSetUpAgain }
      if checkoutScope === running, !hasCompleted {
        if !mustSetUpAgain { return await observeCheckoutState(running) }
        // Failed while the host was hidden, so nobody heard of it yet.
        if case .failure = running.currentState { _ = receive(running.currentState, from: running) }
        endToSetUpAgain()
      }
    }
    // Kept when the wait or the setup after it is cancelled, so the next start waits again; `cancel()` clears it.
    if let endedInitializer {
      guard await endedInitializer.waitForClientToken(), self.endedInitializer === endedInitializer else { return }
    }
    guard case .initializing = phase, !Task.isCancelled else { return }
    // An unfinished start still holds its initializer; it ends here.
    let ended = endedInitializer
    cancel()
    endedInitializer = ended

    await LoggingSessionContext.shared.recordInitStartTime()
    await LoggingSessionContext.shared.initialize(clientToken: clientToken, integrationType: .swiftUI)
    let initializer = CheckoutSDKInitializer(
      clientToken: clientToken,
      primerSettings: settings,
      primerTheme: theme,
      // Its own per start, so dismissing a discarded scope cannot empty the live scope's stack.
      navigator: CheckoutNavigator(),
      presentationContext: presentationContext,
      isInlineFlow: true,
      configurationModule: configurationModule
    )
    self.initializer = initializer
    initializer.reportInitFailure = { [weak self] in self?.reportInitFailureBeforeReady($0) }

    do {
      let scope = try await initializer.initialize().checkoutScope
      guard isCurrent(initializer) else { return await discard(initializer, scope: scope) }
      endedInitializer = nil
      await observeCheckoutState(scope)
    } catch {
      guard isCurrent(initializer) else { return await discard(initializer) }
      let primerError = error as? PrimerError ?? .underlyingErrors(errors: [error])
      reportInitFailureBeforeReady(primerError)
      complete(with: .failure(primerError))
    }
  }

  private func reportInitFailureBeforeReady(_ error: PrimerError) {
    if !reachedReady { reportInitFailure(error) }
  }

  /// Ends the session, and keeps its initializer to wait for another checkout that needs the client token.
  private func endToSetUpAgain() {
    let ended = initializer
    cancel()
    endedInitializer = ended
  }

  /// `cancel()`, a newer `start()` or the caller's cancellation can arrive while `initialize()` runs.
  private func isCurrent(_ initializer: CheckoutSDKInitializer) -> Bool {
    self.initializer === initializer && !Task.isCancelled
  }

  /// Drops what a stopped `start()` or `refresh()` built, without an outcome. A newer `start()` owns the shared state.
  private func discard(_ initializer: CheckoutSDKInitializer, scope: DefaultCheckoutScope? = nil) async {
    scope?.onDismiss()
    guard self.initializer == nil || self.initializer === initializer else { return }
    self.initializer = nil
    // The container and the client token can arrive after `cancel()` cleared them; another checkout's stay.
    await initializer.cleanup().value
  }

  /// Waits until the scope's observation ends. A cancelled caller stops only waiting, so a hidden host still hears
  /// of the outcome. Extracted from `start()` so tests can drive it with a scope whose state stream they control.
  func observeCheckoutState(_ scope: DefaultCheckoutScope) async {
    // A second observation would report every outcome twice.
    if checkoutScope !== scope { observe(scope) }
    guard let observation else { return }
    let ended = AsyncStream<Void> { continuation in
      Task {
        await observation.value
        continuation.finish()
      }
    }
    for await _ in ended {}
  }

  /// Wires the checkout scope and forwards its lifecycle until the session ends or `cancel()`.
  private func observe(_ scope: DefaultCheckoutScope) {
    scope.onBeforePaymentCreate = onBeforePaymentCreate
    scope.onShippingAddressChange = onShippingAddressChange
    scope.onShippingOptionChange = onShippingOptionChange
    scope.idempotencyKeyProvider = idempotencyKey
    checkoutScope = scope
    // A paid session only reports its outcome, so the slot stays with a newer one.
    if !scope.hasPaid { PrimerDelegateProxy.clientSessionObserver = self }

    // Weak, because an app can drop the session without a close.
    observation = Task { [weak self] in
      for await checkoutState in scope.state {
        guard !Task.isCancelled, self?.receive(checkoutState, from: scope) == true else { return }
      }
    }
  }

  /// Flips `phase` on `.ready`, forwards `.failure` per attempt, and delivers the first session-ending state exactly once.
  /// - Returns: false once the session ended, so the observation stops.
  private func receive(_ checkoutState: PrimerCheckoutState, from scope: DefaultCheckoutScope) -> Bool {
    // `cancel()` detaches the scope before its `.dismissed` arrives; this must not deliver it
    // after the latch reset, or it latches again and swallows the restarted session's outcome.
    guard checkoutScope === scope else { return false }
    switch checkoutState {
    case let .ready(clientSession):
      self.clientSession = clientSession
      phase = .ready
      reachedReady = true
    case let .failure(error, _):
      guard error.diagnosticsId != lastFailureId else { break }
      lastFailureId = error.diagnosticsId
      // Before `.ready` this is an initialization failure. It ends the session, and one broken
      // launch emits it from two places (`setupInteractors` then `loadPaymentMethods`), so latch
      // and stop observing or the merchant hears the same failure twice. A refresh also passes
      // through `.initializing`, but its failure is one attempt, not the end of the session.
      if phase == .initializing, !isRefreshing {
        complete(with: checkoutState)
        return false
      }
      // After `.ready` it is one payment attempt failing. The SDK's error screen offers a retry and
      // the sub-sessions stay usable, so forward it and keep observing — latching here would leave
      // a merchant who retries after a decline never hearing the second outcome.
      onCompletion?(checkoutState)
    case .success, .dismissed:
      // Success and dismissal do end it, so they are delivered at most once; once latched, any
      // further one (e.g. a `.dismissed` produced by a view-lifecycle `cancel()`) is ignored.
      complete(with: checkoutState)
      return false
    case .initializing:
      break
    }
    return true
  }

  /// Re-fetches configuration and payment methods from the backend and returns the session to `.ready`.
  ///
  /// Does nothing:
  /// - before the session is `.ready`, and after it ended with `.success` or `.dismissed`
  /// - while a payment is processing, or while `onBeforePaymentCreate` waits for your decision
  /// - while a backend-driven payment method is open or its payment runs
  /// - after another checkout took over, until this session's view appears again
  /// - while another `refresh()` runs
  ///
  /// Failures are delivered via `onCompletion`. After a failed fetch the session keeps its client session, so
  /// payments keep working. A `cancel()` during the reload leaves the cancelled session alone.
  public func refresh() async {
    // Reloading would drop the running payment's method scope, or the screen the merchant decides on.
    // A wait for the shopper's app is in progress, but does not outlive a close.
    // A session another checkout replaced would load this token over that one's; `start()` sets it up again.
    guard case .ready = phase, let checkoutScope, !isRefreshing, !hasCompleted, !checkoutScope.isPaymentInProgress,
          !checkoutScope.outlivesClose, !checkoutScope.isAwaitingPaymentDecision, !checkoutScope.hasBackendDrivenRun,
          initializer?.isContainerReplaced != true else { return }
    isRefreshing = true
    defer { isRefreshing = false }

    phase = .initializing
    sessionCache.removeAll()
    let initializer = initializer

    do {
      try await initializer?.refreshConfiguration()
    } catch {
      // `cancel()` during the reload reset `phase` for the next `start()`, and its session ended without an outcome.
      guard self.checkoutScope === checkoutScope else { return }
      // A failed reload must not strand the session at `.initializing`: restore `.ready` so the
      // merchant can retry, then surface the failure via `onCompletion`. Not latched: the session
      // is still usable, so a later `.success` or `.dismissed` must still arrive.
      phase = .ready
      onCompletion?(.failure(error as? PrimerError ?? .underlyingErrors(errors: [error])))
      return
    }

    // The lifetime `start()` state loop flips phase back to `.ready` once the scope re-emits its
    // own `.ready` after reload. A reload that ends in `.failure` forwards the outcome but does not
    // re-emit `.ready`, so restore `.ready` here to keep sub-sessions reachable for a retry.
    guard self.checkoutScope === checkoutScope else {
      // A payment that outlives the `cancel()` still reads the client token.
      if let initializer, !checkoutScope.outlivesClose { await discard(initializer) }
      return
    }
    await checkoutScope.reload()
    if self.checkoutScope === checkoutScope, case .initializing = phase { phase = .ready }
  }

  /// Tears the session down: dismisses the checkout scope, clears the DI container, drops cached
  /// sub-sessions, and resets to a restartable state. Idempotent.
  ///
  /// A payment that cannot be stopped, such as a card payment, still reports its outcome through `onCompletion`.
  /// Other payments stop, and `onCompletion` receives `.dismissed` or nothing. A stopped payment can already exist
  /// on the backend, so rely on your webhook for its result.
  ///
  /// The modifier calls this when its view leaves the hierarchy: a closed sheet, a pop or a removed
  /// view. A tab switch, a screen pushed over the view or the app going to the background keep the
  /// session running. Resetting `phase`/`hasCompleted`/`initializer` lets the next `start()` rebuild
  /// the session when the view is added again.
  public func cancel() {
    // A success already ended the session, so nothing more is reported after it.
    let outlivesClose = !hasCompleted && checkoutScope?.outlivesClose == true
    if outlivesClose, let checkoutScope {
      // The payment cannot be stopped, so its scope is not dismissed, and its outcome goes straight to the app.
      // Another method may wait for the merchant meanwhile, and a late answer must not pay with it too.
      checkoutScope.cancelPendingLaunch()
      checkoutScope.checkoutDidClose()
      // The handler itself, because a closed view may own the session.
      checkoutScope.relayOutcome(after: lastFailureId) { [onCompletion] in onCompletion?($0) }
    } else {
      checkoutScope?.onDismiss()
    }
    initializer?.cleanup(keepingClientToken: outlivesClose)
    sessionCache.removeAll()
    observation?.cancel()
    observation = nil
    checkoutScope = nil
    initializer = nil
    endedInitializer = nil
    hasCompleted = false
    lastFailureId = nil
    clientSession = nil
    phase = .initializing
    // A newer session may hold the slot by now.
    if PrimerDelegateProxy.clientSessionObserver === self { PrimerDelegateProxy.clientSessionObserver = nil }
  }

  /// The card-form sub-session, lazily created and cached. Non-nil only once `phase == .ready`.
  public var cardForm: PrimerCardFormSession? {
    guard case .ready = phase, let checkoutScope else { return nil }
    if let cached = sessionCache[Cache.cardForm] as? PrimerCardFormSession { return cached }
    guard let scope = checkoutScope.getPaymentMethodScope((any PrimerCardFormScope).self) else { return nil }
    let session = PrimerCardFormSession(scope: scope)
    sessionCache[Cache.cardForm] = session
    return session
  }

  /// The payment-method-selection sub-session, lazily created and cached. Non-nil once `phase == .ready`.
  public var selection: PrimerSelectionSession? {
    guard case .ready = phase, let checkoutScope else { return nil }
    if let cached = sessionCache[Cache.selection] as? PrimerSelectionSession { return cached }
    let session = PrimerSelectionSession(scope: checkoutScope.paymentMethodSelection)
    sessionCache[Cache.selection] = session
    return session
  }

  /// Formats an amount in minor units the way the SDK's own screens do.
  ///
  /// Uses the client session's currency, whose decimal digits come from the backend. Some currencies
  /// have none and some have three, so ``PrimerClientSession/currencyCode`` alone is not enough. The
  /// locale is the one in `PrimerSettings.localeData`, which defaults to the device.
  ///
  /// ```swift
  /// if let total = session.clientSession?.totalAmount, let formatted = session.formatAmount(total) {
  ///   Text("Pay \(formatted)")
  /// }
  /// ```
  ///
  /// - Returns: `nil` before the session reaches `.ready`, when no currency is known yet.
  public func formatAmount(_ amountInMinorUnits: Int) -> String? {
    guard case .ready = phase,
          let container = DIContainer.currentSync,
          let configuration = try? container.resolveSync(ConfigurationService.self),
          let currency = configuration.currency
    else { return nil }

    return amountInMinorUnits.toCurrencyString(currency: currency, locale: configuration.locale)
  }

  /// Delivers a session-ending outcome to the merchant exactly once, latching against repeat
  /// delivery. Failures do not pass through here — they are forwarded once per attempt.
  private func complete(with state: PrimerCheckoutState) {
    guard !hasCompleted else { return }
    hasCompleted = true
    onCompletion?(state)
  }

  private enum Cache {
    static let cardForm = "cardForm"
    static let selection = "selection"
  }
}

@available(iOS 15.0, *)
extension PrimerCheckoutSession: ClientSessionObserver {
  // During refresh() or after cancel(), the next `.ready` sets the value. An update after another checkout took over is its own.
  func clientSessionDidUpdate(_ clientSession: PrimerClientSession) {
    guard case .ready = phase, checkoutScope != nil, initializer?.isContainerReplaced != true else { return }
    self.clientSession = clientSession
  }
}

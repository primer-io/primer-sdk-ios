//
//  DefaultCheckoutScope.swift
//
//  Copyright © 2027 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
@MainActor
final class DefaultCheckoutScope: CheckoutScopeInternal, ObservableObject, LogReporter {

  @Published private var internalState = PrimerCheckoutState.initializing
  @Published var navigationState = CheckoutNavigationState.loading
  @Published private(set) var isAwaitingPaymentDecision = false
  /// True from the pick of a method that pays once opened until it opens, fails or is left.
  @Published private(set) var isLaunchingPaymentMethod = false
  /// How long the merchant may take to answer `onBeforePaymentCreate` before the SDK warns, in nanoseconds.
  var paymentDecisionWarningDelay: UInt64 = 5_000_000_000

  var onBeforePaymentCreate: BeforePaymentCreateHandler?
  var onShippingAddressChange: ShippingAddressChangeHandler?
  var onShippingOptionChange: ShippingOptionChangeHandler?
  var idempotencyKeyProvider: (@Sendable () -> String?)?

  var paymentHandling: PrimerPaymentHandling {
    settings.paymentHandling
  }

  // The producer Task strongly captures `self`; the scope stays alive until the consumer stops
  // iterating, which cancels the Task via `onTermination`. `PrimerCheckoutSession.start()` relies
  // on this to pin the scope for the session lifetime.
  var state: AsyncStream<PrimerCheckoutState> {
    AsyncStream { continuation in
      let task = Task { [self] in
        for await value in $internalState.values {
          continuation.yield(value)
        }
        continuation.finish()
      }

      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }

  var isAwaitingPaymentDecisionStream: AsyncStream<Bool> {
    AsyncStream { continuation in
      let task = Task { [self] in
        for await value in $isAwaitingPaymentDecision.values {
          continuation.yield(value)
        }
        continuation.finish()
      }

      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }

  var isLaunchingPaymentMethodStream: AsyncStream<Bool> {
    AsyncStream { continuation in
      let task = Task { [self] in
        for await value in $isLaunchingPaymentMethod.values {
          continuation.yield(value)
        }
        continuation.finish()
      }

      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }

  var currentState: PrimerCheckoutState { internalState }

  var currentNavigationState: CheckoutNavigationState { navigationState }

  var navigationStateStream: AsyncStream<CheckoutNavigationState> {
    AsyncStream { continuation in
      let task = Task { [self] in
        for await value in $navigationState.values {
          continuation.yield(value)
        }
        continuation.finish()
      }

      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }

  var checkoutNavigator: CheckoutNavigator { navigator }

  var availablePaymentMethods: [InternalPaymentMethod] = []
  var paymentMethodScopeCache: [String: any PrimerPaymentMethodScope] = [:]

  let vaultManager = VaultedPaymentMethodManager()

  var vaultedPaymentMethods: [PrimerHeadlessUniversalCheckout.VaultedPaymentMethod] {
    vaultManager.methods
  }

  var selectedVaultedPaymentMethod: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod? {
    vaultManager.selectedMethod
  }

  var isVaultEditing: Bool {
    vaultManager.isEditing
  }

  var isInitScreenEnabled: Bool { settings.uiOptions.isInitScreenEnabled }
  var isSuccessScreenEnabled: Bool { settings.uiOptions.isSuccessScreenEnabled }
  var isErrorScreenEnabled: Bool { settings.uiOptions.isErrorScreenEnabled }
  var cardFormUIOptions: PrimerCardFormUIOptions? { settings.uiOptions.cardFormUIOptions }
  var dismissalMechanism: [DismissalMechanism] { settings.uiOptions.dismissalMechanism }
  var is3DSSanityCheckEnabled: Bool { settings.debugOptions.is3DSSanityCheckEnabled }

  let presentationContext: PresentationContext

  var cachedPaymentMethodSelection: (any PaymentMethodSelectionScopeInternal)?

  var paymentMethodSelection: PrimerPaymentMethodSelectionScope { paymentMethodSelectionInternal }

  var paymentMethodSelectionInternal: any PaymentMethodSelectionScopeInternal {
    if let cachedPaymentMethodSelection { return cachedPaymentMethodSelection }
    let scope = DefaultPaymentMethodSelectionScope(
      checkoutScope: self,
      analyticsInteractor: analyticsInteractor
    )
    cachedPaymentMethodSelection = scope
    return scope
  }

  var currentPaymentMethodScope: (any PrimerPaymentMethodScope)?

  /// What a retry re-runs.
  private enum PaymentAttempt {
    /// Opens the method again, as picking it from the list does.
    case restart(InternalPaymentMethod)
    /// Submits the details the method already collected.
    case resubmit(any PrimerPaymentMethodScope)
    case vaulted
  }

  private var lastPaymentAttempt: PaymentAttempt?
  /// The shopper sees the message of a merchant abort; matched by error, so a later failure shows the standard text.
  private var merchantAbort: (diagnosticsId: String, message: String)?
  private var pendingDecision: CancellableOneShot<PrimerPaymentCreationDecision>?
  /// Set when a close that started dropped the merchant's decision, until the shopper drags the sheet back.
  private var closeDroppedDecision = false
  /// A start that a close dropped with no pay tap to repeat it, restarted once its run ended if the shopper stays.
  private var startDroppedByClose: (run: Task<Void, Never>?, restart: @MainActor () -> Void)?
  /// The method whose decision a starting close dropped on its own screen, kept until that method's run reads it.
  private var decisionDroppedByClose: String?
  /// Kept after a later state write, such as a rejected pick, because the session reports nothing after the success.
  private(set) var hasPaid = false
  /// The merchant's decision on a method that opens its own sheet once picked, asked before the method opens.
  private var launchGate: Task<Void, Never>? {
    didSet {
      isLaunchingPaymentMethod = launchGate != nil
      // As the Drop-in's loading screen, the list shows the wait and takes no new taps.
      cachedPaymentMethodSelection?.setLoading(isLaunchingPaymentMethod)
    }
  }
  /// The method screen the merchant approved at selection, so its payment does not ask again.
  private var approvedLaunch: CheckoutNavigationState?
  private var navigationObservationTask: Task<Void, Never>?
  private var isReloading = false
  private let navigator: CheckoutNavigator
  private var configurationService: ConfigurationService?
  private var paymentMethodsInteractor: GetPaymentMethodsInteractor?
  private var analyticsTracker: CheckoutAnalyticsTracker?
  private var lastAnalyticsTask: Task<Void, Never>?
  private var analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol?
  var accessibilityAnnouncementService: AccessibilityAnnouncementService?
  var selectedPaymentMethodName: String?
  private let clientToken: String
  private let settings: PrimerSettings
  private let reportInitFailure: (PrimerError) -> Void
  private let sendLog: CheckoutAnalyticsTracker.SendLog

  /// True when driven by inline embedding (`PrimerCheckoutSession`); false for the modal
  /// `PrimerCheckout` path. Inline embedding must not auto-route to a single payment method on
  /// launch (the merchant's own view owns that).
  private let isInlineFlow: Bool
  private let canPayWithApplePay: () -> Bool
  /// Another checkout installed its setup over this one's, so a payment here would run on that one's client token.
  private let isReplaced: @MainActor () -> Bool

  init(
    clientToken: String,
    settings: PrimerSettings,
    navigator: CheckoutNavigator,
    presentationContext: PresentationContext = .fromPaymentSelection,
    isInlineFlow: Bool = false,
    reportInitFailure: @escaping (PrimerError) -> Void = { CheckoutAnalyticsTracker.logInitFailed($0) },
    sendLog: @escaping CheckoutAnalyticsTracker.SendLog = CheckoutAnalyticsTracker.sendRemoteLog,
    canPayWithApplePay: @escaping () -> Bool = { ApplePayUtils.canMakeApplePayPayments() },
    isReplaced: @escaping @MainActor () -> Bool = { false }
  ) {
    self.clientToken = clientToken
    self.settings = settings
    self.navigator = navigator
    self.presentationContext = presentationContext
    self.isInlineFlow = isInlineFlow
    self.canPayWithApplePay = canPayWithApplePay
    self.isReplaced = isReplaced
    self.reportInitFailure = reportInitFailure
    self.sendLog = sendLog

    vaultManager.onSelectionChanged = { [weak self] _ in
      self?.cachedPaymentMethodSelection?.syncSelectedVaultedPaymentMethod()
    }
    // The presenter reads only the coordinator.
    navigator.checkoutCoordinator.paymentOutlivesClose = { [weak self] in self?.outlivesClose == true }

    registerPaymentMethods()

    Task { [self] in
      // A failed setup already reported itself; loading after it would report a second failure.
      guard await setupInteractors() else { return }
      await loadPaymentMethods()
    }

    observeNavigationEvents()
  }

  /// Re-runs interactor setup and payment-method loading after the configuration is refreshed,
  /// resetting cached scopes so the session's sub-sessions rebind to fresh state. Drives the scope
  /// back to `.ready` (or `.failure`) via the same path as the initial load. Concurrent calls are ignored.
  func reload() async {
    guard !isReloading else { return }
    isReloading = true
    defer { isReloading = false }

    cachedPaymentMethodSelection = nil
    currentPaymentMethodScope = nil
    lastPaymentAttempt = nil
    paymentMethodScopeCache.removeAll()
    availablePaymentMethods = []

    guard await setupInteractors() else { return }
    await loadPaymentMethods()
  }

  private func registerPaymentMethods() {
    PaymentMethodRegistry.shared.reset()
    CardPaymentMethod.register()
    PayPalPaymentMethod.register()
    ApplePayPaymentMethod.register()
    // Without the Klarna SDK the method would list, then fail once the shopper picks a category.
    #if canImport(PrimerKlarnaSDK)
      KlarnaPaymentMethod.register()
    #endif
    if IPay88PaymentMethod.isSDKLinked {
      IPay88PaymentMethod.register()
    }
    AdyenKlarnaPaymentMethod.register()
    AchPaymentMethod.register()
    FormRedirectPaymentMethod.register()
    BillingAddressRedirectPaymentMethod.register()
    QRCodePaymentMethod.registerAll([.xfersPayNow, .rapydPromptPay, .omisePromptPay])

    let webRedirectTypes = PrimerAPIConfigurationModule.apiConfiguration?
      .paymentMethods?
      .filter { $0.implementationType == .webRedirect }
      .map(\.type) ?? []
    WebRedirectPaymentMethod.register(types: webRedirectTypes)

    if #available(iOS 16.0, *) {
      let backendDrivenTypes = PrimerAPIConfigurationModule.apiConfiguration?
        .paymentMethods?
        .filter(\.isBackendDriven)
        .map(\.type) ?? []
      BackendDrivenPaymentMethod.register(types: backendDrivenTypes)
    }
  }

  private func setupInteractors() async -> Bool {
    do {
      guard let container = await DIContainer.current else {
        throw ContainerError.containerUnavailable
      }

      let configService = try await container.resolve(ConfigurationService.self)
      configurationService = configService
      paymentMethodsInteractor = CheckoutComponentsPaymentMethodsBridge(
        configurationService: configService, canPayWithApplePay: canPayWithApplePay)

      analyticsInteractor = try? await container.resolve(
        CheckoutComponentsAnalyticsInteractorProtocol.self)
      analyticsTracker = CheckoutAnalyticsTracker(analyticsInteractor: analyticsInteractor)
      analyticsTracker?.sendLog = sendLog

      accessibilityAnnouncementService = try? await container.resolve(
        AccessibilityAnnouncementService.self)
      return true
    } catch {
      let primerError = PrimerError.invalidArchitecture(
        description: "Failed to setup interactors: \(error.localizedDescription)",
        recoverSuggestion: "Ensure proper SDK initialization"
      )
      logger.error(message: "Failed to setup interactors: \(primerError)", error: primerError)
      reportInitFailureIfStarting(primerError)
      updateNavigationState(.failure(primerError))
      updateState(.failure(primerError))
      return false
    }
  }

  private func loadPaymentMethods() async {
    if settings.uiOptions.isInitScreenEnabled {
      updateNavigationState(.loading)
    }

    do {
      // The shared core answers the manual-mode decision on the merchant's behalf, so a manual
      // session would tokenize and then wait on a payment nobody creates. Reject it up front.
      guard settings.paymentHandling != .manual else {
        throw PrimerError.invalidValue(
          key: "paymentHandling",
          value: settings.paymentHandling.rawValue,
          reason: "Checkout Components supports automatic payment handling only"
        )
      }

      // Inline embedding never shows the splash, so the pause would only delay the merchant's view.
      if isInitScreenEnabled, !isInlineFlow {
        try await Task.sleep(nanoseconds: 500_000_000)
      }

      guard let interactor = paymentMethodsInteractor else {
        throw PrimerError.invalidArchitecture(
          description: "GetPaymentMethodsInteractor not resolved",
          recoverSuggestion: "Ensure proper SDK initialization and dependency injection setup"
        )
      }

      availablePaymentMethods = try await interactor.execute()
      // Before the preload: a method scope's context depends on whether saved methods give it a way back.
      if availablePaymentMethods.count == 1, !isInlineFlow {
        await fetchVaultedPaymentMethods()
      }

      await preloadPaymentMethodScopes()
      // Closed while it loaded, so its only method must not open.
      if case .dismissed = internalState { return }

      if availablePaymentMethods.isEmpty || configurationService?.clientSession == nil {
        let error = PrimerError.missingPrimerConfiguration()
        reportInitFailureIfStarting(error)
        updateNavigationState(.failure(error))
        updateState(.failure(error))
      } else if let clientSession = configurationService?.clientSession {
        updateState(.ready(clientSession: clientSession))

        // Inline embedding must not auto-present a payment method on launch — the merchant's own
        // inline view renders once `.ready`, and the flow sheet appears only after the merchant
        // triggers it. Stay on selection so the inline host treats this as a non-flow state.
        // A returning shopper's saved methods live on the selection screen, so skip it only without any.
        // The modal flow opens its only method the way a row tap does, so the method starts and is selected too.
        if !hasAlternativeToCurrentMethod, !isInlineFlow,
          let singlePaymentMethod = availablePaymentMethods.first {
          guard !rejectsStart(of: singlePaymentMethod.type) else { return }
          // The card form selects on the shopper's first input.
          if singlePaymentMethod.type != PrimerPaymentMethodType.paymentCard.rawValue {
            trackInOrder { await $0.analyticsInteractor?.trackMethodSelected(singlePaymentMethod.type) }
          }
          handlePaymentMethodSelection(singlePaymentMethod)
        } else {
          updateNavigationState(.paymentMethodSelection)
        }
      }
    } catch {
      let primerError =
        error as? PrimerError
        ?? PrimerError.unknown(
          message: error.localizedDescription
        )

      reportInitFailureIfStarting(primerError)
      updateNavigationState(.failure(primerError))
      updateState(.failure(primerError))
    }
  }

  /// A refresh failure is one attempt the merchant hears about, not a failed start, and a closed checkout reports nothing.
  private func reportInitFailureIfStarting(_ error: PrimerError) {
    if case .dismissed = internalState { return }
    if !isReloading { reportInitFailure(error) }
  }

  /// A failed fetch counts as none: the shopper can still pay with the configured method.
  private func fetchVaultedPaymentMethods() async {
    guard let container = await DIContainer.current,
          let repository = try? await container.resolve(HeadlessRepository.self),
          let methods = try? await repository.fetchVaultedPaymentMethods()
    else { return }
    setVaultedPaymentMethods(methods)
  }

  /// Another configured method or a saved one, so the shopper has somewhere to go back to.
  /// Inline, a method left alone by hiding Apple Pay still has the merchant's list behind it.
  var hasAlternativeToCurrentMethod: Bool {
    availablePaymentMethods.count > 1 || !vaultedPaymentMethods.isEmpty
      || isInlineFlow && paymentMethodsInteractor?.hidApplePay == true
  }

  private func preloadPaymentMethodScopes() async {
    guard let container = await DIContainer.current else { return }

    for type in PaymentMethodRegistry.shared.registeredTypes {
      do {
        let scope = try await PaymentMethodRegistry.shared.createScope(
          for: type,
          checkoutScope: self,
          diContainer: container
        )
        if let scope {
          paymentMethodScopeCache[type] = scope
        }
      } catch {
        logger.warn(
          message: "Failed to pre-load scope for \(type): \(error.localizedDescription)"
        )
      }
    }
  }

  private func updateState(_ newState: PrimerCheckoutState) {
    if case .dismissed = internalState { return }
    internalState = newState

    trackInOrder { await $0.analyticsTracker?.trackStateChange(newState, availablePaymentMethods: $0.availablePaymentMethods.map(\.type)) }
  }

  /// Each event waits for the one asked for before it, so the funnel sees them in the checkout's order.
  private func trackInOrder(_ track: @escaping @MainActor (DefaultCheckoutScope) async -> Void) {
    let previous = lastAnalyticsTask
    lastAnalyticsTask = Task { [self] in
      await previous?.value
      await track(self)
    }
  }

  func updateNavigationState(_ newState: CheckoutNavigationState) {
    // A late payment step must not bring a closed checkout back on screen.
    if case .dismissed = internalState, newState != .dismissed { return }
    updateNavigationState(newState, syncToNavigator: true)
  }

  func updateNavigationState(_ newState: CheckoutNavigationState, syncToNavigator: Bool) {
    let previous = navigationState
    navigationState = newState
    // Closing the screen of a payment that completes on it does not leave its method.
    if !isCompletingPayment {
      trackInOrder { await $0.analyticsTracker?.trackNavigation(from: previous, to: newState) }
    }
    // Leaving the screen drops the merchant's pending answer, so a late one starts nothing.
    if newState != previous { cancelPendingLaunch() }

    endVaultEditing(unlessShowing: newState)
    trackLifecycle(for: newState)
    announceScreenChange(for: newState)

    // Update navigation based on state (only if not syncing from navigator to avoid loops)
    if syncToNavigator { syncNavigator(to: newState) }
  }

  private func syncNavigator(to state: CheckoutNavigationState) {
    switch state {
    case .loading:
      navigator.navigateToLoading()
    case .paymentMethodSelection:
      navigator.navigateToPaymentSelection()
    case .vaultedPaymentMethods:
      navigator.navigateToVaultedPaymentMethods()
    case let .deleteVaultedPaymentMethodConfirmation(method):
      navigator.navigateToDeleteVaultedPaymentMethodConfirmation(method)
    case .cvvRecapture:
      navigator.navigateToCvvRecapture()
    case let .paymentMethod(paymentMethodType):
      navigator.navigateToPaymentMethod(paymentMethodType, context: presentationContext)
    case .processing:
      navigator.navigateToProcessing()
    case let .success(result):
      // The view renders success from the scope; the route tells the UIKit presenter what a swipe ended.
      navigator.navigateToSuccess(result)
    case let .failure(error, checkoutData):
      navigator.navigateToError(error, checkoutData: checkoutData)
    case .dismissed:
      // Dismissal is handled by the view layer through onCompletion callback
      break
    }
  }

  /// Keeps the active scope, the selected name and the retry target in step with navigation.
  private func trackLifecycle(for state: CheckoutNavigationState) {
    // The approval covers only the screen it opened, not a later pay tap.
    if state != approvedLaunch { approvedLaunch = nil }
    switch state {
    case let .paymentMethod(type):
      currentPaymentMethodScope = paymentMethodScopeCache[type]
      lastPaymentAttempt = availablePaymentMethods.first { $0.type == type }.map(PaymentAttempt.restart)
    case .paymentMethodSelection:
      lastPaymentAttempt = nil
    case .success, .dismissed:
      selectedPaymentMethodName = nil
      lastPaymentAttempt = nil
    case .failure:
      selectedPaymentMethodName = nil
    default:
      break
    }
  }

  private func observeNavigationEvents() {
    navigationObservationTask = Task { @MainActor [weak self] in
      guard let self else { return }
      // The stream buffers, so a route the coordinator has already left is skipped; the current one arrives on its own.
      for await route in navigator.navigationEvents where route == navigator.checkoutCoordinator.currentRoute {
        let newNavigationState: CheckoutNavigationState
        switch route {
        case .loading:
          newNavigationState = .loading
        case .paymentMethodSelection:
          newNavigationState = .paymentMethodSelection
        case .vaultedPaymentMethods:
          newNavigationState = .vaultedPaymentMethods
        case let .deleteVaultedPaymentMethodConfirmation(method):
          newNavigationState = .deleteVaultedPaymentMethodConfirmation(method)
        case .cvvRecapture:
          newNavigationState = .cvvRecapture
        case let .paymentMethod(paymentMethodType, _):
          newNavigationState = .paymentMethod(paymentMethodType)
        case .processing:
          newNavigationState = .processing
        case let .failure(primerError, checkoutData):
          newNavigationState = .failure(primerError, checkoutData: checkoutData)
        default:
          continue
        }

        if navigationState != newNavigationState {
          updateNavigationState(newNavigationState, syncToNavigator: false)
        }
      }
    }
  }

  /// Returns the scope conforming to the requested protocol existential, preferring the active
  /// payment method. Resolving by the active scope first is deterministic even when several methods
  /// share one scope protocol (e.g. the three QR-code methods all conform to `PrimerQRCodeScope`).
  /// The cache fallback (used before a method is active) stays guarded by the debug assertion.
  func findScope<P>() -> P? {
    if let active = currentPaymentMethodScope as? P { return active }
    let matches = paymentMethodScopeCache.values.filter { $0 is P }
    assert(matches.count <= 1, "Multiple cached scopes conform to \(P.self); match is nondeterministic")
    return matches.first as? P
  }

  /// Drops the merchant's pending decision, so a late answer starts nothing.
  func cancelPaymentDecision() {
    pendingDecision?.cancel()
  }

  /// Drops the merchant's pending decision and a picked method waiting on it, so a closed checkout starts nothing on a late answer.
  /// - Returns: Whether the merchant was deciding.
  @discardableResult
  func cancelPendingLaunch() -> Bool {
    let wasDeciding = pendingDecision != nil || closeDroppedDecision
    pendingDecision?.cancel()
    launchGate?.cancel()
    launchGate = nil
    return wasDeciding
  }

  /// The sheet that presents the checkout started to close. Its decision drops now, not when the close ends,
  /// so an answer during the close animation starts nothing; the finished close still reports it.
  func checkoutWillClose() {
    startDroppedByClose = startThisCloseDrops()
    if pendingDecision != nil, case let .paymentMethod(type) = navigationState {
      decisionDroppedByClose = type
      (paymentMethodScopeCache[type] as? AsksMerchantOnOpening)?.closeDropsDecision()
    }
    closeDroppedDecision = cancelPendingLaunch()
  }

  /// The loading screen has no row or pay button, so nothing else would start the lone method again,
  /// and a method that asks as it opens has no pay button either.
  private func startThisCloseDrops() -> (run: Task<Void, Never>?, restart: @MainActor () -> Void)? {
    if navigationState == .loading, let launchGate, let method = availablePaymentMethods.first {
      return (launchGate, { [weak self] in self?.handlePaymentMethodSelection(method) })
    }
    guard pendingDecision != nil, case let .paymentMethod(type) = navigationState,
          let scope = paymentMethodScopeCache[type] as? AsksMerchantOnOpening else { return nil }
    return (scope.activeRun, { [weak scope] in scope?.restartDroppedRun() })
  }

  /// Whether a close that started, not the shopper, dropped this method's decision. Answers once per drop.
  func takeDecisionDroppedByClose(of paymentMethodType: String) -> Bool {
    guard decisionDroppedByClose == paymentMethodType else { return false }
    decisionDroppedByClose = nil
    return true
  }

  /// The shopper dragged the sheet back, so nothing is reported and the merchant is asked again on the next pay tap,
  /// or at once for a lone method's launch or a method that asks as it opens, which have no pay tap.
  func checkoutDidStay() {
    closeDroppedDecision = false
    guard let dropped = startDroppedByClose else { return }
    startDroppedByClose = nil
    // A launch gate itself, so another close or leaving the screen cancels it; the dropped one holds the slot until it unwinds.
    launchGate = Task { [self] in
      await dropped.run?.value
      guard !Task.isCancelled else { return }
      launchGate = nil
      dropped.restart()
    }
  }

  /// The user backed out of the active payment method (closed a redirect/native sheet, declined,
  /// tapped cancel). Returns to the payment-method list — keeping the checkout session alive — when
  /// the method was opened from selection; dismisses the whole checkout when it was presented
  /// directly (no list to return to). Mirrors Drop-In's popToMainScreen-on-cancel. Payment FAILURES
  /// must use `handlePaymentError` instead (error screen + dismiss).
  /// - Parameter abandonsMethod: false when only the screen closes and the payment still runs.
  func cancelActivePaymentMethod(returnToSelection: Bool, abandonsMethod: Bool = true) {
    if abandonsMethod {
      trackInOrder { await $0.analyticsTracker?.trackMethodLeft(nil, reason: .shopperCancel) }
    }
    if returnToSelection {
      // Navigation-only: leaves the checkout state at `.ready` so no terminal outcome is delivered.
      // In the inline flow this closes the sheet and reveals the merchant's embedded list; in the
      // modal flow it re-renders the selection screen. Reset the cached scope's one-shot start guard
      // so re-selecting the same method restarts its flow instead of showing a stale screen.
      currentPaymentMethodScope?.prepareForReentry()
      // The swipe that dropped a start has finished, so a later sheet that stays restarts nothing.
      startDroppedByClose = nil
      updateNavigationState(.paymentMethodSelection)
    } else {
      onDismiss()
    }
  }

  /// Stops what the running payment method left open, and leaves the checkout state as it is.
  func checkoutDidClose() {
    // The wait this stops stays on `.processing`, which would count as a payment that still runs.
    let leavesWait = isPayingElsewhere && navigationState == .processing
    currentPaymentMethodScope?.checkoutDidClose()
    if leavesWait { updateNavigationState(.paymentMethodSelection) }
    // A backend-driven flow blocks no other method, so one can run behind the current method.
    guard #available(iOS 16.0, *) else { return }
    paymentMethodScopeCache.values.forEach { ($0 as? DefaultBackendDrivenScope)?.checkoutDidClose() }
  }

  func onDismiss() { end(reportsDismissal: true) }

  /// - Parameter reportsDismissal: false when the checkout starts again, because the dismissed screen reports `.dismissed`.
  func end(reportsDismissal: Bool) {
    // A new scope may use the navigator by now, so a late step of the ended one must not empty it.
    if case .dismissed = internalState { return }
    // An unanswered gate would keep the payment task waiting after the checkout is gone.
    cancelPendingLaunch()
    // A sheet that stays after this restarts nothing; closeDroppedDecision stays, as the finished close reads it.
    startDroppedByClose = nil
    decisionDroppedByClose = nil
    checkoutDidClose()
    updateState(.dismissed)
    if reportsDismissal { updateNavigationState(.dismissed) }

    cachedPaymentMethodSelection = nil
    currentPaymentMethodScope = nil
    lastPaymentAttempt = nil
    paymentMethodScopeCache.removeAll()
    stopObservingNavigation()
    navigator.dismiss()
  }

  /// The observation keeps the scope alive, so a closed checkout is released only after this.
  func stopObservingNavigation() {
    navigationObservationTask?.cancel()
    navigationObservationTask = nil
  }

  /// Fails a method that cannot start before any of its UI shows. Not a payment attempt, so no funnel event.
  /// - Returns: true when the method cannot start.
  func rejectsStart(of type: String) -> Bool {
    // The modal keeps Apple Pay's own screen, which tells the shopper why they cannot pay.
    if !isInlineFlow, type == PrimerPaymentMethodType.applePay.rawValue, !canPayWithApplePay() { return false }
    guard let error = PaymentMethodStartCheck.error(
      starting: type,
      offered: availablePaymentMethods,
      deviceCannotPayWithApplePay: !canPayWithApplePay()
    ) else { return false }
    logger.warn(message: "[Checkout] \(type) cannot start: \(error.localizedDescription)")
    if case .dismissed = internalState { return true }
    internalState = .failure(error)
    // Inline, the error screen would open a sheet over the merchant's view.
    if !isInlineFlow { updateNavigationState(.failure(error)) }
    return true
  }

  /// True while Apple Pay after authorization or ACH after the mandate completes a payment, which a sheet swipe does not stop.
  /// Kept on the coordinator, the only part of the checkout that the presenter reads.
  var isCompletingPayment: Bool {
    get { navigator.checkoutCoordinator.isCompletingPayment }
    set { navigator.checkoutCoordinator.isCompletingPayment = newValue }
  }

  /// A payment that runs cannot be stopped, so nothing may start another one or navigate away from it.
  var isPaymentInProgress: Bool { navigationState == .processing || isCompletingPayment }

  /// A payment a close does not stop, so its outcome is still reported: one in progress, or a backend-driven one from its
  /// pay request on. The backend-driven one is not in progress, so it blocks no new payment.
  /// A wait for the shopper's app is not one: the close stops it.
  var outlivesClose: Bool {
    guard !isPaymentInProgress || isPayingElsewhere else { return true }
    guard #available(iOS 16.0, *) else { return false }
    return paymentMethodScopeCache.values.contains { ($0 as? DefaultBackendDrivenScope)?.holdsShopper == true }
  }

  /// A backend-driven run under way, also one before its pay request, which a reload would leave without its scope.
  var hasBackendDrivenRun: Bool {
    guard #available(iOS 16.0, *) else { return false }
    return paymentMethodScopeCache.values.contains { ($0 as? DefaultBackendDrivenScope)?.activeRun != nil }
  }

  func handlePaymentMethodSelection(_ method: InternalPaymentMethod) {
    guard !isPaymentInProgress else { return logger.debug(message: "Ignoring \(method.type) while a payment runs") }
    // The merchant is still deciding on the method picked or the payment submitted before.
    // After a success the payment would be refused, so the method's screen would only spin.
    guard launchGate == nil, pendingDecision == nil, !hasPaid else { return }
    guard onBeforePaymentCreate != nil, let scope = paymentMethodScopeCache[method.type], launchesOnSelection(scope) else {
      return open(method)
    }
    // As in the Drop-in, the merchant decides on a still screen, before the method's own sheet opens.
    launchGate = Task { [self] in
      if let adyenKlarna = scope as? DefaultAdyenKlarnaScope {
        let paysOnOpening = await adyenKlarna.hasSingleOption()
        // The shopper left during the fetch, so neither the merchant nor the funnel hears of this pick.
        guard !Task.isCancelled else { return }
        guard paysOnOpening else {
          launchGate = nil
          return open(method)
        }
      }
      var failure: Error?
      do { try await invokeBeforePaymentCreate(paymentMethodType: method.type) } catch { failure = error }
      guard !Task.isCancelled else { return }
      launchGate = nil
      guard let failure else {
        approvedLaunch = .paymentMethod(method.type)
        return open(method)
      }
      // A dropped handler starts nothing, as on every other gate.
      guard !(failure is CancellationError) else { return }
      // A retry asks the merchant again, as picking the method does.
      lastPaymentAttempt = .restart(method)
      handlePaymentError(failure as? PrimerError ?? .unknown(message: failure.localizedDescription))
    }
  }

  private func open(_ method: InternalPaymentMethod) {
    selectedPaymentMethodName = method.name
    if let scope = paymentMethodScopeCache[method.type] {
      scope.start()
    } else {
      logger.debug(message: "Payment method \(method.type) not implemented, showing placeholder")
    }
    updateNavigationState(.paymentMethod(method.type))
  }

  /// PayPal, web redirects, QR codes and an Apple Pay that can pay start paying the moment they are picked.
  /// Adyen Klarna does so only with a single option, which the launch gate fetches first.
  private func launchesOnSelection(_ scope: any PrimerPaymentMethodScope) -> Bool {
    switch scope {
    case is DefaultPayPalScope, is DefaultWebRedirectScope, is DefaultQRCodeScope, is DefaultAdyenKlarnaScope: true
    case let applePay as DefaultApplePayScope: applePay.isPresentable
    default: false
    }
  }

  /// Invokes the onBeforePaymentCreate callback if set, stores the idempotency key, and returns.
  /// Throws if the merchant aborts payment creation, and `CancellationError` when the attempt is cancelled,
  /// the checkout closes, the merchant drops the handler before answering, another payment still waits for the merchant
  /// or a payment already succeeded. Callers then stop without an error. Fails when another checkout replaced this one's setup.
  ///
  /// - Note: Uses `PrimerInternal.shared.currentIdempotencyKey` singleton for storage because the key
  ///   must flow to `PrimerAPI.headers` (an enum computed property in the core networking layer).
  ///   This matches the pattern used in Drop-In and Headless flows. A proper DI solution would require
  ///   refactoring the networking layer to use injected dependencies instead of the enum pattern.
  func invokeBeforePaymentCreate(paymentMethodType: String) async throws {
    // One payment at a time, as in the Drop-in: the merchant still decides on another one.
    guard pendingDecision == nil else { throw CancellationError() }
    try refusePaymentAfterOutcome(paymentMethodType)
    try refusePaymentWhenReplaced()
    // The merchant already answered when the shopper picked this method.
    if approvedLaunch == .paymentMethod(paymentMethodType) {
      approvedLaunch = nil
      return
    }
    // Paying selects the method. It waits for the queued events, so paying after an outcome starts a new attempt.
    await lastAnalyticsTask?.value
    await analyticsInteractor?.trackMethodSelected(paymentMethodType)
    try refusePaymentAfterOutcome(paymentMethodType)
    // Without a handler nothing below checks this, so a run the shopper left would still take an idempotency key.
    try Task.checkCancellation()
    try refusePaymentWhileAnotherRuns(paymentMethodType)
    try refusePaymentWhenReplaced()
    guard let callback = onBeforePaymentCreate else {
      // No imperative handler — fall back to the declarative idempotency-key provider.
      PrimerInternal.shared.currentIdempotencyKey = idempotencyKeyProvider?()
      return
    }

    let decision = try await paymentDecision(from: callback, paymentMethodType: paymentMethodType)
    try refusePaymentAfterOutcome(paymentMethodType)
    try Task.checkCancellation()
    try refusePaymentWhileAnotherRuns(paymentMethodType)
    try refusePaymentWhenReplaced()

    switch decision.type {
    case let .abort(errorMessage):
      // Reported as UNSELECTED, so the FAILURE that follows for this attempt is dropped.
      await analyticsTracker?.trackMethodLeft(paymentMethodType, reason: .merchantAbort)
      let error = PrimerError.merchantError(message: errorMessage ?? "Payment creation aborted")
      merchantAbort = errorMessage.flatMap { $0.isEmpty ? nil : (error.diagnosticsId, $0) }
      throw error
    case let .continue(idempotencyKey):
      // The imperative decision's key wins; fall back to the declarative provider only when it omits one.
      // TODO: Refactor to use DI when networking layer is updated to support injected dependencies
      PrimerInternal.shared.currentIdempotencyKey = idempotencyKey ?? idempotencyKeyProvider?()
    }
  }

  /// The session reports nothing after the checkout closed or paid, so no payment may start then, as in the Drop-in.
  private func refusePaymentAfterOutcome(_ paymentMethodType: String) throws {
    if case .dismissed = internalState { throw PrimerError.cancelled(paymentMethodType: paymentMethodType) }
    // Silent: the card and saved-card paths would show `.cancelled` as a failure over the delivered success.
    if hasPaid { throw CancellationError() }
  }

  private func refusePaymentWhileAnotherRuns(_ paymentMethodType: String) throws {
    // ACH marks its own payment as completing before it asks.
    let isCompletingAnother = isCompletingPayment && paymentMethodType != PrimerPaymentMethodType.stripeAch.rawValue
    if navigationState == .processing || isCompletingAnother { throw CancellationError() }
  }

  private func refusePaymentWhenReplaced() throws {
    if isReplaced() { throw PrimerError.invalidClientToken() }
  }

  private func paymentDecision(
    from callback: BeforePaymentCreateHandler,
    paymentMethodType: String
  ) async throws -> PrimerPaymentCreationDecision {
    // Again with no await before the slot is taken, so two payments that both passed the first check cannot both wait.
    guard pendingDecision == nil else { throw CancellationError() }
    isAwaitingPaymentDecision = true
    // The gate never times out. `try`, not `try?`, so an answer in time cancels the warning.
    let lateAnswerWarning = Task { [paymentDecisionWarningDelay] in
      try await Task.sleep(nanoseconds: paymentDecisionWarningDelay)
      Self.logger.warn(message: """
      The 'decisionHandler' of 'onBeforePaymentCreate' hasn't been called. \
      Make sure you call the decision handler otherwise the SDK will hang.
      """)
    }
    let pending = CancellableOneShot<PrimerPaymentCreationDecision>()
    pendingDecision = pending
    defer {
      lateAnswerWarning.cancel()
      isAwaitingPaymentDecision = false
      pendingDecision = nil
    }
    let data = PrimerCheckoutPaymentMethodData(type: PrimerCheckoutPaymentMethodType(type: paymentMethodType))
    let decision = try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        guard let answer = pending.attach(continuation) else { return }
        callback(data) { answer.resume(returning: $0) }
      }
    } onCancel: {
      pending.cancel()
    }
    // A close that came after the answer but before this task ran still starts nothing, as the launch gate's check does.
    if pending.wasCancelled {
      // A closed checkout still reports `.cancelled`, as it does for an answer after the close.
      try refusePaymentAfterOutcome(paymentMethodType)
      throw CancellationError()
    }
    return decision
  }

  func merchantAbortMessage(for error: PrimerError) -> String? {
    merchantAbort?.diagnosticsId == error.diagnosticsId ? merchantAbort?.message : nil
  }

  func handlePaymentSuccess(_ result: PaymentResult) {
    analyticsTracker?.logPaymentSucceeded(result)
    hasPaid = true
    updateState(.success(result))
    updateNavigationState(.success(result))
  }

  /// - Parameters:
  ///   - checkoutData: the payment the headless layer created before failing, if any.
  ///   - keepsScreen: true when another payment or method is on screen, so only the app hears of this failure.
  func handlePaymentError(_ error: PrimerError, checkoutData: PrimerCheckoutData? = nil, keepsScreen: Bool = false) {
    // The decline error carries the freshest status, so it wins over the create-time snapshot.
    let checkoutData = error.failedPaymentCheckoutData ?? checkoutData
    // With another method on screen, the open attempt is not the one that failed.
    analyticsTracker?.logPaymentFailed(
      error,
      checkoutData: checkoutData,
      paymentMethod: keepsScreen ? nil : attemptPaymentMethod,
      shopperSubmitted: !keepsScreen && shopperSubmitted
    )
    updateState(.failure(error, checkoutData: checkoutData))
    guard !keepsScreen else { return }
    // Note: Error callback is invoked via navigateToError in updateNavigationState
    updateNavigationState(.failure(error, checkoutData: checkoutData))
  }

  /// The method of the open attempt, for its outcome log.
  private var attemptPaymentMethod: String? {
    switch lastPaymentAttempt {
    case let .restart(method): method.type
    case let .resubmit(scope): paymentMethodScopeCache.first { $0.value === scope }?.key
    case .vaulted: selectedVaultedPaymentMethod?.paymentMethodType
    case nil: nil
    }
  }

  /// A card or saved-method payment the merchant let proceed, after which a cancel fails the checkout, as on Android.
  private var shopperSubmitted: Bool {
    switch lastPaymentAttempt {
    case .vaulted: true
    case .resubmit: attemptPaymentMethod == PrimerPaymentMethodType.paymentCard.rawValue
    case .restart, nil: false
    }
  }

  /// - Parameter scope: the payment method being paid with, or `nil` for a saved one.
  func startProcessing(payingWith scope: (any PrimerPaymentMethodScope)?) {
    lastPaymentAttempt = scope.map(PaymentAttempt.resubmit) ?? .vaulted
    updateNavigationState(.processing)
  }

  var processingScope: (any PrimerPaymentMethodScope)? {
    if case let .resubmit(scope) = lastPaymentAttempt { scope } else { nil }
  }

  func endExternalCompletionWait() -> Bool {
    (processingScope as? DefaultFormRedirectScope)?.endExternalCompletionWait() ?? false
  }

  /// The shopper pays in another app (BLIK, MB WAY, OVO or a QR code), which a closed checkout stops and reports as `.dismissed`.
  var isPayingElsewhere: Bool {
    (processingScope as? DefaultFormRedirectScope)?.isAwaitingExternalCompletion == true
      || (currentPaymentMethodScope as? DefaultQRCodeScope)?.isPaymentRunning == true
  }

  func holdExternalCompletionWait(_ isHeld: Bool) {
    (processingScope as? DefaultFormRedirectScope)?.holdExternalCompletionWait(isHeld)
  }

  var canRetryPayment: Bool { lastPaymentAttempt != nil }

  func trackFlowExit() async {
    await lastAnalyticsTask?.value
    await analyticsTracker?.trackFlowExited()
  }

  func retryPayment() {
    guard let lastPaymentAttempt else {
      return logger.warn(message: "Retry tapped with no recorded payment attempt, ignoring")
    }
    if case .restart = lastPaymentAttempt {
      // The error screen stays tappable until the view catches up, so only the first tap restarts.
      guard case .failure = navigationState else { return }
    }

    trackInOrder { await $0.analyticsTracker?.trackRetry() }

    switch lastPaymentAttempt {
    case let .restart(method):
      paymentMethodScopeCache[method.type]?.prepareForReentry()
      handlePaymentMethodSelection(method)
    case let .resubmit(scope):
      scope.submit()
    case .vaulted:
      updateNavigationState(.paymentMethodSelection)
    }
  }

  func setVaultedPaymentMethods(_ methods: [PrimerHeadlessUniversalCheckout.VaultedPaymentMethod]) {
    vaultManager.setMethods(methods)
  }

  func setSelectedVaultedPaymentMethod(
    _ method: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod?
  ) {
    vaultManager.setSelectedMethod(method)
  }

  func setVaultEditing(_ editing: Bool) {
    vaultManager.setEditing(editing)
  }

  /// Edit mode outlives the list's view, so leaving the vault flow any way (a sheet swipe too) ends it here.
  private func endVaultEditing(unlessShowing state: CheckoutNavigationState) {
    switch state {
    case .vaultedPaymentMethods, .deleteVaultedPaymentMethodConfirmation: break
    default: vaultManager.setEditing(false)
    }
  }

}

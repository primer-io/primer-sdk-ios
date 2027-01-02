//
//  CheckoutSDKInitializer.swift
//
//  Copyright © 2027 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerBDCCore
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

@available(iOS 15.0, *)
@MainActor
final class CheckoutSDKInitializer {

  struct InitializationResult {
    let checkoutScope: DefaultCheckoutScope
  }

  private let clientToken: String
  private let primerSettings: PrimerSettings
  private let primerTheme: PrimerCheckoutTheme
  private let navigator: CheckoutNavigator
  private let presentationContext: PresentationContext
  private let isInlineFlow: Bool
  private let configurationModule:
    (PrimerAPIConfigurationModuleProtocol & AnalyticsSessionConfigProviding)
  private var analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol?
  /// The container `initialize()` installed.
  private(set) var installedContainer: Container?
  /// The legacy session id this checkout set, so cleanup ends only its own.
  private var checkoutSessionId: String?

  /// The checkout set up last. Its running payment reads the client token that every checkout in the app shares.
  weak static var latestScope: DefaultCheckoutScope?
  private weak var checkoutScope: DefaultCheckoutScope?
  /// Sends the checkout-init-failed log of this setup and of the scope it builds; set before `initialize()`.
  var reportInitFailure: (PrimerError) -> Void = { CheckoutAnalyticsTracker.logInitFailed($0) }

  /// True once another checkout or flow replaced this one's container or legacy session id, so its payments would run on theirs.
  var mustSetUpAgain: Bool {
    get async {
      guard let installedContainer else { return true }
      return await (DIContainer.current as? Container) !== installedContainer
        || PrimerInternal.shared.checkoutSessionId != checkoutSessionId
    }
  }

  /// The container only, because Drop-in and Headless change the legacy session id while this checkout stays usable.
  var isContainerReplaced: Bool {
    guard let installedContainer else { return false }
    return (DIContainer.currentSync as? Container) !== installedContainer
  }

  /// Another checkout pays or is about to, and its steps read the client token that a new setup would replace.
  private var isClientTokenNeededElsewhere: Bool {
    guard let latest = Self.latestScope, latest !== checkoutScope else { return false }
    return latest.outlivesClose || latest.isPayingElsewhere || latest.isAwaitingPaymentDecision || latest.isLaunchingPaymentMethod
  }

  // MARK: - Initialization

  init(
    clientToken: String,
    primerSettings: PrimerSettings,
    primerTheme: PrimerCheckoutTheme = PrimerCheckoutTheme(),
    navigator: CheckoutNavigator,
    presentationContext: PresentationContext,
    isInlineFlow: Bool = false,
    configurationModule: (PrimerAPIConfigurationModuleProtocol & AnalyticsSessionConfigProviding) =
      PrimerAPIConfigurationModule()
  ) {
    self.clientToken = clientToken
    self.primerSettings = primerSettings
    self.primerTheme = primerTheme
    self.navigator = navigator
    self.presentationContext = presentationContext
    self.isInlineFlow = isInlineFlow
    self.configurationModule = configurationModule
  }

  func initialize() async throws -> InitializationResult {
    setupSDKIntegration()

    // Bridge: Register settings in old DI for core SDK compatibility
    // Core SDK (KlarnaHelpers, ACHHelpers, 3DS, etc.) uses PrimerSettings.current.
    // Cast to the protocol so the key matches the resolve site: PrimerSettings.current resolves
    // PrimerSettingsProtocol, and the container keys by the static type — registering the concrete
    // PrimerSettings keys it differently, so the settings would never be found.
    DependencyContainer.register(primerSettings as PrimerSettingsProtocol)

    let composableContainer = ComposableContainer(
      settings: primerSettings
    )
    installedContainer = composableContainer.diContainer
    try await composableContainer.configure()

    if let container = await DIContainer.current {
      analyticsInteractor = try? await container.resolve(
        CheckoutComponentsAnalyticsInteractorProtocol.self)
    }

    // Track SDK initialization start - after DI container is ready, before BE calls
    await trackSDKInitStart()

    try await initializeAPIConfiguration()

    await initializeAnalytics()

    // Track SDK initialization end - after all API calls complete
    await trackSDKInitEnd()

    let checkoutScope = createCheckoutScope()
    self.checkoutScope = checkoutScope
    // A load that ends after another checkout took over must not hide that one's payment.
    if !isContainerReplaced { Self.latestScope = checkoutScope }

    // Note: Navigation is handled by DefaultCheckoutScope.loadPaymentMethods() which:
    // - Waits for payment methods from server
    // - If single payment method: navigates directly to it (any type, not just cards)
    // - If multiple payment methods: shows payment method selection screen

    return InitializationResult(checkoutScope: checkoutScope)
  }

  /// Re-fetches the API configuration from the backend (the same fetch performed during
  /// `initialize()`), so `PrimerCheckoutSession.refresh()` picks up server-side changes.
  func refreshConfiguration() async throws {
    try await initializeAPIConfiguration()
  }

  /// Waits until no other checkout needs the shared client token.
  /// - Returns: false when the calling task was cancelled meanwhile.
  func waitForClientToken() async -> Bool {
    // Polled, because no stream emits for every change, such as a backend-driven run.
    while isClientTokenNeededElsewhere, !Task.isCancelled {
      try? await Task.sleep(nanoseconds: 200_000_000)
    }
    return !Task.isCancelled
  }

  /// A payment still in flight keeps the client token, because its 3DS or redirect step reads it. Another checkout
  /// may have installed its container since, so only this one's is cleared.
  @discardableResult
  func cleanup(keepingClientToken: Bool = false) -> Task<Void, Never> {
    // Ends the session Primer.shared.checkoutSessionIsActive() reports, as Drop-in dismiss and Headless cleanUp() do,
    // unless another checkout started its own since.
    if PrimerInternal.shared.checkoutSessionId == checkoutSessionId { PrimerInternal.shared.checkoutSessionId = nil }
    // Only this checkout's token goes, and none once another checkout started or still pays: it may use the same token.
    if !keepingClientToken, !isClientTokenNeededElsewhere,
       PrimerInternal.shared.checkoutSessionId == nil, AppState.current.clientToken == clientToken {
      PrimerAPIConfigurationModule.resetSession()
    }
    return Task { await clearInstalledContainer() }
  }

  /// Puts back what `cleanup()` cleared, for a checkout shown again while its payment still runs. Another checkout's stays.
  func restoreSetup() async {
    guard let installedContainer, await DIContainer.current == nil else { return }
    await DIContainer.setContainer(installedContainer)
    if PrimerInternal.shared.checkoutSessionId == nil { PrimerInternal.shared.checkoutSessionId = checkoutSessionId }
  }

  /// Clears the DI container only while it is the one `initialize()` installed, never another checkout's.
  private func clearInstalledContainer() async {
    guard let installedContainer else { return }
    await DIContainer.clearContainer(ifCurrent: installedContainer)
  }

  private func setupSDKIntegration() {
    PrimerInternal.shared.sdkIntegrationType = .checkoutComponents
    PrimerInternal.shared.sdkIntegrationProduct = .checkoutComponents
    PrimerInternal.shared.intent = .checkout
    checkoutSessionId = UUID().uuidString
    navigator.checkoutCoordinator.checkoutSessionId = checkoutSessionId
    PrimerInternal.shared.checkoutSessionId = checkoutSessionId
    RemoteLogContext.shared.checkoutSessionId = checkoutSessionId
  }

  private func initializeAPIConfiguration() async throws {
    BDCEngineProvider.warmUp(clientToken: clientToken)
    try await configurationModule.setupSession(
      forClientToken: clientToken,
      requestDisplayMetadata: true,
      requestClientTokenValidation: false,
      requestVaultedPaymentMethods: false
    )
    await ClientRequirements.checkConfiguration()
  }

  private func createCheckoutScope() -> DefaultCheckoutScope {
    DefaultCheckoutScope(
      clientToken: clientToken,
      settings: primerSettings,
      navigator: navigator,
      presentationContext: presentationContext,
      isInlineFlow: isInlineFlow,
      reportInitFailure: reportInitFailure,
      isReplaced: { [self] in isContainerReplaced }
    )
  }

  // MARK: - Analytics Initialization

  private func initializeAnalytics() async {
    let checkoutSessionId = PrimerInternal.shared.checkoutSessionId ?? UUID().uuidString
    let sdkVersion = VersionUtils.releaseVersionNumber ?? "unknown"

    guard
      let analyticsConfig = configurationModule.makeAnalyticsSessionConfig(
        checkoutSessionId: checkoutSessionId,
        clientToken: clientToken,
        sdkVersion: sdkVersion
      )
    else {
      return
    }

    guard let container = await DIContainer.current else { return }

    if let analyticsService = try? await container.resolve(
      CheckoutComponentsAnalyticsServiceProtocol.self) {
      await analyticsService.initialize(config: analyticsConfig)
    }
  }

  private func trackSDKInitStart() async {
    await analyticsInteractor?.trackSDKInitStart()
  }

  private func trackSDKInitEnd() async {
    await analyticsInteractor?.trackSDKInitEnd()
  }
}

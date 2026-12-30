//
//  CheckoutSDKInitializer.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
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
  private var isCleanedUp = false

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

    // Note: Navigation is handled by DefaultCheckoutScope.loadPaymentMethods() which:
    // - Waits for payment methods from server
    // - If single payment method: navigates directly to it (any type, not just cards)
    // - If multiple payment methods: shows payment method selection screen

    return InitializationResult(checkoutScope: checkoutScope)
  }

  /// Re-fetches the API configuration from the backend (the same fetch performed during
  /// `initialize()`), so `PrimerCheckoutSession.refresh()` picks up server-side changes.
  func refreshConfiguration() async throws {
    let sessionId = PrimerInternal.shared.checkoutSessionId
    let token = AppState.current.clientToken
    let configuration = AppState.current.apiConfiguration
    // A cached read would return the configuration from before the merchant's server-side update.
    ConfigurationCache.shared.clearCache()
    do {
      try await initializeAPIConfiguration()
    } catch {
      // The failed fetch cleared both, and the checkout needs them to keep taking payments.
      if !isCleanedUp, PrimerInternal.shared.checkoutSessionId == sessionId {
        AppState.current.clientToken = token
        AppState.current.apiConfiguration = configuration
      }
      throw error
    }
  }

  /// A payment still in flight keeps the client token, because its 3DS or redirect step reads it.
  func cleanup(keepingClientToken: Bool = false) {
    isCleanedUp = true
    // Only this checkout's token goes, so a checkout started since keeps its own.
    if !keepingClientToken, AppState.current.clientToken == clientToken {
      PrimerAPIConfigurationModule.resetSession()
    }
    Task {
      await DIContainer.clearContainer()
    }
  }

  private func setupSDKIntegration() {
    PrimerInternal.shared.sdkIntegrationType = .checkoutComponents
    PrimerInternal.shared.sdkIntegrationProduct = .checkoutComponents
    PrimerInternal.shared.intent = .checkout
    PrimerInternal.shared.checkoutSessionId = UUID().uuidString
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
      isInlineFlow: isInlineFlow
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

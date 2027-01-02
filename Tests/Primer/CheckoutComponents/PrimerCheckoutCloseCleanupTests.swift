//
//  PrimerCheckoutCloseCleanupTests.swift
//
//  Copyright © 2027 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// A close releases what the initializer that ran `initialize()` set up, although a parent update built a new view value
/// with a new initializer since: the close probe for a SwiftUI host, `onDisappear` for the presenter's sheet.
/// A tab switch is no close, so a checkout that lost its setup to a newer one sets itself up again when its tab shows.
@available(iOS 15.0, *)
@MainActor
final class PrimerCheckoutCloseCleanupTests: XCTestCase {

  private enum Host { case swiftUI, presenter, tab, navigation }

  private let clientToken = MockAppState.mockClientToken
  /// No other test uses it, so a checkout an earlier test left cannot clear it. It must decode, or any read of the token clears it.
  private let newerClientToken = IPay88TestData.requiredActionToken(["accessToken": "newer-checkout"])
  private let model = Model()
  private let navigator = CheckoutNavigator(coordinator: CheckoutCoordinator())
  private var host: UIViewController?
  private var window: UIWindow?
  private var outcomes: [PrimerCheckoutState] = []
  private var reportedInitFailures: [PrimerError] = []

  override func setUp() async throws {
    try await super.setUp()
    await ContainerTestHelpers.resetSharedContainer()
    let apiClient = MockPrimerAPIClient()
    apiClient.mockedNetworkDelay = 0
    apiClient.fetchConfigurationResult = (Mocks.createMockAPIConfiguration(clientSession: nil, paymentMethods: []), nil)
    PrimerAPIConfigurationModule.apiClient = apiClient
  }

  override func tearDown() async throws {
    window?.isHidden = true
    window?.rootViewController = nil
    window = nil
    host = nil
    // why: a closed checkout clears the container from a task of its own, so let it run before the next test
    try await Task.sleep(nanoseconds: 100_000_000)
    await ContainerTestHelpers.resetSharedContainer()
    PrimerAPIConfigurationModule.apiClient = nil
    PrimerAPIConfigurationModule.resetSession()
    ConfigurationCache.shared.clearCache()
    SDKSessionHelper.tearDown()
    PrimerInternal.shared.checkoutSessionId = nil
    PrimerInternal.shared.sdkIntegrationType = nil
    PrimerInternal.shared.intent = nil
    try await super.tearDown()
  }

  func test_swiftUIHostClose_afterAParentUpdate_releasesWhatItsInitializerSet() async throws {
    try await assertCloseReleasesWhatItsInitializerSet(in: .swiftUI)
  }

  func test_presenterClose_afterAParentUpdate_releasesWhatItsInitializerSet() async throws {
    try await assertCloseReleasesWhatItsInitializerSet(in: .presenter)
  }

  func test_swiftUIHostClose_whileAPaymentRuns_keepsTheClientToken() async throws {
    try await assertCloseWhileAPaymentRunsKeepsTheClientToken(in: .swiftUI)
  }

  func test_presenterClose_whileAPaymentRuns_keepsTheClientToken() async throws {
    try await assertCloseWhileAPaymentRunsKeepsTheClientToken(in: .presenter)
  }

  func test_swiftUIHostClose_leavesWhatANewerCheckoutSet() async throws {
    try await assertCloseLeavesWhatANewerCheckoutSet(in: .swiftUI)
  }

  func test_presenterClose_leavesWhatANewerCheckoutSet() async throws {
    try await assertCloseLeavesWhatANewerCheckoutSet(in: .presenter)
  }

  // MARK: - Shown again after a tab switch

  func test_tabShownAgain_whileANewerCheckoutIsOpen_setsItsCheckoutUpAgainAndReportsNoDismissal() async throws {
    // Given
    let tabs = try await showSettledCheckoutThenAnotherTab()
    let newerContainer = await installNewerCheckout()

    // When
    tabs.selectedIndex = 0

    // Then - its session has no payment methods, so each setup ends in one failure
    let isSetUpAgain = await waitUntil { self.outcomes.count == 2 }
    XCTAssertTrue(isSetUpAgain, "The checkout kept running on the newer one's setup")
    let current = await DIContainer.current as? Container
    XCTAssertNotNil(current)
    XCTAssertFalse(current === newerContainer)
    XCTAssertEqual(AppState.current.clientToken, clientToken)
    XCTAssertNotEqual(PrimerInternal.shared.checkoutSessionId, "newer-checkout")
    XCTAssertFalse(outcomes.contains(.dismissed))
  }

  func test_tabShownAgain_afterANewerCheckoutClosed_setsItsCheckoutUpAgain() async throws {
    // Given
    let tabs = try await showSettledCheckoutThenAnotherTab()
    await DIContainer.clearContainer()
    PrimerAPIConfigurationModule.resetSession()
    PrimerInternal.shared.checkoutSessionId = nil

    // When
    tabs.selectedIndex = 0

    // Then
    let isSetUpAgain = await waitUntil { self.outcomes.count == 2 }
    XCTAssertTrue(isSetUpAgain, "The checkout has no setup to pay with")
    XCTAssertEqual(AppState.current.clientToken, clientToken)
    XCTAssertNotNil(PrimerInternal.shared.checkoutSessionId)
    XCTAssertNotNil(DIContainer.currentSync)
  }

  func test_tabShownAgain_whileItsOwnPaymentRuns_keepsTheCheckout() async throws {
    // Given
    let tabs = try await showSettledCheckoutThenAnotherTab()
    navigator.checkoutCoordinator.isCompletingPayment = true
    let newerContainer = await installNewerCheckout()

    // When
    tabs.selectedIndex = 0
    // why: asserting that nothing is set up again, so give the setup time to run
    try await Task.sleep(nanoseconds: 300_000_000)

    // Then
    let current = await DIContainer.current as? Container
    XCTAssertTrue(current === newerContainer)
    XCTAssertEqual(AppState.current.clientToken, newerClientToken)
  }

  func test_tabShownAgain_whileTheNewerCheckoutPays_leavesItsClientToken() async throws {
    // Given
    let tabs = try await showSettledCheckoutThenAnotherTab()
    let newerContainer = await installNewerCheckout()
    let newerScope = startPaymentInNewerCheckout()

    // When
    tabs.selectedIndex = 0
    // why: asserting that nothing is set up again, so give the setup time to run
    try await Task.sleep(nanoseconds: 300_000_000)

    // Then
    let current = await DIContainer.current as? Container
    XCTAssertTrue(current === newerContainer)
    XCTAssertEqual(AppState.current.clientToken, newerClientToken)
    XCTAssertTrue(newerScope.isCompletingPayment)
  }

  // The tab left during the wait cancels it, and the next appearance waits again.
  func test_tabLeftWhileTheNewerCheckoutPays_setsItsCheckoutUpAgainOnceThatPaymentEnds() async throws {
    // Given
    let tabs = try await showSettledCheckoutThenAnotherTab()
    let newerContainer = await installNewerCheckout()
    let newerScope = startPaymentInNewerCheckout()
    for index in [0, 1, 0] {
      tabs.selectedIndex = index
      try await Task.sleep(nanoseconds: 300_000_000)
    }
    let whileItPays = await DIContainer.current as? Container
    XCTAssertTrue(whileItPays === newerContainer, "The checkout took the setup from one that pays")

    // When
    newerScope.isCompletingPayment = false

    // Then
    let isSetUpAgain = await waitUntil { self.outcomes.count == 2 }
    XCTAssertTrue(isSetUpAgain, "The checkout never set itself up after the other one paid")
    XCTAssertEqual(AppState.current.clientToken, clientToken)
    XCTAssertFalse(outcomes.contains(.dismissed))
  }

  func test_tabShownAgain_withoutANewerCheckout_keepsTheCheckout() async throws {
    // Given
    let tabs = try await showSettledCheckoutThenAnotherTab()
    let checkoutSessionId = PrimerInternal.shared.checkoutSessionId

    // When
    tabs.selectedIndex = 0
    // why: asserting that nothing is set up again, so give the setup time to run
    try await Task.sleep(nanoseconds: 300_000_000)

    // Then
    XCTAssertNotNil(checkoutSessionId)
    XCTAssertEqual(PrimerInternal.shared.checkoutSessionId, checkoutSessionId)
  }

  func test_tabShownAgain_afterTheCheckoutWasDismissed_staysEnded() async throws {
    // Given
    let tabs = try await showSettledCheckoutThenAnotherTab()
    tabs.selectedIndex = 0
    CheckoutSDKInitializer.latestScope?.onDismiss()
    let isDismissed = await waitUntil { self.outcomes.last == .dismissed }
    XCTAssertTrue(isDismissed)

    // When
    for index in [1, 0] {
      tabs.selectedIndex = index
      // why: asserting that nothing is set up again, so give the setup time to run
      try await Task.sleep(nanoseconds: 300_000_000)
    }

    // Then
    XCTAssertEqual(outcomes.count, 2, "Got \(outcomes)")
  }

  // MARK: - The same view presented again after a close

  func test_viewPresentedAgain_afterItsCheckoutClosed_startsAFreshCheckout() async throws {
    // Given
    let (navigation, screen) = try await showSettledCheckoutOnAPushedScreen()
    navigation.popViewController(animated: false)
    let isClosed = await waitUntil { await DIContainer.current == nil }
    XCTAssertTrue(isClosed)

    // When
    navigation.pushViewController(screen, animated: false)

    // Then - its session has no payment methods, so each setup ends in one failure
    let isFresh = await waitUntil { self.outcomes.count == 2 }
    XCTAssertTrue(isFresh, "The view shows the checkout that ended")
    XCTAssertEqual(AppState.current.clientToken, clientToken)
    XCTAssertNotNil(DIContainer.currentSync)
  }

  func test_viewPresentedAgain_afterItReportedDismissed_reportsTheFreshCheckoutsOutcome() async throws {
    // Given
    let (navigation, screen) = try await showSettledCheckoutOnAPushedScreen()
    CheckoutSDKInitializer.latestScope?.onDismiss()
    let isDismissed = await waitUntil { self.outcomes.last == .dismissed }
    XCTAssertTrue(isDismissed)
    navigation.popViewController(animated: false)
    try await Task.sleep(nanoseconds: 300_000_000)

    // When
    navigation.pushViewController(screen, animated: false)

    // Then
    let isReported = await waitUntil { self.outcomes.count == 3 }
    XCTAssertTrue(isReported, "The fresh checkout reported nothing, got \(outcomes)")
    guard case .failure = outcomes.last else { return XCTFail("Got \(outcomes)") }
  }

  func test_viewPresentedAgain_whileItsPaymentStillRuns_keepsThatCheckout() async throws {
    // Given
    let (navigation, screen) = try await showSettledCheckoutOnAPushedScreen()
    let payingScope = try XCTUnwrap(CheckoutSDKInitializer.latestScope)
    payingScope.isCompletingPayment = true
    navigation.popViewController(animated: false)
    try await Task.sleep(nanoseconds: 300_000_000)

    // When
    navigation.pushViewController(screen, animated: false)
    // why: asserting that nothing is set up again, so give the setup time to run
    try await Task.sleep(nanoseconds: 300_000_000)

    // Then
    XCTAssertTrue(CheckoutSDKInitializer.latestScope === payingScope, "A second checkout started next to a payment")
    XCTAssertNotEqual(payingScope.currentState, .dismissed)
    // A retry after a decline still pays, so this must not throw.
    payingScope.isCompletingPayment = false
    try await payingScope.invokeBeforePaymentCreate(paymentMethodType: PrimerPaymentMethodType.paymentCard.rawValue)
  }

  // MARK: - Closed while it still loads

  func test_closeWhileItLoads_dropsWhatTheLoadReturns() async throws {
    // Given
    let (navigation, screen) = try await showLoadingCheckoutOnAPushedScreen()

    // When - the load ends after the close
    navigation.popViewController(animated: false)
    try await Task.sleep(nanoseconds: 1_200_000_000)

    // Then
    XCTAssertTrue(outcomes.isEmpty, "The closed checkout reported \(outcomes)")
    XCTAssertNil(AppState.current.clientToken, "The late load left its client token")
    XCTAssertNil(PrimerInternal.shared.checkoutSessionId)
    XCTAssertNil(DIContainer.currentSync)
    XCTAssertNil(screen.parent)
  }

  func test_closeWhileItLoads_thenItsLoadFails_reportsNothing() async throws {
    // Given
    (PrimerAPIConfigurationModule.apiClient as? MockPrimerAPIClient)?.fetchConfigurationResult = (nil, TestError.networkFailure)
    let (navigation, _) = try await showLoadingCheckoutOnAPushedScreen()

    // When
    navigation.popViewController(animated: false)
    try await Task.sleep(nanoseconds: 1_200_000_000)

    // Then
    XCTAssertTrue(outcomes.isEmpty, "The closed checkout reported \(outcomes)")
  }

  func test_viewPresentedAgain_whileTheClosedCheckoutStillLoads_runsOnlyTheNewOne() async throws {
    // Given
    let (navigation, screen) = try await showLoadingCheckoutOnAPushedScreen()
    navigation.popViewController(animated: false)
    try await Task.sleep(nanoseconds: 100_000_000)

    // When - both loads end
    navigation.pushViewController(screen, animated: false)
    try await Task.sleep(nanoseconds: 2_000_000_000)

    // Then - its session has no payment methods, so each setup that runs reports one failure
    XCTAssertEqual(outcomes.count, 1, "Got \(outcomes)")
    XCTAssertEqual(AppState.current.clientToken, clientToken)
    XCTAssertNotNil(PrimerInternal.shared.checkoutSessionId)
    XCTAssertNotNil(DIContainer.currentSync, "The late load cleared the new checkout's setup")
  }

  // MARK: - Cases

  private func assertCloseReleasesWhatItsInitializerSet(in host: Host) async throws {
    // Given
    try await showInitializedCheckout(in: host)
    try await rebuild()

    // When
    try await close(host)

    // Then
    let cleared = await waitUntil { await DIContainer.current == nil }
    XCTAssertTrue(cleared, "The close left the container the checkout installed")
    XCTAssertNil(AppState.current.clientToken)
    XCTAssertNil(PrimerInternal.shared.checkoutSessionId)
  }

  private func assertCloseWhileAPaymentRunsKeepsTheClientToken(in host: Host) async throws {
    // Given
    try await showInitializedCheckout(in: host)
    navigator.checkoutCoordinator.isCompletingPayment = true
    try await rebuild()

    // When
    try await close(host)

    // Then
    XCTAssertEqual(AppState.current.clientToken, clientToken)
  }

  private func assertCloseLeavesWhatANewerCheckoutSet(in host: Host) async throws {
    // Given
    try await showInitializedCheckout(in: host)
    try await rebuild()
    let newerContainer = await installNewerCheckout()

    // When
    try await close(host)
    // why: the clear runs in a task of its own, so give it time to run
    try await Task.sleep(nanoseconds: 100_000_000)

    // Then
    let current = await DIContainer.current
    XCTAssertTrue((current as? Container) === newerContainer)
    XCTAssertEqual(AppState.current.clientToken, newerClientToken)
    XCTAssertEqual(PrimerInternal.shared.checkoutSessionId, "newer-checkout")
  }

  // MARK: - checkout-init-failed

  // Its session has no payment methods, so the load fails before the checkout is ready.
  func test_firstLoadFails_reportsTheInitFailureOnce() async throws {
    // When
    show(in: .swiftUI)

    // Then
    let failed = await waitUntil { !self.outcomes.isEmpty }
    XCTAssertTrue(failed, "The checkout never reported its failed load")
    guard case let .failure(error, _) = outcomes.first else { return XCTFail("Expected a failure, got \(outcomes)") }
    XCTAssertEqual(reportedInitFailures.map(\.diagnosticsId), [error.diagnosticsId])
  }

  // A checkout that never became ready starts again, so the failure of its new setup is reported too.
  func test_tabShownAgain_afterItsLoadFailed_reportsTheNewSetupsFailureToo() async throws {
    // Given
    let tabs = try await showSettledCheckoutThenAnotherTab()
    _ = await installNewerCheckout()

    // When
    tabs.selectedIndex = 0

    // Then
    let isSetUpAgain = await waitUntil { self.outcomes.count == 2 }
    XCTAssertTrue(isSetUpAgain, "The checkout never set itself up again")
    XCTAssertEqual(reportedInitFailures.count, 2)
  }

  func test_tabShownAgain_afterItsCheckoutWasReady_reportsNoInitFailureWhenTheNewSetupFails() async throws {
    // Given - a card session, so the checkout becomes ready
    let apiClient = try XCTUnwrap(PrimerAPIConfigurationModule.apiClient as? MockPrimerAPIClient)
    apiClient.fetchConfigurationResult = (readyConfiguration(), nil)
    try await showInitializedCheckout(in: .tab)
    let isReady = await waitUntil {
      if case .ready = CheckoutSDKInitializer.latestScope?.currentState { return true }
      return false
    }
    XCTAssertTrue(isReady, "The checkout never became ready")
    let tabs = try XCTUnwrap(host as? UITabBarController)
    tabs.selectedIndex = 1
    try await Task.sleep(nanoseconds: 300_000_000)
    _ = await installNewerCheckout()
    apiClient.fetchConfigurationResult = (nil, PrimerError.unknown(message: "offline"))

    // When
    tabs.selectedIndex = 0

    // Then - the new setup fails, and the merchant hears of it
    let failed = await waitUntil { !self.outcomes.isEmpty }
    XCTAssertTrue(failed, "The new setup never failed")
    XCTAssertTrue(reportedInitFailures.isEmpty, "Reported \(reportedInitFailures)")
  }

  // MARK: - Helpers

  private func readyConfiguration() -> PrimerAPIConfiguration {
    Mocks.createMockAPIConfiguration(
      clientSession: ClientSession.APIResponse(clientSessionId: "client_session_id", paymentMethod: nil, order: nil, customer: nil, testId: nil),
      paymentMethods: [Mocks.PaymentMethods.paymentCardPaymentMethod]
    )
  }

  private func showInitializedCheckout(in host: Host) async throws {
    show(in: host)

    // The scope `initialize()` builds reports its payment through the coordinator, so it answers once it exists.
    let initialized = await waitUntil { [navigator] in
      navigator.checkoutCoordinator.isCompletingPayment = true
      defer { navigator.checkoutCoordinator.isCompletingPayment = false }
      return navigator.checkoutCoordinator.paymentOutlivesClose()
    }
    XCTAssertTrue(initialized, "The checkout never finished its initialization")
    XCTAssertEqual(AppState.current.clientToken, clientToken)
    XCTAssertNotNil(PrimerInternal.shared.checkoutSessionId)
    XCTAssertNotNil(DIContainer.currentSync)
  }

  private func show(in host: Host) {
    let root = Root(
      model: model,
      clientToken: clientToken,
      navigator: navigator,
      integrationType: host == .presenter ? .uiKit : .swiftUI,
      onCompletion: { [weak self] in self?.outcomes.append($0) },
      reportInitFailure: { [weak self] in self?.reportedInitFailures.append($0) }
    )
    let controller: UIViewController
    switch host {
    case .swiftUI:
      controller = UIHostingController(rootView: root)
    case .presenter:
      controller = PrimerSwiftUIBridgeViewController(swiftUIView: root)
    case .tab:
      let tabs = UITabBarController()
      tabs.viewControllers = [UIHostingController(rootView: root), UIViewController()]
      controller = tabs
    case .navigation:
      let navigation = UINavigationController()
      navigation.viewControllers = [UIViewController(), UIHostingController(rootView: root)]
      controller = navigation
    }
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = controller
    window.isHidden = false
    self.host = controller
    self.window = window
  }

  /// Its loading is over before the tab switch, so what the test sets for a newer checkout stays.
  private func showSettledCheckoutThenAnotherTab() async throws -> UITabBarController {
    try await showInitializedCheckout(in: .tab)
    let isSettled = await waitUntil { self.outcomes.count == 1 }
    XCTAssertTrue(isSettled, "The checkout never finished loading")
    let tabs = try XCTUnwrap(host as? UITabBarController)
    tabs.selectedIndex = 1
    try await Task.sleep(nanoseconds: 300_000_000)
    return tabs
  }

  /// A pop closes the checkout, while the test keeps the screen's controller and pushes it again.
  private func showSettledCheckoutOnAPushedScreen() async throws -> (UINavigationController, UIViewController) {
    try await showInitializedCheckout(in: .navigation)
    let isSettled = await waitUntil { self.outcomes.count == 1 }
    XCTAssertTrue(isSettled, "The checkout never finished loading")
    let navigation = try XCTUnwrap(host as? UINavigationController)
    return (navigation, try XCTUnwrap(navigation.topViewController))
  }

  /// Its backend setup answers half a second after it starts, whatever closes meanwhile.
  private func showLoadingCheckoutOnAPushedScreen() async throws -> (UINavigationController, UIViewController) {
    (PrimerAPIConfigurationModule.apiClient as? MockPrimerAPIClient)?.mockedNetworkDelay = 0.5
    show(in: .navigation)
    let isLoading = await waitUntil { DIContainer.currentSync != nil }
    XCTAssertTrue(isLoading, "The checkout never started to load")
    let navigation = try XCTUnwrap(host as? UINavigationController)
    return (navigation, try XCTUnwrap(navigation.topViewController))
  }

  /// What the `initialize()` of a second checkout replaces.
  private func installNewerCheckout() async -> Container {
    let container = Container()
    await DIContainer.setContainer(container)
    AppState.current.clientToken = newerClientToken
    PrimerInternal.shared.checkoutSessionId = "newer-checkout"
    return container
  }

  private func startPaymentInNewerCheckout() -> DefaultCheckoutScope {
    let scope = DefaultCheckoutScope(
      clientToken: newerClientToken,
      settings: PrimerSettings(),
      navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
    )
    scope.isCompletingPayment = true
    CheckoutSDKInitializer.latestScope = scope
    return scope
  }

  /// A parent update builds a new checkout value, and with it a new initializer that never ran; it renders before the close.
  private func rebuild() async throws {
    model.generation += 1
    host?.view.layoutIfNeeded()
    try await Task.sleep(nanoseconds: 100_000_000)
  }

  private func close(_ host: Host) async throws {
    switch host {
    case .swiftUI:
      model.isShown = false
    case .presenter, .tab, .navigation:
      window?.isHidden = true
      window?.rootViewController = nil
    }
    try await Task.sleep(nanoseconds: 300_000_000)
  }

  private func waitUntil(timeout: TimeInterval = 3, _ condition: () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if await condition() { return true }
      try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return await condition()
  }

  private final class Model: ObservableObject {
    @Published var isShown = true
    @Published var generation = 0
  }

  /// Builds a new checkout value, and with it a new initializer, on every update.
  private struct Root: View {
    @ObservedObject var model: Model
    let clientToken: String
    let navigator: CheckoutNavigator
    let integrationType: CheckoutComponentsIntegrationType
    let onCompletion: (PrimerCheckoutState) -> Void
    let reportInitFailure: (PrimerError) -> Void

    var body: some View {
      if model.isShown {
        InternalCheckout(
          clientToken: clientToken,
          settings: PrimerSettings(),
          theme: PrimerCheckoutTheme(),
          navigator: navigator,
          presentationContext: .direct,
          integrationType: integrationType,
          handlers: CheckoutHandlers(onBeforePaymentCreate: nil, onShippingAddressChange: nil, onShippingOptionChange: nil),
          onCompletion: onCompletion,
          reportInitFailure: reportInitFailure
        )
      }
    }
  }
}

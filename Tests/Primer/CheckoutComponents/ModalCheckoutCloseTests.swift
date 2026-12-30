//
//  ModalCheckoutCloseTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// An app that closes the modal checkout stops the payment method still running, as the inline session does.
/// A checkout only covered by a pushed screen keeps it running. The test host has no window scene and never shows a
/// presented controller, so this hosts the checkout in a window.
@available(iOS 15.0, *)
@MainActor
final class ModalCheckoutCloseTests: XCTestCase {

    private let repository = MockWebRedirectRepository()
    private let formRedirect = MockProcessFormRedirectPaymentInteractor()
    private let qrCode = MockProcessQRCodePaymentInteractor()
    private let qrCodePoll = AsyncStream<Void>.makeStream()
    private var window: UIWindow?

    override func setUp() async throws {
        try await super.setUp()
        PrimerInternal.shared.checkoutSessionId = nil
        await ContainerTestHelpers.resetSharedContainer()
    }

    override func tearDown() async throws {
        formRedirect.release()
        qrCodePoll.continuation.finish()
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        // A closed checkout clears the container from a task of its own, so let it run before the next test.
        try await Task.sleep(nanoseconds: 100_000_000)
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_checkoutViewGoingAway_stopsTheRunningPaymentMethod() async throws {
        // Given
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = try await UIHostingController(rootView: makeCheckout())
        window.isHidden = false
        self.window = window
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(repository.cancelPollingCallCount, 0)

        // When
        window.isHidden = true
        window.rootViewController = nil

        // Then
        try await waitUntil { self.repository.cancelPollingCallCount > 0 }
        XCTAssertEqual(repository.cancelPollingCallCount, 1)
    }

    func test_screenPushedOverTheCheckout_keepsTheMethodRunningUntilTheCheckoutIsGone() async throws {
        // Given
        let navigation = try await UINavigationController(rootViewController: UIHostingController(rootView: makeCheckout()))
        show(navigation)
        try await Task.sleep(nanoseconds: 300_000_000)

        // When
        navigation.pushViewController(UIViewController(), animated: false)
        try await Task.sleep(nanoseconds: 300_000_000)

        // Then
        XCTAssertEqual(repository.cancelPollingCallCount, 0)

        // When - the app drops the checkout for good
        navigation.setViewControllers([UIViewController()], animated: false)

        // Then
        try await waitUntil { self.repository.cancelPollingCallCount > 0 }
        XCTAssertEqual(repository.cancelPollingCallCount, 1)
    }

    func test_sheetStartingToClose_stopsTheRunningPaymentMethodAtOnce() async throws {
        // Given - the app keeps the sheet's controller, so SwiftUI releases none of the checkout's state
        let sheet = try await ClosingSheet(content: UIHostingController(rootView: makeCheckout()))
        show(sheet)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(repository.cancelPollingCallCount, 0)

        // When
        sheet.close()

        // Then
        XCTAssertEqual(repository.cancelPollingCallCount, 1)
    }

    func test_checkoutRemovedByTheViewAroundIt_stopsTheRunningPaymentMethod() async throws {
        // Given
        let host = try await CheckoutHost(checkout: makeCheckout())
        show(UIHostingController(rootView: host))
        try await Task.sleep(nanoseconds: 300_000_000)

        // When
        host.toggle.isShown = false

        // Then
        try await waitUntil { self.repository.cancelPollingCallCount > 0 }
        XCTAssertEqual(repository.cancelPollingCallCount, 1)
    }

    func test_otherTabSelected_keepsTheMethodRunning() async throws {
        // Given
        let tabs = UITabBarController()
        tabs.viewControllers = try await [UIHostingController(rootView: makeCheckout()), UIViewController()]
        show(tabs)
        try await Task.sleep(nanoseconds: 300_000_000)

        // When
        tabs.selectedIndex = 1
        try await Task.sleep(nanoseconds: 300_000_000)

        // Then
        XCTAssertEqual(repository.cancelPollingCallCount, 0)
    }

    func test_presenterSheetGoingAway_stopsTheRunningPaymentMethod() async throws {
        // Given - the checkout inside the bridge PrimerCheckoutPresenter shows as its sheet
        try await show(PrimerSwiftUIBridgeViewController(swiftUIView: makeCheckout()))
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(repository.cancelPollingCallCount, 0)

        // When
        window?.isHidden = true
        window?.rootViewController = nil

        // Then
        try await waitUntil { self.repository.cancelPollingCallCount > 0 }
        XCTAssertEqual(repository.cancelPollingCallCount, 1)
    }

    // MARK: - Leaving a payment made in another app, as the Drop-in: the checkout reports `.dismissed`

    func test_sheetStartingToClose_whileTheShopperApprovesInTheirApp_endsTheWaitAndReportsDismissedOnce() async throws {
        // Given
        var dismissals = 0
        let scope = try await makeBlikWait()
        let sheet = ClosingSheet(content: UIHostingController(rootView: makeCheckout(scope) { if $0 == .dismissed { dismissals += 1 } }))
        show(sheet)
        try await Task.sleep(nanoseconds: 300_000_000)

        // When - the shopper approves in their app after the close
        sheet.close()
        formRedirect.release()
        try await Task.sleep(nanoseconds: 300_000_000)

        // Then
        XCTAssertEqual(formRedirect.cancelPollingCallCount, 1)
        XCTAssertEqual(dismissals, 1)
        XCTAssertEqual(formRedirect.executeWasCancelled, true, "The payment resumed although the checkout closed")
    }

    func test_checkoutViewGoingAway_whileTheShopperApprovesInTheirApp_endsTheWaitAndReportsDismissedOnce() async throws {
        // Given
        var dismissals = 0
        let scope = try await makeBlikWait()
        show(UIHostingController(rootView: makeCheckout(scope) { if $0 == .dismissed { dismissals += 1 } }))
        try await Task.sleep(nanoseconds: 300_000_000)

        // When
        window?.isHidden = true
        window?.rootViewController = nil
        try await Task.sleep(nanoseconds: 300_000_000)

        // Then
        XCTAssertEqual(formRedirect.cancelPollingCallCount, 1)
        XCTAssertEqual(dismissals, 1)
    }

    // The presenter reports its own dismissal to its delegate.
    func test_presenterSheetGoingAway_whileTheShopperApprovesInTheirApp_endsTheWaitAndReportsNothing() async throws {
        // Given
        var dismissals = 0
        let scope = try await makeBlikWait()
        show(PrimerSwiftUIBridgeViewController(swiftUIView: makeCheckout(scope) { if $0 == .dismissed { dismissals += 1 } }))
        try await Task.sleep(nanoseconds: 300_000_000)

        // When
        window?.isHidden = true
        window?.rootViewController = nil
        try await Task.sleep(nanoseconds: 300_000_000)

        // Then
        XCTAssertEqual(formRedirect.cancelPollingCallCount, 1)
        XCTAssertEqual(dismissals, 0)
    }

    // A swipe starts the close well before the view goes away.
    func test_approvalDuringTheClose_resumesNothingAndReportsDismissedOnce() async throws {
        // Given
        var dismissals = 0
        let scope = try await makeBlikWait()
        // why: no reference to the host, so the closed checkout goes away as a closed sheet's does
        show(UIHostingController(rootView: makeCheckout(scope) { if $0 == .dismissed { dismissals += 1 } }))
        try await Task.sleep(nanoseconds: 300_000_000)

        // When - the swipe starts, the shopper approves in their app, then the close finishes
        try closeObservers(in: XCTUnwrap(window?.rootViewController)).forEach { try XCTUnwrap($0.onWillClose)() }
        formRedirect.release()
        // why: asserting that the payment does not resume, so give the run time to reach the resume
        try await Task.sleep(nanoseconds: 100_000_000)
        window?.isHidden = true
        window?.rootViewController = nil
        try await Task.sleep(nanoseconds: 300_000_000)

        // Then
        XCTAssertEqual(formRedirect.cancelPollingCallCount, 1)
        XCTAssertEqual(dismissals, 1)
        XCTAssertEqual(scope.navigationState, .paymentMethodSelection, "The payment resumed although the checkout closed")
        XCTAssertFalse(scope.isPayingOrOver, "The stopped wait counts as a payment that still runs")
    }

    // The close stops the wait, so no payment is left that needs the client token or an outcome to relay.
    func test_checkoutViewGoingAway_whileTheShopperApprovesInTheirApp_clearsTheClientToken() async throws {
        // Given
        let scope = try await makeBlikWait()
        AppState.current.clientToken = MockAppState.mockClientToken
        show(UIHostingController(rootView: makeCheckout(scope)))
        try await Task.sleep(nanoseconds: 300_000_000)

        // When
        window?.isHidden = true
        window?.rootViewController = nil
        try await Task.sleep(nanoseconds: 300_000_000)

        // Then
        XCTAssertNil(AppState.current.clientToken)
    }

    func test_presenterSheetGoingAway_whileTheShopperApprovesInTheirApp_clearsTheClientTokenAndOwesNothing() async throws {
        // Given
        let scope = try await makeBlikWait()
        AppState.current.clientToken = MockAppState.mockClientToken
        show(PrimerSwiftUIBridgeViewController(swiftUIView: makeCheckout(scope)))
        try await Task.sleep(nanoseconds: 300_000_000)

        // When
        window?.isHidden = true
        window?.rootViewController = nil
        try await Task.sleep(nanoseconds: 300_000_000)

        // Then
        XCTAssertNil(AppState.current.clientToken)
        XCTAssertFalse(scope.checkoutNavigator.checkoutCoordinator.owesOutcome)
    }

    func test_screenPushedOverTheCheckout_whileTheShopperApprovesInTheirApp_keepsTheWaitAndReportsNothing() async throws {
        // Given
        var dismissals = 0
        let scope = try await makeBlikWait()
        let navigation = UINavigationController(
            rootViewController: UIHostingController(rootView: makeCheckout(scope) { if $0 == .dismissed { dismissals += 1 } })
        )
        show(navigation)
        try await Task.sleep(nanoseconds: 300_000_000)

        // When
        navigation.pushViewController(UIViewController(), animated: false)
        try await Task.sleep(nanoseconds: 300_000_000)

        // Then
        XCTAssertEqual(formRedirect.cancelPollingCallCount, 0)
        XCTAssertEqual(dismissals, 0)
    }

    func test_sessionRefresh_whileTheShopperApprovesInTheirApp_keepsTheWait() async throws {
        defer { SDKSessionHelper.tearDown() }
        let readyScope = try await ContainerTestHelpers.createReadyCheckoutScope()
        try await waitUntil { readyScope.navigationState != .loading }
        let scope = try await makeBlikWait(on: readyScope)
        let session = PrimerCheckoutSession(clientToken: MockAppState.mockClientToken)
        let loop = Task { await session.observeCheckoutState(scope) }
        try await waitUntil { session.phase == .ready }
        XCTAssertEqual(session.phase, .ready, "A session that is not ready ignores every refresh")

        await session.refresh()

        XCTAssertTrue(scope.isPayingElsewhere, "The refresh dropped the wait")
        XCTAssertTrue(scope.isPayingOrOver, "A checkout shown again would start again and drop the wait")
        XCTAssertEqual(scope.navigationState, .processing)
        loop.cancel()
        await loop.value
    }

    func test_sheetStartingToClose_whileTheQRCodeShows_stopsItAndReportsDismissedOnce() async throws {
        // Given
        var dismissals = 0
        let scope = try await makeQRCodePolling()
        let sheet = ClosingSheet(content: UIHostingController(rootView: makeCheckout(scope) { if $0 == .dismissed { dismissals += 1 } }))
        show(sheet)
        try await Task.sleep(nanoseconds: 300_000_000)

        // When - the shopper pays the code after the close
        sheet.close()
        qrCodePoll.continuation.finish()
        try await Task.sleep(nanoseconds: 300_000_000)

        // Then
        XCTAssertEqual(qrCode.cancelPollingCallCount, 1)
        XCTAssertEqual(dismissals, 1)
    }

    func test_checkoutViewGoingAway_whileTheQRCodeShows_stopsItAndReportsDismissedOnce() async throws {
        // Given
        var dismissals = 0
        let scope = try await makeQRCodePolling()
        show(UIHostingController(rootView: makeCheckout(scope) { if $0 == .dismissed { dismissals += 1 } }))
        try await Task.sleep(nanoseconds: 300_000_000)

        // When
        window?.isHidden = true
        window?.rootViewController = nil
        try await Task.sleep(nanoseconds: 300_000_000)

        // Then
        XCTAssertEqual(qrCode.cancelPollingCallCount, 1)
        XCTAssertEqual(dismissals, 1)
    }

    func test_screenPushedOverTheCheckout_whileTheQRCodeShows_keepsItAndReportsNothing() async throws {
        // Given
        var dismissals = 0
        let scope = try await makeQRCodePolling()
        let navigation = UINavigationController(
            rootViewController: UIHostingController(rootView: makeCheckout(scope) { if $0 == .dismissed { dismissals += 1 } })
        )
        show(navigation)
        try await Task.sleep(nanoseconds: 300_000_000)

        // When
        navigation.pushViewController(UIViewController(), animated: false)
        try await Task.sleep(nanoseconds: 300_000_000)

        // Then
        XCTAssertEqual(qrCode.cancelPollingCallCount, 0)
        XCTAssertEqual(dismissals, 0)
    }

    // MARK: - Helpers

    private func show(_ root: UIViewController) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = root
        window.isHidden = false
        self.window = window
    }

    /// A checkout already past initialization, on a redirect method whose polling the test watches.
    private func makeCheckout() async throws -> InternalCheckout {
        let scope = try await makeScope()
        scope.paymentMethodScopeCache["ADYEN_SOFORT"] = DefaultWebRedirectScope(
            paymentMethodType: "ADYEN_SOFORT",
            checkoutScope: scope,
            processWebRedirectInteractor: MockProcessWebRedirectPaymentInteractor(),
            repository: repository
        )
        scope.updateNavigationState(.paymentMethod("ADYEN_SOFORT"))
        return makeCheckout(scope)
    }

    private func makeCheckout(_ scope: DefaultCheckoutScope, onCompletion: ((PrimerCheckoutState) -> Void)? = nil) -> InternalCheckout {
        InternalCheckout(
            clientToken: MockAppState.mockClientToken,
            settings: PrimerSettings(),
            theme: PrimerCheckoutTheme(),
            navigator: scope.checkoutNavigator,
            presentationContext: .direct,
            integrationType: .uiKit,
            handlers: CheckoutHandlers(onBeforePaymentCreate: nil, onShippingAddressChange: nil, onShippingOptionChange: nil),
            onCompletion: onCompletion,
            checkoutScope: scope
        )
    }

    /// Without a container the scope's own setup ends in `.failure`; waiting keeps it from overwriting the state a test sets.
    private func makeScope() async throws -> DefaultCheckoutScope {
        let scope = DefaultCheckoutScope(
            clientToken: MockAppState.mockClientToken,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        try await waitUntil { if case .failure = scope.navigationState { true } else { false } }
        return scope
    }

    /// A BLIK payment opened from its screen, waiting for the shopper to approve in their app until `formRedirect` is released.
    private func makeBlikWait(on readyScope: DefaultCheckoutScope? = nil) async throws -> DefaultCheckoutScope {
        let scope = if let readyScope { readyScope } else { try await makeScope() }
        formRedirect.shouldCallOnPollingStarted = true
        formRedirect.shouldHold = true
        let blik = FormRedirectTestData.Constants.blikPaymentMethodType
        let method = DefaultFormRedirectScope(paymentMethodType: blik, checkoutScope: scope, processPaymentInteractor: formRedirect)
        scope.paymentMethodScopeCache[blik] = method
        scope.updateNavigationState(.paymentMethod(blik))
        method.updateField(.otpCode, value: FormRedirectTestData.Constants.validBlikCode)
        method.submit()
        _ = try await awaitValue(method.state, matching: { $0.status == .awaitingExternalCompletion })
        return scope
    }

    /// A QR code opened from its screen, polling until `qrCodePoll` finishes, after which the code is paid.
    private func makeQRCodePolling() async throws -> DefaultCheckoutScope {
        let scope = try await makeScope()
        qrCode.startPaymentResult = .success(QRCodeTestData.defaultPaymentData)
        qrCode.onPollAndComplete = { [stream = qrCodePoll.stream] in
            for await _ in stream {}
            return QRCodeTestData.successPaymentResult
        }
        let type = PrimerPaymentMethodType.xfersPayNow.rawValue
        let method = DefaultQRCodeScope(checkoutScope: scope, interactor: qrCode, paymentMethodType: type)
        scope.paymentMethodScopeCache[type] = method
        scope.updateNavigationState(.paymentMethod(type))
        method.start()
        try await waitUntil { self.qrCode.pollAndCompleteCallCount == 1 }
        return scope
    }

    /// SwiftUI adds the observers' controllers below the one that hosts the checkout.
    private func closeObservers(in controller: UIViewController) -> [SheetCloseObserver.Controller] {
        [controller as? SheetCloseObserver.Controller].compactMap { $0 } + controller.children.flatMap(closeObservers)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

/// An app view that shows the checkout behind an `if`.
@available(iOS 15.0, *)
private struct CheckoutHost: View {
    final class Toggle: ObservableObject {
        @Published var isShown = true
    }

    @ObservedObject var toggle = Toggle()
    let checkout: InternalCheckout

    var body: some View {
        if toggle.isShown { checkout } else { Color.clear }
    }
}

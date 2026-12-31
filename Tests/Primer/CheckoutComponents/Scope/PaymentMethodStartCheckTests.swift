//
//  PaymentMethodStartCheckTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// A method that cannot start fails before any of its UI shows, inline and in the modal.
@available(iOS 15.0, *)
@MainActor
final class PaymentMethodStartCheckTests: XCTestCase {

    private typealias Sent = FunnelAnalyticsInteractor.Sent

    private let card = Mocks.PaymentMethods.paymentCardPaymentMethod
    private let payPal = Mocks.PaymentMethods.paypalPaymentMethod
    private let applePay = ApplePayTestData.applePayPaymentMethod
    private let funnel = FunnelAnalyticsInteractor()
    private var sut: DefaultCheckoutScope!
    private var observation: Task<Void, Never>?

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        registerSettings(urlScheme: "testapp://payment", applePay: true)
    }

    override func tearDown() async throws {
        observation?.cancel()
        sut = nil
        SDKSessionHelper.tearDown()
        // The settings are global, and other tests expect the defaults.
        DependencyContainer.register(PrimerSettings() as PrimerSettingsProtocol)
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    // MARK: - Inline

    func test_onPaymentMethodSelected_typeNotInSession_failsWithoutNavigating() async throws {
        sut = try await makeScope([card])
        let selection = sut.paymentMethodSelectionInternal

        selection.onPaymentMethodSelected(paymentMethod: handBuilt(payPal))

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertNil(selection.currentState.selectedPaymentMethod)
        assertFailure(unableToPresent: payPal.type)
    }

    func test_onPaymentMethodSelected_applePayWithoutApplePayOptions_failsWithoutNavigating() async throws {
        registerSettings(urlScheme: "testapp://payment", applePay: false)
        sut = try await makeScope([card, applePay])

        sut.paymentMethodSelectionInternal.onPaymentMethodSelected(paymentMethod: handBuilt(applePay))

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        guard case .failure(.invalidMerchantIdentifier, _) = sut.currentState else {
            return XCTFail("Expected .failure(.invalidMerchantIdentifier), got \(sut.currentState)")
        }
    }

    func test_onPaymentMethodSelected_payPalWithoutUrlScheme_failsWithoutNavigating() async throws {
        registerSettings(urlScheme: nil, applePay: true)
        sut = try await makeScope([card, payPal])

        sut.paymentMethodSelectionInternal.onPaymentMethodSelected(paymentMethod: handBuilt(payPal))

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        guard case let .failure(.invalidValue(key, _, _, _), _) = sut.currentState else {
            return XCTFail("Expected .failure(.invalidValue), got \(sut.currentState)")
        }
        XCTAssertEqual(key, "urlScheme")
    }

    // A rejected start is not an SDK error, so no error log and no legacy SDK error event.
    func test_onPaymentMethodSelected_payPalWithoutUrlScheme_logsAWarningOnly() async throws {
        registerSettings(urlScheme: nil, applePay: true)
        sut = try await makeScope([card, payPal])
        let spy = installErrorSpy()

        sut.paymentMethodSelectionInternal.onPaymentMethodSelected(paymentMethod: handBuilt(payPal))

        XCTAssertEqual(spy.firedErrors, [])
        XCTAssertEqual(spy.messages(at: .error, containing: "urlScheme"), [])
        XCTAssertEqual(spy.messages(at: .warning, containing: "cannot start").count, 1)
    }

    // The list leaves Apple Pay out on such a device, so select answers as for any method the session does not offer.
    func test_onPaymentMethodSelected_applePayOnADeviceThatCannotPay_failsAsNotOffered() async throws {
        sut = try await makeScope([applePay, card], canPayWithApplePay: false)

        sut.paymentMethodSelectionInternal.onPaymentMethodSelected(paymentMethod: handBuilt(applePay))

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        assertFailure(unableToPresent: applePay.type)
    }

    // Alone, the list keeps Apple Pay, but inline there is no SDK screen to tell the shopper why.
    func test_onPaymentMethodSelected_soleApplePayOnADeviceThatCannotPay_failsWithoutNavigating() async throws {
        sut = try await makeScope([applePay], canPayWithApplePay: false)

        sut.paymentMethodSelectionInternal.onPaymentMethodSelected(paymentMethod: handBuilt(applePay))

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        assertFailure(unableToPresent: applePay.type)
    }

    // The same error as beside another method, where the list leaves Apple Pay out.
    func test_onPaymentMethodSelected_soleApplePayWithoutOptionsOnADeviceThatCannotPay_failsAsNotOffered() async throws {
        registerSettings(urlScheme: "testapp://payment", applePay: false)
        sut = try await makeScope([applePay], canPayWithApplePay: false)

        sut.paymentMethodSelectionInternal.onPaymentMethodSelected(paymentMethod: handBuilt(applePay))

        assertFailure(unableToPresent: applePay.type)
    }

    func test_onPaymentMethodSelected_offeredMethod_startsIt() async throws {
        sut = try await makeScope([card, payPal])

        sut.paymentMethodSelectionInternal.onPaymentMethodSelected(paymentMethod: handBuilt(card))

        XCTAssertEqual(sut.navigationState, .paymentMethod(card.type))
        guard case .ready = sut.currentState else { return XCTFail("Expected .ready, got \(sut.currentState)") }
    }

    func test_rejectedStart_sendsNoFunnelEvent() async throws {
        sut = try await makeScope([card])
        try await funnel.waitFor(.checkoutFlowStarted)

        sut.paymentMethodSelectionInternal.onPaymentMethodSelected(paymentMethod: handBuilt(payPal))

        try await funnel.settle()
        let sent = await funnel.sent
        XCTAssertEqual(sent, [Sent(.checkoutFlowStarted)])
    }

    func test_select_typeNotInSession_reachesOnCompletionAsFailure() async throws {
        sut = try await makeScope([card])
        let session = PrimerCheckoutSession(clientToken: TestData.Tokens.valid)
        let failed = expectation(description: "onCompletion got the failure")
        failed.assertForOverFulfill = false
        var completions: [PrimerCheckoutState] = []
        session.setCompletionHandler {
            completions.append($0)
            failed.fulfill()
        }
        observation = Task { [sut] in await session.observeCheckoutState(sut!) }
        try await withTimeout(2.0) { while session.phase != .ready { await Task.yield() } }

        try XCTUnwrap(session.selection).select(handBuilt(payPal))

        await fulfillment(of: [failed], timeout: 2)
        guard case let .failure(.unableToPresentPaymentMethod(type, _, _), _) = completions.first else {
            return XCTFail("Expected .failure(.unableToPresentPaymentMethod), got \(completions)")
        }
        XCTAssertEqual(type, payPal.type)
    }

    // A start rejected in the same step that first reads `selection` must not leave its list empty.
    func test_rejectedStartBeforeTheListLoads_stillListsTheMethods() async throws {
        sut = try await makeScope([card, payPal])
        let selection = sut.paymentMethodSelectionInternal

        selection.onPaymentMethodSelected(paymentMethod: CheckoutPaymentMethod(id: "x", type: "IDEAL", name: "iDEAL"))

        let state = try await awaitValue(selection.state, matching: { !$0.paymentMethods.isEmpty || $0.error != nil })
        XCTAssertEqual(state.paymentMethods.map(\.type), [card.type, payPal.type])
        XCTAssertNil(state.error)
    }

    // MARK: - Modal

    func test_modalAutoOpen_misconfiguredPayPal_showsTheErrorWithoutRetry() async throws {
        registerSettings(urlScheme: nil, applePay: true)
        sut = try await makeScope([payPal], isInlineFlow: false)

        guard case let .failure(.invalidValue(key, _, _, _), _) = sut.navigationState else {
            return XCTFail("Expected the error screen, got \(sut.navigationState)")
        }
        XCTAssertEqual(key, "urlScheme")
        XCTAssertFalse(sut.canRetryPayment)
        guard case .failure = sut.currentState else { return XCTFail("Expected .failure, got \(sut.currentState)") }
    }

    func test_modalRowTap_misconfiguredApplePay_showsTheErrorWithoutRetry() async throws {
        registerSettings(urlScheme: "testapp://payment", applePay: false)
        sut = try await makeScope([card, applePay], isInlineFlow: false)
        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)

        sut.paymentMethodSelection.onPaymentMethodSelected(paymentMethod: handBuilt(applePay))

        guard case .failure(.invalidMerchantIdentifier, _) = sut.navigationState else {
            return XCTFail("Expected the error screen, got \(sut.navigationState)")
        }
        XCTAssertFalse(sut.canRetryPayment)
    }

    // The modal keeps Apple Pay's own screen, which tells the shopper why they cannot pay.
    func test_modal_soleApplePayOnADeviceThatCannotPay_opensItsScreen() async throws {
        sut = try await makeScope([applePay], isInlineFlow: false, canPayWithApplePay: false)
        XCTAssertEqual(sut.navigationState, .paymentMethod(applePay.type))

        sut.paymentMethodSelection.onPaymentMethodSelected(paymentMethod: handBuilt(applePay))

        XCTAssertEqual(sut.navigationState, .paymentMethod(applePay.type))
        guard case .ready = sut.currentState else { return XCTFail("Expected .ready, got \(sut.currentState)") }
    }

    // Without options the device check still runs first, so the modal keeps the screen and sends no failure.
    func test_modal_soleApplePayWithoutOptionsOnADeviceThatCannotPay_opensItsScreen() async throws {
        registerSettings(urlScheme: "testapp://payment", applePay: false)
        sut = try await makeScope([applePay], isInlineFlow: false, canPayWithApplePay: false)

        XCTAssertEqual(sut.navigationState, .paymentMethod(applePay.type))
        guard case .ready = sut.currentState else { return XCTFail("Expected .ready, got \(sut.currentState)") }
    }

    // A sheet closed while it loads dismisses the checkout as soon as its setup returns.
    func test_modal_dismissedWhileItLoads_opensNoMethod() async throws {
        sut = try await makeScope([applePay], isInlineFlow: false, canPayWithApplePay: false, isDismissedAtOnce: true)
        try await withTimeout(3.0) { [sut] in
            while sut?.paymentMethodScopeCache[self.applePay.type] == nil { await Task.yield() }
        }
        // why: asserting that nothing opens, so give the rest of the load time to run
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertNil(sut.selectedPaymentMethodName, "The closed checkout opened its only method")
        XCTAssertEqual(sut.currentState, .dismissed)
    }

    // MARK: - Helpers

    private func makeScope(
        _ paymentMethods: [PrimerPaymentMethod],
        isInlineFlow: Bool = true,
        canPayWithApplePay: Bool = true,
        isDismissedAtOnce: Bool = false
    ) async throws -> DefaultCheckoutScope {
        SDKSessionHelper.setUp(withPaymentMethods: paymentMethods)
        let container = try await ContainerTestHelpers.createTestContainer(
            apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration,
            analyticsInteractor: funnel
        )
        await DIContainer.setContainer(container)
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(paymentHandling: .auto, uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator()),
            isInlineFlow: isInlineFlow,
            canPayWithApplePay: { canPayWithApplePay }
        )
        if isDismissedAtOnce { scope.onDismiss() }
        try await withTimeout(3.0) {
            while scope.navigationState == .loading { await Task.yield() }
        }
        return scope
    }

    private func registerSettings(urlScheme: String?, applePay: Bool) {
        let applePayOptions = applePay
            ? PrimerApplePayOptions(merchantIdentifier: ApplePayTestData.Constants.merchantIdentifier, merchantName: nil)
            : nil
        let options = PrimerPaymentMethodOptions(urlScheme: urlScheme, applePayOptions: applePayOptions)
        DependencyContainer.register(PrimerSettings(paymentMethodOptions: options) as PrimerSettingsProtocol)
    }

    /// Built by hand, as a merchant's own button does.
    private func handBuilt(_ method: PrimerPaymentMethod) -> CheckoutPaymentMethod {
        CheckoutPaymentMethod(id: method.type, type: method.type, name: method.name)
    }

    private func assertFailure(unableToPresent expectedType: String, line: UInt = #line) {
        guard case let .failure(.unableToPresentPaymentMethod(type, _, _), _) = sut.currentState else {
            return XCTFail("Expected .failure(.unableToPresentPaymentMethod), got \(sut.currentState)", line: line)
        }
        XCTAssertEqual(type, expectedType, line: line)
    }

    private func installErrorSpy() -> ErrorSpy {
        let spy = ErrorSpy()
        let (logger, fire) = (PrimerLogging.shared.logger, ErrorHandler.fire)
        PrimerLogging.shared.logger = spy
        ErrorHandler.fire = { spy.record(fired: $0) }
        addTeardownBlock {
            PrimerLogging.shared.logger = logger
            ErrorHandler.fire = fire
        }
        return spy
    }
}

/// Records warnings, errors and legacy SDK error events; other tasks may log from other threads.
private final class ErrorSpy: PrimerLogger, @unchecked Sendable {
    var logLevel: LogLevel = .warning
    private let lock = NSLock()
    private var logs: [(level: LogLevel, message: String)] = []
    private var fired: [String] = []

    var firedErrors: [String] {
        lock.lock()
        defer { lock.unlock() }
        return fired
    }

    func log(level: LogLevel, message: String, userInfo: Encodable?, metadata: PrimerLogMetadata) {
        lock.lock()
        defer { lock.unlock() }
        logs.append((level, message))
    }

    func record(fired error: Error) {
        lock.lock()
        defer { lock.unlock() }
        fired.append(error.localizedDescription)
    }

    func messages(at level: LogLevel, containing text: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return logs.filter { $0.level == level && $0.message.contains(text) }.map(\.message)
    }
}

//
//  ModalCloseOutcomeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// An app that closes the modal checkout while a payment runs that the close cannot stop still gets that payment's
/// outcome. The test host never shows a presented controller, so the checkout sits in a window the test closes.
@available(iOS 15.0, *)
@MainActor
final class ModalCloseOutcomeTests: XCTestCase {

    private var window: UIWindow?
    private var outcomes: [PrimerCheckoutState] = []

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        outcomes = []
    }

    override func tearDown() async throws {
        closeWindow()
        // A closed checkout clears the container from a task of its own, so let it run before the next test.
        try await Task.sleep(nanoseconds: 100_000_000)
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_closeWhileACardPaymentProcesses_thenItsSuccess_reportsTheSuccessOnce() async throws {
        // Given - the test holds the scope weakly, as a card payment's method does
        let (checkout, strongScope) = try await makeCheckout()
        weak var scope = strongScope
        strongScope.startProcessing(payingWith: nil)
        let sheet = try await show(checkout)

        // When
        close(sheet)
        try await Task.sleep(nanoseconds: 200_000_000)
        try XCTUnwrap(scope, "Nothing kept the payment's checkout after the close")
            .handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))

        // Then
        try await waitUntil { !self.outcomes.isEmpty }
        XCTAssertEqual(outcomes.count, 1)
        guard case let .success(result) = outcomes.first else { return XCTFail("Expected the success, got \(outcomes)") }
        XCTAssertEqual(result.paymentId, TestData.PaymentIds.success)
    }

    // A pop of the app's own screen closes the same way while a BLIK or MB WAY payment resumes after its poll.
    func test_closeWhileABlikPaymentResumes_thenItsSuccess_reportsTheSuccess() async throws {
        // Given - the run waits on the resume, which the close cannot stop
        let interactor = MockProcessFormRedirectPaymentInteractor()
        interactor.shouldHold = true
        defer { interactor.release() }
        let sheet = try await showPayingWithBlik(interactor)

        // When
        close(sheet)
        try await Task.sleep(nanoseconds: 200_000_000)
        interactor.release()

        // Then
        try await waitUntil { !self.outcomes.isEmpty }
        XCTAssertEqual(outcomes.count, 1)
        guard case .success = outcomes.first else { return XCTFail("Expected the success, got \(outcomes)") }
    }

    func test_closeWhileABlikPaymentIsCreated_reportsDismissedOnce() async throws {
        // Given - the run waits on the payment's creation, which the close stops
        let interactor = MockProcessFormRedirectPaymentInteractor()
        interactor.shouldHold = true
        defer { interactor.release() }
        let sheet = try await showPayingWithBlik(interactor)

        // When - the stopped run ends with a cancel, as the real interactor does
        close(sheet)
        try await Task.sleep(nanoseconds: 200_000_000)
        interactor.executeResult = .failure(PrimerError.cancelled(paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType))
        interactor.release()

        // Then
        try await waitUntil { !self.outcomes.isEmpty }
        XCTAssertEqual(interactor.executeWasCancelled, true)
        XCTAssertEqual(outcomes.count, 1)
        guard case .dismissed = outcomes.first else { return XCTFail("Expected the dismissal, got \(outcomes)") }
    }

    // MARK: - Helpers

    /// Shows the checkout on BLIK's screen and pays, and returns once the payment runs.
    private func showPayingWithBlik(_ interactor: MockProcessFormRedirectPaymentInteractor) async throws -> ClosingSheet {
        let (checkout, scope) = try await makeCheckout()
        let blik = DefaultFormRedirectScope(
            paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
            checkoutScope: scope,
            processPaymentInteractor: interactor
        )
        scope.paymentMethodScopeCache[blik.paymentMethodType] = blik
        scope.updateNavigationState(.paymentMethod(blik.paymentMethodType))
        let sheet = try await show(checkout)
        blik.updateField(.otpCode, value: FormRedirectTestData.Constants.validBlikCode)
        _ = try await awaitValue(blik.state, matching: { $0.isSubmitEnabled })
        blik.submit()
        try await waitUntil { interactor.executeCallCount == 1 }
        return sheet
    }

    /// A checkout already past initialization, which reports its outcomes to `outcomes`.
    private func makeCheckout() async throws -> (InternalCheckout, DefaultCheckoutScope) {
        let navigator = CheckoutNavigator(coordinator: CheckoutCoordinator())
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: navigator
        )
        // Without a container the scope's own setup ends in `.failure`; wait so it cannot overwrite the state set later.
        _ = try await awaitValue(scope.navigationStateStream, matching: { if case .failure = $0 { true } else { false } })
        scope.updateNavigationState(.paymentMethodSelection)
        let checkout = InternalCheckout(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            theme: PrimerCheckoutTheme(),
            navigator: navigator,
            presentationContext: .direct,
            integrationType: .swiftUI,
            handlers: CheckoutHandlers(onBeforePaymentCreate: nil, onShippingAddressChange: nil, onShippingOptionChange: nil),
            onCompletion: { [weak self] in self?.outcomes.append($0) },
            checkoutScope: scope
        )
        return (checkout, scope)
    }

    /// Shows the checkout in a sheet the app keeps, as SwiftUI's `.sheet` does.
    private func show(_ checkout: InternalCheckout) async throws -> ClosingSheet {
        let sheet = ClosingSheet(content: UIHostingController(rootView: checkout))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = sheet
        window.isHidden = false
        self.window = window
        try await Task.sleep(nanoseconds: 300_000_000)
        // The checkout reports the setup failure it started from as it appears; only the payment's outcome counts here.
        outcomes = []
        return sheet
    }

    /// The app closes the sheet, and the sheet then leaves the screen.
    private func close(_ sheet: ClosingSheet) {
        sheet.close()
        closeWindow()
    }

    private func closeWindow() {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

//
//  FormRedirectExternalCompletionTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// While BLIK, MB WAY or OVO waits for the shopper to approve in the method's app, the shopper can leave that wait.
@available(iOS 15.0, *)
@MainActor
final class FormRedirectExternalCompletionTests: XCTestCase {

    private typealias Constants = FormRedirectTestData.Constants

    private var interactor: MockProcessFormRedirectPaymentInteractor!
    private var checkoutScope: DefaultCheckoutScope!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        interactor = MockProcessFormRedirectPaymentInteractor()
        interactor.shouldCallOnPollingStarted = true
        interactor.shouldHold = true
        checkoutScope = DefaultCheckoutScope(clientToken: TestData.Tokens.valid, settings: PrimerSettings(), navigator: CheckoutNavigator())
        // The scope's own setup ends in `.failure` without a container, so it settles before a test navigates.
        let settled = Date().addingTimeInterval(2)
        while checkoutScope.navigationState == .loading, Date() < settled {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    override func tearDown() async throws {
        interactor.release()
        interactor = nil
        checkoutScope = nil
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_cancel_whilePolling_theStoppedPollDoesNotUndoTheNextPick() async throws {
        // Given
        let scope = try await startWaiting()
        scope.cancel()
        let nextPick = CheckoutNavigationState.paymentMethod(Constants.mbwayPaymentMethodType)
        checkoutScope.updateNavigationState(nextPick)

        // When - the stopped poll ends with a cancel, as the real polling module does
        try await endStoppedPoll(of: scope)

        // Then
        XCTAssertEqual(checkoutScope.navigationState, nextPick)
    }

    // MARK: - Helpers

    private func startWaiting() async throws -> DefaultFormRedirectScope {
        let scope = DefaultFormRedirectScope(
            paymentMethodType: Constants.blikPaymentMethodType,
            checkoutScope: checkoutScope,
            processPaymentInteractor: interactor
        )
        scope.start()
        scope.updateField(.otpCode, value: Constants.validBlikCode)
        _ = try await awaitValue(scope.state, matching: { $0.isSubmitEnabled })
        scope.submit()
        _ = try await awaitValue(scope.state, matching: { $0.status == .awaitingExternalCompletion })
        return scope
    }

    private func endStoppedPoll(of scope: DefaultFormRedirectScope) async throws {
        interactor.executeResult = .failure(PrimerError.cancelled(paymentMethodType: scope.paymentMethodType))
        interactor.release()
        // why: asserting that nothing navigates, so give the ended run time to land
        try await Task.sleep(nanoseconds: 100_000_000)
    }
}

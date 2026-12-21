//
//  DefaultAchScopeDeclineTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import UIKit
import XCTest

/// Declining the ACH mandate ends the checkout only while no debit completes.
@available(iOS 15.0, *)
final class DefaultAchScopeDeclineTests: XCTestCase {

    private var mockInteractor: MockProcessAchPaymentInteractor!
    // DefaultAchScope holds checkoutScope weakly, so the test keeps it.
    private var retainedCheckoutScope: DefaultCheckoutScope?

    override func setUp() {
        super.setUp()
        mockInteractor = MockProcessAchPaymentInteractor()
    }

    override func tearDown() {
        mockInteractor = nil
        retainedCheckoutScope = nil
        PrimerInternal.shared.currentIdempotencyKey = nil
        super.tearDown()
    }

    // A decline between the tap on Accept and the screen change would end the checkout over the debit that completes.
    @MainActor
    func test_declineMandate_afterAcceptMandate_direct_leavesTheCheckoutOpenForThePaymentToFinish() async throws {
        // Given
        let completion = NetworkSelectionGate()
        let scope = try await scopeInMandateAcceptance(completing: completion)
        let checkout = try XCTUnwrap(retainedCheckoutScope)
        scope.acceptMandate()
        try await waitForHeldSelections(1, on: completion)

        // When
        scope.declineMandate()
        completion.release()

        // Then
        let state = try await awaitValue(checkout.state, matching: {
            switch $0 {
            case .success, .dismissed: true
            default: false
            }
        })
        guard case .success = state else { return XCTFail("Expected the payment to succeed, got \(state)") }
    }

    @MainActor
    func test_declineMandate_beforeAcceptMandate_direct_dismisses() async throws {
        // Given
        let scope = try await scopeInMandateAcceptance(completing: NetworkSelectionGate())
        let checkout = try XCTUnwrap(retainedCheckoutScope)

        // When
        scope.declineMandate()

        // Then
        guard case .dismissed = checkout.navigationState else {
            return XCTFail("Expected dismissal, got \(checkout.navigationState)")
        }
    }

    // MARK: - Helpers

    /// A direct scope on the mandate step, whose payment completion waits for `completion`.
    @MainActor
    private func scopeInMandateAcceptance(completing completion: NetworkSelectionGate) async throws -> DefaultAchScope {
        mockInteractor.userDetailsResultToReturn = AchTestData.defaultUserDetails
        mockInteractor.stripeDataToReturn = AchTestData.defaultStripeData
        mockInteractor.bankCollectorViewControllerToReturn = UIViewController()
        mockInteractor.mandateResultToReturn = AchTestData.fullMandateResult
        mockInteractor.onCompletePayment = { _ in
            await completion.wait()
            return AchTestData.successPaymentResult
        }
        let checkoutScope = DefaultCheckoutScope(
            clientToken: AchTestData.Constants.mockToken,
            settings: PrimerSettings(),
            navigator: CheckoutNavigator()
        )
        retainedCheckoutScope = checkoutScope
        let scope = DefaultAchScope(
            checkoutScope: checkoutScope,
            presentationContext: .direct,
            processAchInteractor: mockInteractor
        )
        scope.start()
        _ = try await awaitValue(scope.state, matching: { $0.step == .userDetailsCollection })
        scope.submitUserDetails()
        _ = try await awaitValue(scope.state, matching: { $0.step == .bankAccountCollection })
        scope.achBankCollectorDidSucceed(paymentId: AchTestData.Constants.paymentId)
        _ = try await awaitValue(scope.state, matching: { $0.step == .mandateAcceptance })
        return scope
    }
}

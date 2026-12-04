//
//  FormRedirectCloseTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// A closed checkout stops a BLIK or MB WAY payment, so it never waits for the bank app with nobody to tell.
@available(iOS 15.0, *)
@MainActor
final class FormRedirectCloseTests: XCTestCase {

    private let paymentMethodType = FormRedirectTestData.Constants.blikPaymentMethodType
    private var interactor: MockProcessFormRedirectPaymentInteractor!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        interactor = MockProcessFormRedirectPaymentInteractor()
        interactor.shouldHold = true
    }

    override func tearDown() async throws {
        interactor.release()
        interactor = nil
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    /// `PrimerCheckoutSession.cancel()` closes the inline checkout through `onDismiss()`.
    func test_sessionCancel_duringTheWait_stopsThePaymentAndItsPolling() async throws {
        interactor.shouldCallOnPollingStarted = true
        let (scope, checkoutScope) = try await makeScope()
        try await pay(with: scope)
        _ = try await awaitValue(scope.state, matching: { $0.status == .awaitingExternalCompletion })

        checkoutScope.onDismiss()

        XCTAssertEqual(interactor.cancelPollingCallCount, 1)
        XCTAssertEqual(interactor.cancelPollingPaymentMethodType, paymentMethodType)
        try await assertThePaymentTaskWasCancelled()
    }

    /// The presenter's `dismiss()` and a closed modal reach the method through `checkoutDidClose()`.
    func test_checkoutClose_whileThePaymentIsCreated_stopsThePayment() async throws {
        let (scope, checkoutScope) = try await makeScope()
        try await pay(with: scope)
        try await withTimeout(2) { [self] in
            while interactor.executeCallCount == 0 { await Task.yield() }
        }

        checkoutScope.checkoutDidClose()

        XCTAssertEqual(interactor.cancelPollingCallCount, 1)
        try await assertThePaymentTaskWasCancelled()
    }

    func test_execute_cancelledWhileThePaymentIsCreated_neverPolls() async {
        let repository = MockFormRedirectRepository()
        repository.createPaymentResult = .success(FormRedirectTestData.pendingPaymentResponse)
        // The checkout closes while the payment is being created.
        repository.onCreatePayment = { withUnsafeCurrentTask { $0?.cancel() } }
        let sut = ProcessFormRedirectPaymentInteractorImpl(formRedirectRepository: repository) { MockClientSessionActionsModule() }

        let run = Task { [paymentMethodType] in
            try await sut.execute(paymentMethodType: paymentMethodType, sessionInfo: FormRedirectTestData.blikSessionInfo)
        }

        guard case let .failure(error) = await run.result else { return XCTFail("Expected the cancelled run to throw") }
        guard case .cancelled = PaymentFailure(unwrapping: error).error else { return XCTFail("Expected cancelled, got \(error)") }
        XCTAssertEqual(repository.createPaymentCallCount, 1)
        XCTAssertEqual(repository.pollForCompletionCallCount, 0)
        XCTAssertEqual(repository.resumePaymentCallCount, 0)
    }

    func test_execute_cancelledWhileTheDetailsAreTokenized_createsNoPayment() async {
        let repository = MockFormRedirectRepository()
        // The checkout closes while the BLIK code is tokenized.
        repository.onTokenize = { withUnsafeCurrentTask { $0?.cancel() } }

        await assertCancelledRun(on: repository)

        XCTAssertEqual(repository.tokenizeCallCount, 1)
        XCTAssertEqual(repository.createPaymentCallCount, 0)
    }

    func test_execute_cancelledWhileTheMethodIsSelected_tokenizesNothing() async {
        let repository = MockFormRedirectRepository()
        let actions = MockClientSessionActionsModule()
        // The checkout closes during the client-session update that selects the method.
        actions.onSelectPaymentMethod = { withUnsafeCurrentTask { $0?.cancel() } }

        await assertCancelledRun(on: repository, clientSessionActions: actions)

        XCTAssertEqual(repository.tokenizeCallCount, 0)
        XCTAssertEqual(repository.createPaymentCallCount, 0)
    }

    // MARK: - Helpers

    private func assertCancelledRun(
        on repository: MockFormRedirectRepository,
        clientSessionActions: MockClientSessionActionsModule = MockClientSessionActionsModule(),
        line: UInt = #line
    ) async {
        let sut = ProcessFormRedirectPaymentInteractorImpl(formRedirectRepository: repository) { clientSessionActions }
        let run = Task { [paymentMethodType] in
            try await sut.execute(paymentMethodType: paymentMethodType, sessionInfo: FormRedirectTestData.blikSessionInfo)
        }

        guard case let .failure(error) = await run.result else { return XCTFail("Expected the cancelled run to throw", line: line) }
        guard case .cancelled = PaymentFailure(unwrapping: error).error else {
            return XCTFail("Expected cancelled, got \(error)", line: line)
        }
    }

    private func makeScope() async throws -> (DefaultFormRedirectScope, DefaultCheckoutScope) {
        let checkoutScope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator()
        )
        // Without a container the scope's own setup ends in `.failure`; wait so it cannot overwrite the route set here.
        _ = try await awaitValue(checkoutScope.navigationStateStream, matching: {
            if case .failure = $0 { true } else { false }
        })
        let scope = DefaultFormRedirectScope(
            paymentMethodType: paymentMethodType,
            checkoutScope: checkoutScope,
            processPaymentInteractor: interactor
        )
        checkoutScope.paymentMethodScopeCache[paymentMethodType] = scope
        checkoutScope.updateNavigationState(.paymentMethod(paymentMethodType))
        return (scope, checkoutScope)
    }

    private func pay(with scope: DefaultFormRedirectScope) async throws {
        scope.updateField(.otpCode, value: FormRedirectTestData.Constants.validBlikCode)
        _ = try await awaitValue(scope.state, matching: { $0.isSubmitEnabled })
        scope.submit()
    }

    private func assertThePaymentTaskWasCancelled() async throws {
        interactor.release()
        try await withTimeout(2) { [self] in
            while interactor.executeWasCancelled == nil { await Task.yield() }
        }
        XCTAssertEqual(interactor.executeWasCancelled, true)
    }
}

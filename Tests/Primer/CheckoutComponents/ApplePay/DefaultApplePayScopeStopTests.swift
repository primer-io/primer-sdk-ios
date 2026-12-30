//
//  DefaultApplePayScopeStopTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import PassKit
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// A run that Back or a close stopped leaves the screen, the next payment and the open sheet alone.
@available(iOS 15.0, *)
@MainActor
final class DefaultApplePayScopeStopTests: XCTestCase {

    private var checkoutScope: DefaultCheckoutScope!
    private var presenter: MockApplePayPresentationManager!
    private var clientSessionActions: MockClientSessionActionsModule!
    private var interactor: RecordingApplePayInteractor!
    private var sut: DefaultApplePayScope!

    override func setUp() async throws {
        try await super.setUp()
        checkoutScope = try await ContainerTestHelpers.createReadyCheckoutScope()
        checkoutScope.onBeforePaymentCreate = nil
        presenter = MockApplePayPresentationManager()
        clientSessionActions = MockClientSessionActionsModule()
        interactor = RecordingApplePayInteractor()
        let container = try await ContainerTestHelpers.createTestContainer(apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration)
        _ = try await container.register(ProcessApplePayPaymentInteractor.self).asSingleton().with { [interactor] _ in interactor! }
        await DIContainer.setContainer(container)
        sut = DefaultApplePayScope(
            checkoutScope: checkoutScope,
            applePayPresentationManager: presenter,
            clientSessionActionsFactory: { [unowned self] in clientSessionActions },
            applePayRequestFactory: { _ in
                ApplePayRequest(
                    currency: Currency(code: "GBP", decimalDigits: 2),
                    merchantIdentifier: ApplePayTestData.Constants.merchantIdentifier,
                    countryCode: .gb,
                    items: []
                )
            }
        )
    }

    override func tearDown() async throws {
        sut = nil
        checkoutScope.onDismiss()
        checkoutScope = nil
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    // MARK: - A stopped run that fails later

    // A request that cannot be cancelled fails after Back, while the shopper pays with a card.
    func test_aStoppedRun_thatFailsLater_leavesTheNextPaymentAlone() async throws {
        let update = NetworkSelectionGate()
        clientSessionActions.onSelectPaymentMethod = { await update.wait() }
        sut.submit()
        try await waitForHeldSelections(1, on: update)
        sut.prepareForReentry()
        checkoutScope.startProcessing(payingWith: MockPaymentMethodScope())

        clientSessionActions.selectPaymentMethodError = TestError.unknown
        await update.release()
        await sut.paymentTask?.value

        XCTAssertEqual(checkoutScope.navigationState, .processing)
        if case .failure = checkoutScope.currentState { XCTFail("The stopped run failed the card payment") }
    }

    // MARK: - A close while the sheet is open

    func test_closingWhileTheSheetIsOpen_dismissesItAndCreatesNothing() async {
        presenter.onPresent = { _, _ in .success(()) }
        sut.submit()
        await wait { presenter.presentCallCount > 0 }

        sut.checkoutDidClose()
        await runEnds()

        XCTAssertEqual(presenter.sheet.dismissCallCount, 1)
        XCTAssertEqual(interactor.executeCount, 0)
        if case .failure = checkoutScope.currentState { XCTFail("The closed checkout reported a failure") }
    }

    func test_anAuthorization_afterTheClose_failsInTheSheetAndCreatesNothing() async {
        var delegate: PKPaymentAuthorizationControllerDelegate?
        presenter.onPresent = { _, presented in
            delegate = presented
            return .success(())
        }
        sut.submit()
        await wait { presenter.presentCallCount > 0 }
        sut.checkoutDidClose()
        await runEnds()

        var results: [PKPaymentAuthorizationResult] = []
        delegate?.paymentAuthorizationController?(presenter.sheet, didAuthorizePayment: SharedMockPKPayment()) { results.append($0) }
        await Task.yield()

        XCTAssertEqual(results.map(\.status), [.failure])
        XCTAssertFalse(checkoutScope.isCompletingPayment, "An authorization after the close counted as a payment that completes")
        XCTAssertEqual(interactor.executeCount, 0)
    }

    func test_authorize_throwsCancelled_whenItIsStoppedWhileTheSheetIsOpen() async {
        let coordinator = ApplePayAuthorizationCoordinator()
        presenter.onPresent = { _, _ in .success(()) }
        let authorization = startAuthorization(on: coordinator, presenter: presenter)
        await wait { presenter.presentCallCount > 0 }

        coordinator.stop()

        await assertCancelled(authorization)
        XCTAssertEqual(presenter.sheet.dismissCallCount, 1)
    }

    func test_authorize_afterTheStop_throwsCancelledAndOpensNoSheet() async {
        let coordinator = ApplePayAuthorizationCoordinator()
        coordinator.stop()

        await assertCancelled(startAuthorization(on: coordinator, presenter: presenter))
        XCTAssertEqual(presenter.presentCallCount, 0)
    }

    // The sheet opens after the stop came, so the stop found nothing to close.
    func test_aSheet_thatOpensAfterTheStop_isDismissed() async {
        let coordinator = ApplePayAuthorizationCoordinator()
        let slow = SlowPresenter(sheet: presenter.sheet)
        let authorization = startAuthorization(on: coordinator, presenter: slow)
        await slow.waitUntilPresenting()

        coordinator.stop()
        slow.open()

        await assertCancelled(authorization)
        await wait { presenter.sheet.dismissCallCount > 0 }
        XCTAssertEqual(presenter.sheet.dismissCallCount, 1)
    }

    // Back stopped run A and the shopper picked Apple Pay again, so run B holds the open sheet when A gets ready late.
    func test_aStoppedRun_thatGetsReadyLate_doesNotTakeTheSheetOfTheRunThatIsOpen() async {
        let update = NetworkSelectionGate()
        clientSessionActions.onSelectPaymentMethod = { [clientSessionActions] in
            if clientSessionActions!.selectPaymentMethodCalls.count == 1 { await update.wait() }
        }
        presenter.onPresent = { _, _ in .success(()) }
        sut.submit()
        let stoppedRun = sut.paymentTask
        await wait { update.heldCount == 1 }
        sut.prepareForReentry()
        sut.submit()
        await wait { presenter.presentCallCount == 1 }
        update.release()
        await runEnds(stoppedRun)

        sut.checkoutDidClose()

        await wait { presenter.sheet.dismissCallCount > 0 }
        XCTAssertEqual(presenter.sheet.dismissCallCount, 1)
        XCTAssertEqual(interactor.executeCount, 0)
    }

    // Only the loading state keeps another submit from starting a second run beside the new one.
    func test_aStoppedRun_thatEndsAtTheGate_keepsTheNextRunLoading() async {
        let update = NetworkSelectionGate()
        clientSessionActions.onSelectPaymentMethod = { await update.wait() }
        sut.submit()
        let stoppedRun = sut.paymentTask
        sut.prepareForReentry()
        sut.submit()
        await wait { update.heldCount > 0 }
        await runEnds(stoppedRun)

        XCTAssertTrue(sut.structuredState.isLoading, "The stopped run cleared the next run's loading state")
        XCTAssertEqual(clientSessionActions.selectPaymentMethodCalls.count, 1, "The stopped run went past the merchant gate")
        sut.checkoutDidClose()
        update.release()
        await runEnds()
    }

    // MARK: - A run that has not started yet

    // The close stops only the last run, so an earlier one would open its sheet after the close.
    func test_submitTwiceAtOnce_startsOneRun_soTheCloseStopsIt() async {
        let update = NetworkSelectionGate()
        clientSessionActions.onSelectPaymentMethod = { await update.wait() }
        presenter.onPresent = { _, _ in .success(()) }
        sut.submit()
        let firstRun = sut.paymentTask
        sut.submit()
        await wait { update.heldCount > 0 }

        sut.checkoutDidClose()
        update.release()
        await runEnds(firstRun)

        XCTAssertEqual(presenter.presentCallCount, 0, "The Apple Pay sheet opened after the checkout closed")
    }

    func test_submit_afterTheClose_opensNoSheet() async {
        presenter.onPresent = { _, _ in .success(()) }
        sut.checkoutDidClose()

        sut.submit()
        await runEnds()

        XCTAssertEqual(presenter.presentCallCount, 0)
    }

    // The checkout presented again keeps this scope, so Retry after a decline reaches it.
    func test_pickingApplePayAgain_afterACloseWhileThePaymentCompleted_opensTheSheet() async {
        presenter.onPresent = { _, _ in .success(()) }
        checkoutScope.isCompletingPayment = true
        sut.checkoutDidClose()
        checkoutScope.isCompletingPayment = false

        sut.start()
        sut.submit()
        await wait { presenter.presentCallCount > 0 }

        XCTAssertEqual(presenter.presentCallCount, 1, "The earlier close kept Apple Pay shut")
        sut.checkoutDidClose()
        await runEnds()
    }

    func test_leavingBeforeTheRunStarts_letsTheShopperPickApplePayAgain() async {
        presenter.onPresent = { _, _ in .success(()) }
        sut.submit()
        sut.prepareForReentry()
        await runEnds()

        sut.submit()
        await wait { presenter.presentCallCount > 0 }

        XCTAssertEqual(presenter.presentCallCount, 1, "The stopped run kept Apple Pay loading")
        sut.checkoutDidClose()
        await runEnds()
    }

    // MARK: - Helpers

    private static let request = ApplePayRequest(
        currency: Currency(code: "GBP", decimalDigits: 2),
        merchantIdentifier: ApplePayTestData.Constants.merchantIdentifier,
        countryCode: .gb,
        items: []
    )

    /// Waits for `condition`, and goes on to the assertions when it never holds, so a missing fix fails instead of hanging.
    private func wait(until condition: () -> Bool) async {
        for _ in 0 ..< 200 where !condition() {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private func runEnds() async {
        await runEnds(sut.paymentTask)
    }

    private func runEnds(_ run: Task<Void, Never>?) async {
        var ended = false
        Task {
            await run?.value
            ended = true
        }
        await wait { ended }
    }

    private func startAuthorization(on coordinator: ApplePayAuthorizationCoordinator, presenter: ApplePayPresenting) -> Authorization {
        let authorization = Authorization()
        Task {
            do {
                authorization.result = try await .success(coordinator.authorize(with: Self.request, presentationManager: presenter))
            } catch {
                authorization.result = .failure(error)
            }
        }
        return authorization
    }

    private func assertCancelled(_ authorization: Authorization, line: UInt = #line) async {
        await wait { authorization.result != nil }
        guard case let .failure(error as PrimerError)? = authorization.result, case .cancelled = error else {
            return XCTFail("Expected a cancellation, got \(String(describing: authorization.result))", line: line)
        }
    }
}

private final class Authorization {
    var result: Result<PKPayment, Error>?
}

/// Counts the payments that reach the backend.
@available(iOS 15.0, *)
private final class RecordingApplePayInteractor: ProcessApplePayPaymentInteractor {
    private(set) var executeCount = 0

    func execute(payment _: PKPayment) async throws -> PaymentResult {
        executeCount += 1
        throw TestError.unknown
    }
}

/// Opens its sheet only when the test says so.
@available(iOS 15.0, *)
private final class SlowPresenter: ApplePayPresenting {
    var isPresentable = true
    var errorForDisplay: Error = TestError.unknown
    private let sheet: PKPaymentAuthorizationController
    private let started = AsyncStream<Void>.makeStream()
    private let opened = AsyncStream<Void>.makeStream()

    init(sheet: PKPaymentAuthorizationController) {
        self.sheet = sheet
    }

    func present(
        withRequest _: ApplePayRequest,
        delegate _: PKPaymentAuthorizationControllerDelegate
    ) async throws -> PKPaymentAuthorizationController {
        started.continuation.yield()
        for await _ in opened.stream { break }
        return sheet
    }

    func waitUntilPresenting() async {
        for await _ in started.stream { return }
    }

    func open() {
        opened.continuation.yield()
    }
}

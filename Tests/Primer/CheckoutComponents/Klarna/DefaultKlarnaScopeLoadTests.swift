//
//  DefaultKlarnaScopeLoadTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class DefaultKlarnaScopeLoadTests: XCTestCase {

    private let klarnaScreen = CheckoutNavigationState.paymentMethod(PrimerPaymentMethodType.klarna.rawValue)
    private let loadError = PrimerError.klarnaError(message: "Klarna could not load")
    private var mockInteractor: MockProcessKlarnaPaymentInteractor!
    private var checkoutScope: DefaultCheckoutScope!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        mockInteractor = MockProcessKlarnaPaymentInteractor()
        mockInteractor.sessionResultToReturn = KlarnaTestData.defaultSessionResult
    }

    override func tearDown() async throws {
        mockInteractor.release()
        mockInteractor = nil
        checkoutScope = nil
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    // MARK: - Failures After the Shopper Left

    func test_sessionFails_whileAnotherPaymentRuns_leavesItAndStartsOverOnReturn() async throws {
        mockInteractor.holdsCreateSession = true
        mockInteractor.createSessionError = loadError
        let scope = try await makeScopeShowingKlarna()
        scope.start()
        try await awaitHeldCall()

        try await leaveAndPayWithAnotherMethod(scope)
        try await releaseAndSettle()

        XCTAssertEqual(checkoutScope.navigationState, .processing)
        scope.start()
        try await awaitHeldCall()
        XCTAssertEqual(mockInteractor.createSessionCallCount, 2)
    }

    func test_viewLoadFails_whileAnotherPaymentRuns_leavesItAndStartsOverOnReturn() async throws {
        mockInteractor.configureForCategoryError = loadError
        let scope = try await makeScopeLoadingCategory()

        try await leaveAndPayWithAnotherMethod(scope)
        try await releaseAndSettle()

        XCTAssertEqual(checkoutScope.navigationState, .processing)
        mockInteractor.holdsCreateSession = true
        scope.start()
        try await awaitHeldCall()
        XCTAssertEqual(mockInteractor.createSessionCallCount, 2)
    }

    // MARK: - Failures on the Klarna Screen

    func test_sessionFails_onTheKlarnaScreen_showsTheErrorScreen() async throws {
        mockInteractor.createSessionError = loadError
        let scope = try await makeScopeShowingKlarna()

        scope.start()
        try await releaseAndSettle()

        XCTAssertEqual(checkoutScope.navigationState, .failure(loadError))
    }

    func test_viewLoadFails_onTheKlarnaScreen_showsTheErrorScreen() async throws {
        mockInteractor.configureForCategoryError = loadError
        _ = try await makeScopeLoadingCategory()

        try await releaseAndSettle()

        XCTAssertEqual(checkoutScope.navigationState, .failure(loadError))
    }

    // The DEBUG test method uses the same scope under its own type.
    func test_sessionFails_onTheTestKlarnaScreen_showsTheErrorScreen() async throws {
        mockInteractor.createSessionError = loadError
        let scope = try await makeScopeShowingKlarna()
        checkoutScope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.primerTestKlarna.rawValue))

        scope.start()
        try await releaseAndSettle()

        XCTAssertEqual(checkoutScope.navigationState, .failure(loadError))
    }

    // MARK: - Category Taps

    func test_selectPaymentCategory_theOneAlreadyLoading_isIgnored() async throws {
        let scope = try await makeScopeLoadingCategory()

        scope.selectPaymentCategory(KlarnaTestData.Constants.categoryPayNow)
        // why: asserting that no second load starts, so give one time to reach the interactor
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(mockInteractor.configureForCategoryCallCount, 1)
    }

    func test_selectPaymentCategory_afterItsLoadFailed_loadsItAgain() async throws {
        mockInteractor.configureForCategoryError = loadError
        let scope = try await makeScopeLoadingCategory()
        try await releaseAndSettle()

        scope.selectPaymentCategory(KlarnaTestData.Constants.categoryPayNow)
        try await awaitHeldCall()

        XCTAssertEqual(mockInteractor.configureForCategoryCallCount, 2)
    }

    func test_selectPaymentCategory_afterReopeningWhileItLoaded_loadsItAndIgnoresTheReplacedLoad() async throws {
        let scope = try await makeScopeLoadingCategory()
        try await leave(scope)
        checkoutScope.updateNavigationState(klarnaScreen)
        scope.prepareForReentry()
        scope.start()
        _ = try await awaitValue(scope.state) { $0.step == .categorySelection && $0.selectedCategoryId == nil }

        mockInteractor.holdsConfigureForCategory = false
        scope.selectPaymentCategory(KlarnaTestData.Constants.categoryPayNow)
        _ = try await awaitValue(scope.state) { $0.step == .viewReady }
        // The repository ends the replaced load with `.cancelled`.
        mockInteractor.configureForCategoryError = PrimerError.cancelled(paymentMethodType: PrimerPaymentMethodType.klarna.rawValue)
        try await releaseAndSettle()

        XCTAssertEqual(checkoutScope.navigationState, klarnaScreen)
    }

    // MARK: - Helpers

    /// A scope not started yet, on a live checkout that shows the Klarna screen it was opened to from the list.
    private func makeScopeShowingKlarna() async throws -> DefaultKlarnaScope {
        checkoutScope = try await ContainerTestHelpers.createSettledCheckoutScope()
        checkoutScope.updateNavigationState(.paymentMethodSelection)
        checkoutScope.updateNavigationState(klarnaScreen)
        return DefaultKlarnaScope(
            checkoutScope: checkoutScope,
            processKlarnaInteractor: mockInteractor,
            waitForPaymentViewHeight: mockInteractor.waitForPaymentViewHeight
        )
    }

    private func makeScopeLoadingCategory() async throws -> DefaultKlarnaScope {
        mockInteractor.holdsConfigureForCategory = true
        let scope = try await makeScopeShowingKlarna()
        scope.start()
        _ = try await awaitValue(scope.state) { $0.step == .categorySelection }
        scope.selectPaymentCategory(KlarnaTestData.Constants.categoryPayNow)
        try await awaitHeldCall()
        return scope
    }

    private func leave(_ scope: DefaultKlarnaScope) async throws {
        scope.onBack()
        _ = try await awaitValue(checkoutScope.navigationStateStream) { [klarnaScreen] in $0 != klarnaScreen }
    }

    private func leaveAndPayWithAnotherMethod(_ scope: DefaultKlarnaScope) async throws {
        try await leave(scope)
        checkoutScope.updateNavigationState(.processing)
    }

    private func releaseAndSettle() async throws {
        mockInteractor.release()
        // why: some tests assert that nothing is reported, so give a wrong report time to reach the checkout
        try await Task.sleep(nanoseconds: 100_000_000)
    }

    private func awaitHeldCall() async throws {
        try await withTimeout(2.0) { [self] in
            while mockInteractor.heldCallCount < 1 { try await Task.sleep(nanoseconds: 10_000_000) }
        }
    }
}

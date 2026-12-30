//
//  DefaultRetailOutletsScopeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class DefaultRetailOutletsScopeTests: XCTestCase {

    private var repository: MockRetailOutletsRepository!
    private var checkoutScope: DefaultCheckoutScope!
    private var sut: DefaultRetailOutletsScope!

    override func setUp() {
        super.setUp()
        repository = MockRetailOutletsRepository()
        checkoutScope = DefaultCheckoutScope(clientToken: TestData.Tokens.valid, settings: PrimerSettings(), navigator: CheckoutNavigator())
        sut = DefaultRetailOutletsScope(checkoutScope: checkoutScope, repository: repository)
    }

    override func tearDown() {
        sut = nil
        checkoutScope = nil
        repository = nil
        SDKSessionHelper.tearDown()
        super.tearDown()
    }

    func test_start_fetchesTheOutletsOnceAndListsThem() async throws {
        sut.start()
        sut.start()

        let state = try await awaitValue(sut.state, matching: { $0.status == .outletSelection })
        XCTAssertEqual(state.outlets, MockRetailOutletsRepository.outlets)
        XCTAssertEqual(repository.fetchCallCount, 1)
    }

    func test_start_withNoOutlets_endsInFailure() async throws {
        try await openOutletsScreen()
        repository.fetchResult = .success([])

        sut.start()

        _ = try await awaitValue(sut.state, matching: { if case .failure = $0.status { true } else { false } })
        XCTAssertTrue(repository.paidOutletIds.isEmpty)
    }

    func test_start_whenTheListFailsAfterTheShopperLeft_dropsTheFailure() async throws {
        // Given
        try await openOutletsScreen()
        repository.fetchResult = .failure(PrimerError.unknown(message: "timeout"))
        sut.start()
        // The list is still loading while another payment reaches the processing screen.
        checkoutScope.updateNavigationState(.processing)
        let checkoutState = checkoutScope.currentState

        // When
        try await Task.sleep(nanoseconds: 200_000_000)

        // Then
        XCTAssertEqual(checkoutScope.navigationState, .processing)
        XCTAssertEqual(checkoutScope.currentState, checkoutState)
        let state = try await awaitFirst(sut.state)
        XCTAssertEqual(state.status, .loading)

        repository.fetchResult = .success(MockRetailOutletsRepository.outlets)
        sut.start()
        _ = try await awaitValue(sut.state, matching: { $0.status == .outletSelection })
        XCTAssertEqual(repository.fetchCallCount, 2)
    }

    func test_selectOutlet_paysWithItAndShowsTheVoucherOnTheSuccessRoute() async throws {
        // The checkout's own load ends first, so it cannot replace the success route afterwards.
        try await withTimeout(2.0) { [self] in
            while case .initializing = checkoutScope.currentState { await Task.yield() }
        }
        sut.start()
        _ = try await awaitValue(sut.state, matching: { $0.status == .outletSelection })

        sut.selectOutlet(MockRetailOutletsRepository.outlets[0])

        let state = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(state.selectedOutlet?.id, "ALFAMART")
        XCTAssertEqual(repository.paidOutletIds, ["ALFAMART"])
        guard case let .success(result) = checkoutScope.navigationState else {
            return XCTFail("Expected the success route, got \(checkoutScope.navigationState)")
        }
        XCTAssertEqual(result.status, .pending)
        XCTAssertEqual((result.additionalInfo as? XenditCheckoutVoucherAdditionalInfo)?.couponCode, "ABC123")
    }

    func test_selectOutlet_whenTheGateEndsCancelled_returnsToTheOutletsWithoutPaying() async throws {
        // Given
        try await withTimeout(2.0) { [self] in
            while case .initializing = checkoutScope.currentState { await Task.yield() }
        }
        sut.start()
        _ = try await awaitValue(sut.state, matching: { $0.status == .outletSelection })
        let route = checkoutScope.navigationState
        let checkoutState = checkoutScope.currentState
        var gateRan = false
        checkoutScope.onBeforePaymentCreate = { _, decide in
            // Cancels the paying task while the merchant decides, so the gate ends with CancellationError.
            withUnsafeCurrentTask { $0?.cancel() }
            gateRan = true
            decide(.continuePaymentCreation())
        }

        // When
        sut.selectOutlet(MockRetailOutletsRepository.outlets[0])
        try await Task.sleep(nanoseconds: 200_000_000)

        // Then
        XCTAssertTrue(gateRan)
        let state = try await awaitFirst(sut.state)
        XCTAssertEqual(state.status, .outletSelection)
        XCTAssertTrue(repository.paidOutletIds.isEmpty)
        XCTAssertEqual(checkoutScope.navigationState, route)
        XCTAssertEqual(checkoutScope.currentState, checkoutState)
    }

    func test_selectOutlet_disabled_doesNotPay() async throws {
        sut.start()
        _ = try await awaitValue(sut.state, matching: { $0.status == .outletSelection })

        sut.selectOutlet(MockRetailOutletsRepository.outlets[1])
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertTrue(repository.paidOutletIds.isEmpty)
        let state = try await awaitFirst(sut.state)
        XCTAssertEqual(state.status, .outletSelection)
    }

    func test_submit_afterAFailure_paysAgainWithTheSameOutlet() async throws {
        repository.payResults = [.failure(PrimerError.unknown(message: "declined")), .success(MockRetailOutletsRepository.voucherResult)]
        sut.selectOutlet(MockRetailOutletsRepository.outlets[0])
        _ = try await awaitValue(sut.state, matching: { if case .failure = $0.status { true } else { false } })

        sut.submit()

        _ = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(repository.paidOutletIds, ["ALFAMART", "ALFAMART"])
    }

    func test_start_afterReentry_fetchesAgain() async throws {
        sut.start()
        _ = try await awaitValue(sut.state, matching: { $0.status == .outletSelection })

        sut.prepareForReentry()
        sut.start()

        try await withTimeout(2.0) { [self] in
            while repository.fetchCallCount < 2 { await Task.yield() }
        }
        _ = try await awaitValue(sut.state, matching: { $0.status == .outletSelection })
    }

    // The checkout's own load ends first, so it cannot replace the route afterwards.
    private func openOutletsScreen() async throws {
        try await withTimeout(2.0) { [self] in
            while case .initializing = checkoutScope.currentState { await Task.yield() }
        }
        checkoutScope.updateNavigationState(.paymentMethod(sut.paymentMethodType))
    }
}

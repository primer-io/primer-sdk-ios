//
//  IPay88SDKPresenterTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import PrimerIPay88MYSDK
@testable import PrimerSDK
import UIKit
import XCTest

@available(iOS 15.0, *)
@MainActor
final class IPay88SDKPresenterTests: XCTestCase {

    private let page = BlankPage()
    private var checkout: Method!
    private var originalCheckout: IMP!
    private var sut: IPay88SDKPresenter!
    private var results: [IPay88PageResult] = []

    override func setUp() async throws {
        try await super.setUp()
        // The vendor page loads iPay88's live gateway as soon as it shows, so the test swaps in a blank view.
        checkout = try XCTUnwrap(NSClassFromString("Ipay").flatMap { class_getInstanceMethod($0, NSSelectorFromString("checkout:")) })
        let blankCheckout: @convention(block) (AnyObject, AnyObject) -> UIView = { [page] _, _ in page.make() }
        originalCheckout = method_setImplementation(checkout, imp_implementationWithBlock(blankCheckout))
        sut = IPay88SDKPresenter()
        sut.present(Self.request) { [weak self] in self?.results.append($0) }
    }

    override func tearDown() async throws {
        sut.dismiss()
        method_setImplementation(checkout, originalCheckout)
        try await super.tearDown()
    }

    func test_present_showsTheVendorPageInAKeyWindow() throws {
        XCTAssertEqual(page.loads, 1)
        let window = try XCTUnwrap(page.view?.window)
        XCTAssertTrue(window.isKeyWindow)
        XCTAssertTrue(window.rootViewController is PrimerIPay88ViewController)
    }

    func test_sessionCompleted_withoutError_reportsCompleted() {
        sut.primerIPay88PaymentSessionCompleted(payment: Self.payment, error: nil)

        XCTAssertEqual(results, [.completed])
    }

    func test_sessionCompleted_withError_reportsFailedWithThePaymentReference() {
        sut.primerIPay88PaymentSessionCompleted(payment: Self.payment, error: .iPay88Error(description: "Invalid merchant", userInfo: nil))

        XCTAssertEqual(results, [.failed("iPay88 payment (transId: trans-1, refNo: ref-1) failed with error 'Invalid merchant'")])
    }

    func test_paymentCancelled_reportsCancelled() {
        sut.primerIPay88PaymentCancelled(payment: Self.payment, error: .iPay88Error(description: "Customer cancelled", userInfo: nil))

        XCTAssertEqual(results, [.cancelled])
    }

    func test_dismiss_hidesThePage_andDropsLaterResults() throws {
        let window = try XCTUnwrap(page.view?.window)

        sut.dismiss()
        sut.primerIPay88PaymentCancelled(payment: nil, error: nil)

        XCTAssertTrue(window.isHidden)
        XCTAssertEqual(results, [])
    }

    private static let request = IPay88PaymentRequest(
        merchantCode: "M00001",
        paymentId: "2",
        refNo: "ref-1",
        amount: "1.00",
        currency: "MYR",
        prodDesc: "Item",
        userName: "John Doe",
        userEmail: "john@example.com",
        remark: nil,
        country: "MY",
        backendPostURL: "https://example.com/callback",
        actionType: ""
    )

    private static let payment = PrimerIPay88Payment(
        merchantCode: "M00001",
        paymentId: "2",
        refNo: "ref-1",
        amount: "1.00",
        currency: "MYR",
        prodDesc: "Item",
        userName: "John Doe",
        userEmail: "john@example.com",
        userContact: "",
        remark: nil,
        lang: nil,
        country: "MY",
        backendPostURL: "https://example.com/callback",
        appdeeplink: nil,
        actionType: nil,
        tokenId: nil,
        promoCode: nil,
        fixPaymentId: nil,
        transId: "trans-1",
        authCode: nil
    )
}

private final class BlankPage {
    private(set) var loads = 0
    // The vendor controller holds the page weakly.
    private(set) var view: UIView?

    func make() -> UIView {
        loads += 1
        let view = UIView()
        self.view = view
        return view
    }
}

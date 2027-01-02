//
//  RemoteLogContextTests.swift
//
//  Copyright © 2027 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerFoundation
@testable import PrimerSDK
import XCTest

final class RemoteLogContextTests: XCTestCase {

    private var sut: RemoteLogContext!

    override func setUp() {
        super.setUp()
        sut = RemoteLogContext()
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    func test_merged_emptyContext_returnsTheCallersFields() {
        XCTAssertNil(sut.merged(into: nil))
        XCTAssertEqual(sut.merged(into: ["a": 1]) as? NSDictionary, ["a": 1])
    }

    func test_merged_addsTheContextAndTheCallerWins() {
        sut["flag"] = true
        sut["a"] = "context"

        XCTAssertEqual(sut.merged(into: nil) as? NSDictionary, ["flag": true, "a": "context"])
        XCTAssertEqual(sut.merged(into: ["a": "caller"]) as? NSDictionary, ["flag": true, "a": "caller"])
    }

    func test_settingNil_removesTheField() {
        sut["flag"] = true

        sut["flag"] = nil

        XCTAssertNil(sut["flag"])
        XCTAssertNil(sut.merged(into: nil))
    }

    func test_checkoutSessionId_canBeSetAndRead_andIsNotMergedIntoTheFields() {
        XCTAssertNil(sut.checkoutSessionId)

        sut.checkoutSessionId = "cs-1"

        XCTAssertEqual(sut.checkoutSessionId, "cs-1")
        XCTAssertNil(sut.merged(into: nil))

        sut.checkoutSessionId = nil

        XCTAssertNil(sut.checkoutSessionId)
    }

    // MARK: - log_seq

    func test_nextSeq_countsPerCall_andRestartsOnANewCheckoutSessionId() {
        XCTAssertEqual([sut.nextSeq(), sut.nextSeq(), sut.nextSeq()], [1, 2, 3])

        sut.checkoutSessionId = "cs-1"
        XCTAssertEqual([sut.nextSeq(), sut.nextSeq()], [1, 2])

        sut.checkoutSessionId = "cs-1"
        XCTAssertEqual(sut.nextSeq(), 3)

        sut.checkoutSessionId = "cs-2"
        XCTAssertEqual(sut.nextSeq(), 1)
    }

    func test_numbered_mergesTheContextAndItsSeqReplacesTheCallers() {
        sut["flag"] = true

        XCTAssertEqual(sut.numbered(["a": 1, "log_seq": 99]) as NSDictionary, ["flag": true, "a": 1, "log_seq": 1])
        XCTAssertEqual(sut.numbered(nil) as NSDictionary, ["flag": true, "log_seq": 2])
    }

    // Its own context, since logs from other tests' leftover work also take numbers from the shared one.
    @available(iOS 15.0, *)
    func test_errorLog_takesANumberOnlyWhenTheErrorIsReported() {
        let logger = PrimerLogging.shared.logger
        let cancel = PrimerError.cancelled(paymentMethodType: "PAYMENT_CARD", diagnosticsId: "id")
        let decline = PrimerError.paymentFailed(paymentMethodType: "PAYMENT_CARD", paymentId: "pay_1", orderId: nil, status: "DECLINED")

        logger.sendRemoteError(cancel, message: "cancel", userInfo: nil, context: sut)
        logger.sendRemoteError(PaymentFailure(error: decline, checkoutData: nil), message: "wrapped decline", userInfo: nil, context: sut)
        logger.sendRemoteError(PrimerError.unknown(diagnosticsId: "id"), message: "reported", userInfo: nil, context: sut)

        XCTAssertEqual(sut.nextSeq(), 2)
    }
}

//
//  PrimerIPay88ErrorTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerFoundation
import PrimerIPay88MYSDK
@testable import PrimerSDK
import XCTest

final class PrimerIPay88ErrorTests: XCTestCase {

    private let error = PrimerIPay88Error.iPay88Error(description: "Invalid merchant", userInfo: ["refNo": "ref-1"])

    func test_primerErrorProtocol_reportsIPay88Card() {
        let primerError: PrimerErrorProtocol = error

        XCTAssertEqual(primerError.errorId, "ipay88")
        XCTAssertTrue(primerError.isReportable)
        XCTAssertEqual(primerError.analyticsContext[AnalyticsContextKeys.errorId] as? String, "ipay88")
        XCTAssertEqual(primerError.analyticsContext[AnalyticsContextKeys.paymentMethodType] as? String, "IPAY88_CARD")
    }

    func test_info_keepsTheVendorUserInfoAndAddsTheDescription() throws {
        let info = try XCTUnwrap(error.info)

        XCTAssertEqual(info["refNo"] as? String, "ref-1")
        XCTAssertEqual(info["description"] as? String, "Invalid merchant")
        XCTAssertNotNil(info["diagnosticsId"])
        XCTAssertNotNil(info["createdAt"])
    }
}

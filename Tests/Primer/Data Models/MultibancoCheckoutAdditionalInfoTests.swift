//
//  MultibancoCheckoutAdditionalInfoTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@testable import PrimerSDK
import XCTest

final class MultibancoCheckoutAdditionalInfoTests: XCTestCase {

    func test_multibanco_isAVoucher() {
        let info: PrimerCheckoutAdditionalInfo = MultibancoCheckoutAdditionalInfo(expiresAt: nil, entity: nil, reference: nil)

        XCTAssertTrue(info is PrimerCheckoutVoucherAdditionalInfo)
    }

    // Merchants who decode the delegate payload rely on these exact keys.
    func test_encode_full_keepsTheKeys() throws {
        let info = MultibancoCheckoutAdditionalInfo(expiresAt: "Jan 1, 2050 at 10:00", entity: "12345", reference: "123 456 789")

        XCTAssertEqual(
            try encode(info),
            #"{"entity":"12345","expiresAt":"Jan 1, 2050 at 10:00","reference":"123 456 789"}"#
        )
    }

    func test_encode_allNil_writesNulls() throws {
        let info = MultibancoCheckoutAdditionalInfo(expiresAt: nil, entity: nil, reference: nil)

        XCTAssertEqual(try encode(info), #"{"entity":null,"expiresAt":null,"reference":null}"#)
    }

    func test_decode_roundTrip_keepsTheValues() throws {
        let info = MultibancoCheckoutAdditionalInfo(expiresAt: "Jan 1, 2050 at 10:00", entity: "12345", reference: "123 456 789")

        let decoded = try JSONDecoder().decode(MultibancoCheckoutAdditionalInfo.self, from: JSONEncoder().encode(info))

        XCTAssertEqual(decoded.expiresAt, info.expiresAt)
        XCTAssertEqual(decoded.entity, info.entity)
        XCTAssertEqual(decoded.reference, info.reference)
    }

    private func encode(_ info: MultibancoCheckoutAdditionalInfo) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try XCTUnwrap(String(data: encoder.encode(info), encoding: .utf8))
    }
}

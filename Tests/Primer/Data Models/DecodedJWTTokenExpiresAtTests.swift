//
//  DecodedJWTTokenExpiresAtTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
import XCTest

final class DecodedJWTTokenExpiresAtTests: XCTestCase {

    func test_expiresAt_dateTime_keepsTheTimeInTheDeviceZone() throws {
        let expected = Calendar.current.date(from: DateComponents(year: 2050, month: 1, day: 1, hour: 10))

        XCTAssertEqual(try decodeExpiresAt("2050-01-01T10:00:00"), expected)
    }

    func test_expiresAt_dateOnly_isMidnightUTC() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))

        XCTAssertEqual(try decodeExpiresAt("2050-01-01"), utc.date(from: DateComponents(year: 2050, month: 1, day: 1)))
    }

    func test_expiresAtFormat_thaiDeviceLocale_parsesTheGregorianDateTimeInTheDeviceZone() {
        // A Thai device counts years in the Buddhist calendar
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "th_TH")
        let expected = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2050, month: 1, day: 1, hour: 10))

        XCTAssertEqual(formatter.withVoucherExpirationDateFormat().date(from: "2050-01-01T10:00:00"), expected)
    }

    private func decodeExpiresAt(_ value: String) throws -> Date? {
        try JSONDecoder().decode(DecodedJWTToken.self, from: JSONSerialization.data(withJSONObject: ["expiresAt": value])).expiresAt
    }
}

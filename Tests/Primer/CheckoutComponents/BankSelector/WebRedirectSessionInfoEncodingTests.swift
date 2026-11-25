//
//  WebRedirectSessionInfoEncodingTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import XCTest

/// Drop-in, Headless and every other redirect method share this struct, so a nil issuer must not change their request.
final class WebRedirectSessionInfoEncodingTests: XCTestCase {

    func test_encode_withoutIssuer_hasNoIssuerKey() throws {
        let json = try encoded(WebRedirectSessionInfo(locale: "pl-PL", redirectionUrl: nil))

        XCTAssertEqual(json, ["locale": "pl-PL", "platform": "IOS"])
    }

    func test_encode_withIssuer_sendsIt() throws {
        let json = try encoded(WebRedirectSessionInfo(locale: "pl-PL", redirectionUrl: "myapp://primer", issuer: "66"))

        XCTAssertEqual(json, ["locale": "pl-PL", "platform": "IOS", "redirectionUrl": "myapp://primer", "issuer": "66"])
    }

    private func encoded(_ sessionInfo: WebRedirectSessionInfo) throws -> [String: String] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(sessionInfo)) as? [String: String])
    }
}

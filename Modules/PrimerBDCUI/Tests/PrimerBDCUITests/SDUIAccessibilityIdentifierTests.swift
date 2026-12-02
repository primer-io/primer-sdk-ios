//
//  SDUIAccessibilityIdentifierTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerBDCUI
import XCTest

final class SDUIAccessibilityIdentifierTests: XCTestCase {
    func testAComponentIsIdentifiedByItsSchemaID() {
        XCTAssertEqual(SDUIAccessibilityIdentifier.component(id: "confirm"), "primer_bdc_confirm")
    }

    func testAComponentWithoutAnIDHasNoIdentifier() {
        XCTAssertEqual(SDUIAccessibilityIdentifier.component(id: nil), "")
    }

    func testAnOptionIsIdentifiedByItsGroupAndValue() {
        XCTAssertEqual(
            SDUIAccessibilityIdentifier.option(groupID: "selectedCategory", value: "pay_later"),
            "primer_bdc_selectedCategory_pay_later"
        )
    }

    func testAnOptionInAGroupWithoutAnIDHasNoIdentifier() {
        XCTAssertEqual(SDUIAccessibilityIdentifier.option(groupID: nil, value: "pay_later"), "")
    }
}

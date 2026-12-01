//
//  VoucherContentTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import XCTest

final class VoucherContentTests: XCTestCase {

    private typealias Strings = CheckoutComponentsStrings
    private typealias Ids = AccessibilityIdentifiers

    func test_multibanco_showsEntityReferenceAmountAndDeadline() throws {
        let voucher = MultibancoCheckoutAdditionalInfo(expiresAt: "Jan 1, 2050 at 10:00", entity: "12345", reference: "123 456 789")

        let content = try XCTUnwrap(VoucherContent(voucher: voucher, formattedAmount: "€10.00"))

        XCTAssertEqual(content.title, Strings.formRedirectPendingTitle)
        XCTAssertEqual(content.fields, [
            VoucherContent.Field(label: Strings.multibancoVoucherEntity, value: "12345", identifier: Ids.Multibanco.voucherEntity),
            VoucherContent.Field(label: Strings.multibancoVoucherReference, value: "123 456 789", identifier: Ids.Multibanco.voucherReference),
            VoucherContent.Field(label: Strings.multibancoVoucherAmount, value: "€10.00", identifier: Ids.Multibanco.voucherAmount)
        ])
        XCTAssertEqual(content.expiry, Strings.multibancoVoucherExpires("Jan 1, 2050 at 10:00"))
        XCTAssertEqual(content.instructions, Strings.multibancoVoucherInstructions)
        XCTAssertEqual(content.identifiers.container, Ids.Multibanco.voucherContainer)
        XCTAssertEqual(content.identifiers.copyButton, Ids.Multibanco.copyButton)
        XCTAssertEqual(content.identifiers.doneButton, Ids.Multibanco.doneButton)
    }

    // The Drop-in shares entity, reference and deadline, without the amount.
    func test_multibanco_copiesTheLinesTheDropInShares() throws {
        let voucher = MultibancoCheckoutAdditionalInfo(expiresAt: "Jan 1, 2050 at 10:00", entity: "12345", reference: "123 456 789")

        let content = try XCTUnwrap(VoucherContent(voucher: voucher, formattedAmount: "€10.00"))

        XCTAssertEqual(content.copyText, [
            "\(Strings.multibancoVoucherEntity): 12345",
            "\(Strings.multibancoVoucherReference): 123 456 789",
            Strings.multibancoVoucherExpires("Jan 1, 2050 at 10:00")
        ].joined(separator: "\n"))
    }

    func test_multibanco_missingValues_areLeftOut() throws {
        let voucher = MultibancoCheckoutAdditionalInfo(expiresAt: nil, entity: nil, reference: "123 456 789")

        let content = try XCTUnwrap(VoucherContent(voucher: voucher, formattedAmount: nil))

        XCTAssertEqual(content.fields.map(\.identifier), [Ids.Multibanco.voucherReference])
        XCTAssertNil(content.expiry)
        XCTAssertEqual(content.copyText, "\(Strings.multibancoVoucherReference): 123 456 789")
    }

    func test_retailOutlet_showsTheCodeAsBefore() throws {
        let voucher = XenditCheckoutVoucherAdditionalInfo(expiresAt: "Jan 1, 2050", couponCode: "ABC123", retailerName: "Alfamart")

        let content = try XCTUnwrap(VoucherContent(voucher: voucher, formattedAmount: "€10.00"))

        XCTAssertEqual(content.title, Strings.retailOutletsVoucherTitle("Alfamart"))
        XCTAssertEqual(content.fields, [
            VoucherContent.Field(label: Strings.retailOutletsVoucherCodeLabel, value: "ABC123", identifier: Ids.RetailOutlets.voucherCode)
        ])
        XCTAssertEqual(content.expiry, Strings.retailOutletsVoucherExpires("Jan 1, 2050"))
        XCTAssertEqual(content.copyText, "ABC123")
        XCTAssertEqual(content.identifiers.container, Ids.RetailOutlets.voucherContainer)
    }
}

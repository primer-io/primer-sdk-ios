//
//  ApplePayContactActionsTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Contacts
import PassKit
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class ApplePayContactActionsTests: XCTestCase {

    // MARK: - make

    func test_make_fullContacts_sendsBillingShippingPhoneAndEmailInOrder() {
        let actions = ApplePayContactActions.make(
            billingContact: .applePayTest(givenName: "Bill", street: "1 Bill Street\nFlat 2"),
            shippingContact: .applePayTest(givenName: "Ship", street: "2 Ship Street", phone: "+31612345678", email: "ada@example.com")
        )

        XCTAssertEqual(actions.map(\.type), [.setBillingAddress, .setShippingAddress, .setMobileNumber, .setCustomerEmailAddress])
        guard actions.count == 4 else { return }
        XCTAssertEqual(actions[0].address(for: "billingAddress"), [
            "firstName": "Bill",
            "lastName": "Lovelace",
            "addressLine1": "1 Bill Street",
            "addressLine2": "Flat 2",
            "city": "Amsterdam",
            "postalCode": "1011 AB",
            "state": "NH",
            "countryCode": "NL"
        ])
        XCTAssertEqual(actions[1].address(for: "shippingAddress")?["firstName"], "Ship")
        XCTAssertEqual(actions[1].address(for: "shippingAddress")?["addressLine1"], "2 Ship Street")
        XCTAssertNil(actions[1].address(for: "shippingAddress")?["addressLine2"])
        XCTAssertEqual(actions[2].params?["mobileNumber"] as? String, "+31612345678")
        XCTAssertEqual(actions[3].params?["emailAddress"] as? String, "ada@example.com")
    }

    func test_make_lowercaseCountryCode_isSentInUppercase() {
        let actions = ApplePayContactActions.make(billingContact: nil, shippingContact: .applePayTest(countryCode: "gb"))

        XCTAssertEqual(actions.first?.address(for: "shippingAddress")?["countryCode"], "GB")
    }

    func test_make_phoneAndEmailWithoutAnAddress_goOnTheirOwn() {
        let actions = ApplePayContactActions.make(
            billingContact: nil,
            shippingContact: .applePayTest(hasPostalAddress: false, phone: "+31612345678", email: "ada@example.com")
        )

        XCTAssertEqual(actions.map(\.type), [.setMobileNumber, .setCustomerEmailAddress])
    }

    func test_make_emptyPhoneAndEmail_areSkipped() {
        let actions = ApplePayContactActions.make(billingContact: nil, shippingContact: .applePayTest(phone: "", email: ""))

        XCTAssertEqual(actions.map(\.type), [.setShippingAddress])
    }

    func test_make_contactsWithoutAPostalAddress_sendNoAddress() {
        let actions = ApplePayContactActions.make(
            billingContact: .applePayTest(hasPostalAddress: false),
            shippingContact: .applePayTest(hasPostalAddress: false)
        )

        XCTAssertTrue(actions.isEmpty)
    }

    func test_make_noContacts_sendsNothing() {
        XCTAssertTrue(ApplePayContactActions.make(billingContact: nil, shippingContact: nil).isEmpty)
    }

    // MARK: - requests

    func test_requests_sessionWithACustomer_isOneRequest() {
        let requests = ApplePayContactActions.requests(for: fourActions(), sessionHasCustomer: true)

        XCTAssertEqual(requests.map { $0.map(\.type) }, [[.setBillingAddress, .setShippingAddress, .setMobileNumber, .setCustomerEmailAddress]])
    }

    func test_requests_sessionWithoutACustomer_sendsTheShippingAddressAloneFirst() {
        let requests = ApplePayContactActions.requests(for: fourActions(), sessionHasCustomer: false)

        XCTAssertEqual(requests.map { $0.map(\.type) }, [[.setShippingAddress], [.setBillingAddress, .setMobileNumber, .setCustomerEmailAddress]])
    }

    func test_requests_sessionWithoutACustomerOrShippingAddress_sendsTheFirstActionAlone() {
        let actions = ApplePayContactActions.make(
            billingContact: .applePayTest(),
            shippingContact: .applePayTest(hasPostalAddress: false, email: "ada@example.com")
        )

        let requests = ApplePayContactActions.requests(for: actions, sessionHasCustomer: false)

        XCTAssertEqual(requests.map { $0.map(\.type) }, [[.setBillingAddress], [.setCustomerEmailAddress]])
    }

    func test_requests_oneAction_isOneRequest() {
        let actions = ApplePayContactActions.make(billingContact: nil, shippingContact: .applePayTest())

        XCTAssertEqual(ApplePayContactActions.requests(for: actions, sessionHasCustomer: false).count, 1)
    }

    func test_requests_noActions_isNoRequest() {
        XCTAssertTrue(ApplePayContactActions.requests(for: [], sessionHasCustomer: false).isEmpty)
    }

    // MARK: - Helpers

    private func fourActions() -> [ClientSession.Action] {
        ApplePayContactActions.make(
            billingContact: .applePayTest(),
            shippingContact: .applePayTest(phone: "+31612345678", email: "ada@example.com")
        )
    }
}

extension PKContact {
    /// A contact as Apple Pay returns it after authorization. While the sheet is open Apple redacts it
    /// to empty names and street, and often an empty state.
    static func applePayTest(
        givenName: String? = "Ada",
        familyName: String? = "Lovelace",
        hasPostalAddress: Bool = true,
        street: String = "1 Main Street",
        state: String = "NH",
        countryCode: String = "nl",
        phone: String? = nil,
        email: String? = nil
    ) -> PKContact {
        let contact = PKContact()
        var name = PersonNameComponents()
        name.givenName = givenName
        name.familyName = familyName
        contact.name = name
        if hasPostalAddress {
            let address = CNMutablePostalAddress()
            address.street = street
            address.city = "Amsterdam"
            address.postalCode = "1011 AB"
            address.state = state
            address.isoCountryCode = countryCode
            contact.postalAddress = address
        }
        contact.phoneNumber = phone.map { CNPhoneNumber(stringValue: $0) }
        contact.emailAddress = email
        return contact
    }
}

extension ClientSession.Action {
    func address(for key: String) -> [String: String]? {
        (params?[key] as? [String: Any])?.compactMapValues { $0 as? String }
    }
}

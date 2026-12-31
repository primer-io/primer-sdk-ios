//
//  ApplePayContactActions.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Contacts
@preconcurrency import PassKit

/// Client-session actions for the contact the shopper gives the Apple Pay sheet. They follow what the
/// contact carries, not the fields the merchant asked for, because Express Checkout asks for an address itself.
@available(iOS 15.0, *)
@MainActor
enum ApplePayContactActions {

  /// Each value goes on its own, so a phone or email reaches the session without an address.
  static func make(billingContact: PKContact?, shippingContact: PKContact?) -> [ClientSession.Action] {
    [
      address(of: billingContact).map(ClientSession.Action.setBillingAddressActionWithParameters),
      address(of: shippingContact).map(ClientSession.Action.setShippingAddressActionWithParameters),
      nonEmpty(shippingContact?.phoneNumber?.stringValue).map { ClientSession.Action.setMobileNumberAction(mobileNumber: $0) },
      nonEmpty(shippingContact?.emailAddress).map(ClientSession.Action.setCustomerEmailAddress)
    ].compactMap { $0 }
  }

  /// The backend keeps a field left out, so only the empty name and street Apple redacts in the open sheet are left out.
  static func sheetShippingAddress(of contact: PKContact?) -> ClientSession.Action? {
    guard let address = address(of: contact) else { return nil }
    let redacted = ["firstName", "lastName", "addressLine1"]
    return .setShippingAddressActionWithParameters(address.filter { !redacted.contains($0.key) || ($0.value as? String) != "" })
  }

  /// On a session without a customer, every action of one request creates its own and only one is kept,
  /// so one action goes first to create it: the shipping address when there is one.
  static func requests(for actions: [ClientSession.Action], sessionHasCustomer: Bool) -> [[ClientSession.Action]] {
    guard !sessionHasCustomer, actions.count > 1 else { return actions.isEmpty ? [] : [actions] }
    var rest = actions
    let first = rest.remove(at: rest.firstIndex { $0.type == .setShippingAddress } ?? 0)
    return [[first], rest]
  }

  private static func address(of contact: PKContact?) -> [String: Any]? {
    guard let contact, contact.postalAddress != nil else { return nil }
    return try? ClientSession.Address(from: ApplePayAuthorizationCoordinator.address(from: contact)).asDictionary()
  }

  /// The backend fails the whole request on an empty value.
  private static func nonEmpty(_ value: String?) -> String? {
    value?.isEmpty == false ? value : nil
  }
}

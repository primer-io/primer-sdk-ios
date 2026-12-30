//
//  VoucherContent.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

/// What the voucher screen shows for one voucher method.
struct VoucherContent: Equatable {

  struct Field: Equatable {
    let label: String
    let value: String
    let identifier: String
  }

  struct Identifiers: Equatable {
    let container: String
    let title: String
    let expiry: String
    let copyButton: String
    let doneButton: String
  }

  let title: String
  let fields: [Field]
  let expiry: String?
  let instructions: String
  let copyTitle: String
  let copiedTitle: String
  let copyText: String
  let identifiers: Identifiers
}

extension VoucherContent {

  /// `nil` for a voucher the screen does not know, which then gets the plain success screen.
  init?(voucher: PrimerCheckoutVoucherAdditionalInfo, formattedAmount: String?) {
    switch voucher {
    case let voucher as XenditCheckoutVoucherAdditionalInfo: self.init(retailOutlet: voucher)
    case let voucher as MultibancoCheckoutAdditionalInfo: self.init(multibanco: voucher, formattedAmount: formattedAmount)
    default: return nil
    }
  }

  private init(retailOutlet voucher: XenditCheckoutVoucherAdditionalInfo) {
    typealias Ids = AccessibilityIdentifiers.RetailOutlets
    title = CheckoutComponentsStrings.retailOutletsVoucherTitle(voucher.retailerName)
    fields = [
      Field(label: CheckoutComponentsStrings.retailOutletsVoucherCodeLabel, value: voucher.couponCode, identifier: Ids.voucherCode)
    ]
    expiry = CheckoutComponentsStrings.retailOutletsVoucherExpires(voucher.expiresAt)
    instructions = CheckoutComponentsStrings.retailOutletsVoucherInstructions
    copyTitle = CheckoutComponentsStrings.retailOutletsVoucherCopy
    copiedTitle = CheckoutComponentsStrings.retailOutletsVoucherCopied
    copyText = voucher.couponCode
    identifiers = Identifiers(
      container: Ids.voucherContainer,
      title: Ids.voucherTitle,
      expiry: Ids.voucherExpiry,
      copyButton: Ids.copyButton,
      doneButton: Ids.doneButton
    )
  }

  // Rows without a value are left out, as in the Drop-in.
  private init(multibanco voucher: MultibancoCheckoutAdditionalInfo, formattedAmount: String?) {
    typealias Ids = AccessibilityIdentifiers.Multibanco
    let entity = voucher.entity.map {
      Field(label: CheckoutComponentsStrings.multibancoVoucherEntity, value: $0, identifier: Ids.voucherEntity)
    }
    let reference = voucher.reference.map {
      Field(label: CheckoutComponentsStrings.multibancoVoucherReference, value: $0, identifier: Ids.voucherReference)
    }
    title = CheckoutComponentsStrings.formRedirectPendingTitle
    fields = [
      entity,
      reference,
      formattedAmount.map { Field(label: CheckoutComponentsStrings.multibancoVoucherAmount, value: $0, identifier: Ids.voucherAmount) }
    ].compactMap { $0 }
    expiry = voucher.expiresAt.map(CheckoutComponentsStrings.multibancoVoucherExpires)
    instructions = CheckoutComponentsStrings.multibancoVoucherInstructions
    copyTitle = CheckoutComponentsStrings.multibancoVoucherCopy
    copiedTitle = CheckoutComponentsStrings.multibancoVoucherCopied
    // The lines the Drop-in shares: entity, reference and deadline.
    copyText = ([entity, reference].compactMap { $0.map { "\($0.label): \($0.value)" } } + [expiry].compactMap { $0 })
      .joined(separator: "\n")
    identifiers = Identifiers(
      container: Ids.voucherContainer,
      title: Ids.voucherTitle,
      expiry: Ids.voucherExpiry,
      copyButton: Ids.copyButton,
      doneButton: Ids.doneButton
    )
  }
}

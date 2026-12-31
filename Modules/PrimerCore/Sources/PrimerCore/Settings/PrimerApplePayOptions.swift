//
//  PrimerApplePayOptions.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import PrimerFoundation

public final class PrimerApplePayOptions: Codable {

    @_spi(PrimerInternal) public let merchantIdentifier: String
    @available(*, deprecated, message: "Use Client Session API to provide merchant name value: https://primer.io/docs/payment-methods/apple-pay/direct-integration#prepare-the-client-session")
    @_spi(PrimerInternal) public let merchantName: String?
    @available(*, deprecated, message: "Use BillingOptions to configure required billing fields.")
    @_spi(PrimerInternal) public let isCaptureBillingAddressEnabled: Bool
    /// Set it to `false` to leave Apple Pay out of the payment methods when the device does not support it.
    /// Default value is `true`. Only Headless reads this flag. Checkout Components ignores it.
    @_spi(PrimerInternal) public let showApplePayForUnsupportedDevice: Bool
    /// Due to merchant report about ApplePay flow which was not presenting because
    /// canMakePayments(usingNetworks:) was returning false if there were no cards in the Wallet,
    /// we introduced this flag to continue supporting the old behaviour. Default value is `true`.
    @_spi(PrimerInternal) public let checkProvidedNetworks: Bool
    @_spi(PrimerInternal) public let shippingOptions: ShippingOptions?
    @_spi(PrimerInternal) public let billingOptions: BillingOptions?
    /// Card types the Apple Pay sheet should offer. `nil` or empty allows all types.
    @_spi(PrimerInternal) public let allowedCardTypes: [CardType]?

    public init(
        merchantIdentifier: String,
        merchantName: String?,
        isCaptureBillingAddressEnabled: Bool = false,
        showApplePayForUnsupportedDevice: Bool = true,
        checkProvidedNetworks: Bool = true
    ) {
        self.merchantIdentifier = merchantIdentifier
        self.merchantName = merchantName
        self.isCaptureBillingAddressEnabled = isCaptureBillingAddressEnabled
        self.showApplePayForUnsupportedDevice = showApplePayForUnsupportedDevice
        self.checkProvidedNetworks = checkProvidedNetworks
        shippingOptions = nil
        billingOptions = nil
        allowedCardTypes = nil
    }

    public init(
        merchantIdentifier: String,
        merchantName: String?,
        isCaptureBillingAddressEnabled: Bool = false,
        showApplePayForUnsupportedDevice: Bool = true,
        checkProvidedNetworks: Bool = true,
        shippingOptions: ShippingOptions? = nil,
        billingOptions: BillingOptions? = nil,
        allowedCardTypes: [CardType]? = nil
    ) {
        self.merchantIdentifier = merchantIdentifier
        self.merchantName = merchantName
        self.isCaptureBillingAddressEnabled = isCaptureBillingAddressEnabled
        self.showApplePayForUnsupportedDevice = showApplePayForUnsupportedDevice
        self.checkProvidedNetworks = checkProvidedNetworks
        self.shippingOptions = shippingOptions
        self.billingOptions = billingOptions
        self.allowedCardTypes = allowedCardTypes
    }

    public struct ShippingOptions: Codable {
        public let shippingContactFields: [RequiredContactField]?
        public let requireShippingMethod: Bool

        public init(
            shippingContactFields: [RequiredContactField]? = nil,
            requireShippingMethod: Bool
        ) {
            self.shippingContactFields = shippingContactFields
            self.requireShippingMethod = requireShippingMethod
        }
    }

    public struct BillingOptions: Codable {
        public let requiredBillingContactFields: [RequiredContactField]?

        public init(requiredBillingContactFields: [RequiredContactField]? = nil) {
            self.requiredBillingContactFields = requiredBillingContactFields
        }
    }

    public enum RequiredContactField: String, Codable {
        case name, emailAddress, phoneNumber, postalAddress
    }
}

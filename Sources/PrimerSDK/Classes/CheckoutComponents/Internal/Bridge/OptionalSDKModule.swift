//
//  OptionalSDKModule.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerFoundation

/// A payment method that lists only when the app links its SDK module.
@available(iOS 15.0, *)
struct OptionalSDKModule {

    let paymentMethodType: String
    let isLinked: Bool
    let missingWarning: String

    static let all = [iPay88, klarna, nolPay]

    static let iPay88 = OptionalSDKModule(
        paymentMethodType: PrimerPaymentMethodType.iPay88Card.rawValue,
        isLinked: IPay88PaymentMethod.isSDKLinked,
        missingWarning: """
        iPay88 configuration has been found but module 'PrimerIPay88MYSDK' is missing. \
        Add "pod 'PrimerIPay88MYSDK'" to your Podfile, or with Swift Package Manager \
        use the PrimerSDK version that ends in -3ds-ipay88.
        """
    )

    static let klarna = OptionalSDKModule(
        paymentMethodType: PrimerPaymentMethodType.klarna.rawValue,
        isLinked: isKlarnaLinked,
        missingWarning: """
        Klarna configuration has been found but module 'PrimerKlarnaSDK' is missing. \
        Add "pod 'PrimerKlarnaSDK'" to your Podfile, or with Swift Package Manager \
        use the PrimerSDK version that ends in -3ds-klarna.
        """
    )

    static let nolPay = OptionalSDKModule(
        paymentMethodType: NolPayPaymentMethod.paymentMethodType,
        isLinked: NolPayPaymentMethod.isSDKLinked,
        missingWarning: """
        NolPay configuration has been found but module 'PrimerNolPaySDK' is missing. \
        Add "pod 'PrimerNolPaySDK'" to your Podfile, or with Swift Package Manager \
        use the PrimerSDK version that ends in -3ds-nolpay.
        """
    )

    #if canImport(PrimerKlarnaSDK)
        private static let isKlarnaLinked = true
    #else
        private static let isKlarnaLinked = false
    #endif

    /// One warning per configured payment method whose module the app does not link.
    static func missingWarnings(for paymentMethodTypes: [String], modules: [OptionalSDKModule] = all) -> [String] {
        modules.filter { !$0.isLinked && paymentMethodTypes.contains($0.paymentMethodType) }.map(\.missingWarning)
    }
}

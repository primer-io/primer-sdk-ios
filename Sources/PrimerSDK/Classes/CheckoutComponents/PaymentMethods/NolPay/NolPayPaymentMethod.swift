//
//  NolPayPaymentMethod.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
struct NolPayPaymentMethod: PaymentMethodProtocol {

    static let paymentMethodType = PrimerPaymentMethodType.nolPay.rawValue

    #if canImport(PrimerNolPaySDK)
        static let isSDKLinked = true
    #else
        static let isSDKLinked = false
    #endif

    @MainActor
    static func register() {
        PaymentMethodRegistry.shared.register(
            forKey: paymentMethodType,
            scopeCreator: createScope,
            viewCreator: createView
        )
    }

    @MainActor
    static func createScope(
        checkoutScope: PrimerCheckoutScope,
        diContainer: any ContainerProtocol
    ) async throws -> any PrimerPaymentMethodScope {
        let (defaultCheckoutScope, paymentMethodContext) = try DefaultCheckoutScope.validated(from: checkoutScope)
        return DefaultNolPayScope(
            checkoutScope: defaultCheckoutScope,
            presentationContext: paymentMethodContext,
            repository: try await diContainer.resolve(NolPayRepository.self),
            analyticsInteractor: try? await diContainer.resolve(CheckoutComponentsAnalyticsInteractorProtocol.self)
        )
    }

    @MainActor
    static func createView(checkoutScope: any PrimerCheckoutScope) -> AnyView? {
        checkoutScope.getPaymentMethodScope(DefaultNolPayScope.self).map { AnyView(NolPayScreen(scope: $0)) }
    }
}

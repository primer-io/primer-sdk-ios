//
//  IPay88PaymentMethod.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
struct IPay88PaymentMethod: PaymentMethodProtocol {

    static let paymentMethodType = PrimerPaymentMethodType.iPay88Card.rawValue

    #if canImport(PrimerIPay88MYSDK)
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

        let mapper = try? await diContainer.resolve(PaymentMethodMapper.self)
        let paymentMethod: CheckoutPaymentMethod? = defaultCheckoutScope.availablePaymentMethods
            .first { $0.type == paymentMethodType }
            .flatMap { mapper?.mapToPublic($0) }
        // One instance for both, so cancelling the scope stops the polling and closes the page.
        let repository = try await diContainer.resolve(IPay88Repository.self)

        return DefaultWebRedirectScope(
            paymentMethodType: paymentMethodType,
            checkoutScope: defaultCheckoutScope,
            presentationContext: paymentMethodContext,
            processWebRedirectInteractor: ProcessIPay88PaymentInteractorImpl(repository: repository),
            accessibilityService: try? await diContainer.resolve(AccessibilityAnnouncementService.self),
            analyticsInteractor: try? await diContainer.resolve(CheckoutComponentsAnalyticsInteractorProtocol.self),
            repository: repository,
            paymentMethod: paymentMethod,
            surchargeAmount: paymentMethod?.formattedSurcharge
        )
    }

    @MainActor
    static func createView(checkoutScope: any PrimerCheckoutScope) -> AnyView? {
        guard let scope: DefaultWebRedirectScope = checkoutScope.getPaymentMethodScope(for: paymentMethodType) else {
            return nil
        }
        return scope.screen.map { AnyView($0(scope)) } ?? AnyView(WebRedirectScreen(scope: scope))
    }

    /// The values the iPay88 page needs that are missing, checked before listing it as the Drop-in does.
    static func missingValues(for method: PrimerPaymentMethod, in clientSession: ClientSession.APIResponse?, amount: Int?) -> [String] {
        let customer = clientSession?.customer
        let checks = [
            ("configuration.id", method.id != nil),
            ("configuration.merchantId", method.options is MerchantOptions),
            ("amount", (amount ?? 0) != 0),
            ("order.lineItems", !(clientSession?.order?.lineItems ?? []).isEmpty),
            ("customer.firstName", customer?.firstName != nil),
            ("customer.lastName", customer?.lastName != nil),
            ("customer.emailAddress", customer?.emailAddress != nil)
        ]
        return checks.filter { !$0.1 }.map(\.0)
    }
}

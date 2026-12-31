//
//  ProcessIPay88PaymentInteractor.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

@available(iOS 15.0, *)
final class ProcessIPay88PaymentInteractorImpl: ProcessWebRedirectPaymentInteractor, LogReporter {

    private let repository: IPay88Repository
    private let clientSessionActionsFactory: () -> ClientSessionActionsProtocol

    init(
        repository: IPay88Repository,
        clientSessionActionsFactory: @escaping () -> ClientSessionActionsProtocol = { ClientSessionActionsModule() }
    ) {
        self.repository = repository
        self.clientSessionActionsFactory = clientSessionActionsFactory
    }

    func execute(paymentMethodType: String, issuer _: String?) async throws -> PaymentResult {
        do {
            try await clientSessionActionsFactory().selectPaymentMethodIfNeeded(paymentMethodType, cardNetwork: nil)
            let payment: IPay88Payment
            switch try await repository.createPayment() {
            case let .requiresAction(created):
                payment = created
            case let .completed(result):
                return result
            }
            return try await PaymentFailure.attaching(payment.checkoutData) {
                let resumeToken = try await repository.showPaymentPage(for: payment)
                return try await repository.resumePayment(resumeToken: resumeToken)
            }
        } catch {
            logger.error(message: "[iPay88] Payment failed: \(error)", error: error)
            throw error
        }
    }
}

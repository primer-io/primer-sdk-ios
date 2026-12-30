//
//  CreateResumePaymentService.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerNetworking

protocol CreateResumePaymentServiceProtocol {
    func createPayment(paymentRequest: Request.Body.Payment.Create) async throws -> Response.Body.Payment
    func completePayment(
        clientToken: DecodedJWTToken,
        completeUrl: URL,
        body: Request.Body.Payment.Complete
    ) async throws
    func resumePaymentWithPaymentId(_ paymentId: String, paymentResumeRequest: Request.Body.Payment.Resume) async throws -> Response.Body.Payment
}

private enum CreateResumePaymentCallType: String {
    case create
    case resume
}

final class CreateResumePaymentService: CreateResumePaymentServiceProtocol {
    let apiClient: PrimerAPIClientCreateResumePaymentProtocol

    let paymentMethodType: String

    init(
        paymentMethodType: String,
        apiClient: PrimerAPIClientCreateResumePaymentProtocol = PrimerAPIClient()
    ) {
        self.paymentMethodType = paymentMethodType
        self.apiClient = apiClient
    }

    func createPayment(paymentRequest: Request.Body.Payment.Create) async throws -> Response.Body.Payment {
        // A payment started while this request is out stores its own key, which must survive this one.
        let idempotencyKey = PrimerInternal.shared.currentIdempotencyKey
        defer {
            if PrimerInternal.shared.currentIdempotencyKey == idempotencyKey { PrimerInternal.shared.currentIdempotencyKey = nil }
        }

        guard let clientToken = PrimerAPIConfigurationModule.decodedJWTToken else {
            throw handled(primerError: .invalidClientToken())
        }

        let paymentResponse = try await apiClient.createPayment(
            clientToken: clientToken,
            paymentRequestBody: paymentRequest
        )

        try validateResponse(paymentResponse: paymentResponse, callType: .create)
        return paymentResponse
    }

    /**
     * Validates the response from the payment API.
     *
     * This private method checks the `checkoutOutcome` of the payment response and throws an error if the
     * payment creation should fail based on the provided call type. It handles both the new checkoutOutcome logic
     * and the old logic based on the payment status.
     *
     * - Parameters:
     *   - paymentResponse: A `Response.Body.Payment` object representing the payment response.
     *   - callType: A `CreateResumePaymentCallType` indicating whether this is a create or resume call.
     *
     * - Throws: A `PrimerError` if the payment creation should fail.
     */
    private func validateResponse(paymentResponse: Response.Body.Payment, callType: CreateResumePaymentCallType) throws {
        if let checkoutOutcome = paymentResponse.checkoutOutcome {
            switch checkoutOutcome {
            case .complete: return
            case .failure: throw createPaymentFailedError(paymentResponse: paymentResponse)
            default: break // Continue with old logic
            }
        }

        /* Old logic */
        let shouldFail = (callType == .resume && paymentResponse.shouldFailPaymentCreationWhenPending) || paymentResponse
            .shouldFailPaymentCreationImmediately

        if shouldFail {
            throw createPaymentFailedError(paymentResponse: paymentResponse)
        }
    }

    // Helper method to create a payment failed error
    private func createPaymentFailedError(paymentResponse: Response.Body.Payment, description: String? = nil) -> PrimerError {
        PrimerError.paymentFailed(
            paymentMethodType: paymentMethodType,
            paymentId: paymentResponse.id ?? "unknown",
            orderId: paymentResponse.orderId ?? nil,
            status: paymentResponse.status.rawValue
        )
    }

    func resumePaymentWithPaymentId(_ paymentId: String, paymentResumeRequest: Request.Body.Payment.Resume) async throws -> Response.Body.Payment {
        guard let clientToken = PrimerAPIConfigurationModule.decodedJWTToken else {
            throw handled(primerError: .invalidClientToken())
        }

        let paymentResponse: Response.Body.Payment
        do {
            paymentResponse = try await apiClient.resumePayment(
                clientToken: clientToken,
                paymentId: paymentId,
                paymentResumeRequest: paymentResumeRequest
            )
        } catch {
            throw handled(primerError: .failedToResumePayment(
                paymentMethodType: paymentMethodType,
                description: error.localizedDescription
            ))
        }

        // Validated outside the catch so a declined resume keeps its payment id, order id and status.
        try validateResponse(paymentResponse: paymentResponse, callType: .resume)
        return paymentResponse
    }

    /**
     * Completes a payment using the provided JWT token and URL.
     *
     * This method performs an API call to complete a payment, using a decoded JWT token for authentication
     * and a URL indicating where the completion request should be sent.
     *
     * - Parameters:
     *   - clientToken: A `DecodedJWTToken` representing the client's authentication token.
     *   - completeUrl: An `URL` indicating the endpoint for completing the payment.
     *   - body: The payment completion request body.
     *
     * - Throws: An error if the payment completion fails during the API call.
     */
    func completePayment(
        clientToken: DecodedJWTToken,
        completeUrl: URL,
        body: Request.Body.Payment.Complete
    ) async throws {
        _ = try await apiClient.completePayment(
            clientToken: clientToken,
            url: completeUrl,
            paymentRequest: body
        )
    }
}

private extension Response.Body.Payment {
    var shouldFailPaymentCreationImmediately: Bool {
        id == nil || status == .failed
    }

    var shouldFailPaymentCreationWhenPending: Bool {
        status == .pending && showSuccessCheckoutOnPendingPayment != true
    }
}

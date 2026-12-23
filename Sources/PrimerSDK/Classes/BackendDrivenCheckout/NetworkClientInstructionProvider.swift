//
//  NetworkClientInstructionProvider.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerBDCCore
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerNetworking

struct NetworkClientInstructionProvider: ClientInstructionProvider {

    let paymentMethod: PrimerPaymentMethod
    let networkService: NetworkServiceProtocol
    let paymentReadTimeout: TimeInterval
    let instructionWaitTimeout: TimeInterval
    let generatedIdempotencyKey = UUID().uuidString

    private static let defaultPollDelayMilliseconds = 1000
    private static let payAttempts = 4
    private static let startAttempts = 3
    private static let pollAttempts = 4
    private static let retryDelayMilliseconds = 250
    private static let paymentReadDelayMilliseconds = 250
    private static let idempotencyConflictErrorId = "TransactionRequestIdempotencyKeyAlreadyExists"

    var payIdempotencyKey: String { PrimerInternal.shared.currentIdempotencyKey ?? generatedIdempotencyKey }

    init(
        paymentMethod: PrimerPaymentMethod,
        networkService: NetworkServiceProtocol = defaultNetworkService,
        paymentReadTimeout: TimeInterval = 90,
        instructionWaitTimeout: TimeInterval = 30
    ) {
        self.paymentMethod = paymentMethod
        self.networkService = networkService
        self.paymentReadTimeout = paymentReadTimeout
        self.instructionWaitTimeout = instructionWaitTimeout
    }

    func fetchPayInstruction() async throws -> ClientInstruction {
        try await pay(.pay(paymentMethod: paymentMethod, idempotencyKey: payIdempotencyKey))
    }

    func fetchPayInstruction(paymentInstrumentTokenId: String) async throws -> ClientInstruction {
        try await pay(.payWithToken(paymentInstrumentTokenId: paymentInstrumentTokenId, idempotencyKey: payIdempotencyKey))
    }

    func fetchSetupFlow() async throws -> SetupFlow {
        let endpoint: BackendDrivenCheckoutEndpoint = .setup(paymentMethod: paymentMethod, idempotencyKey: UUID().uuidString)
        switch try await request(endpoint, attempts: Self.startAttempts) as SetupStartResponse {
        case let .ended(ended):
            throw SetupEnded(reason: ended.reason)
        case let .started(response):
            return try response.toSetupFlow(defaultPollDelayMilliseconds: Self.defaultPollDelayMilliseconds, fingerprint: response.instruction.payload?.fingerprint)
        }
    }

    func fetchSetupState(setupId: String, fingerprint: String?) async throws -> SetupState {
        let endpoint: BackendDrivenCheckoutEndpoint = .pollSetup(setupId: setupId, fingerprint: fingerprint)
        let response: SetupStateResponse
        do {
            response = try await request(endpoint, attempts: Self.pollAttempts)
        } catch where Self.isTransient(error) {
            throw SetupEnded(reason: .failed)
        }
        switch response {
        case let .ended(ended):
            return SetupState(instruction: .ended(reason: ended.reason), nextPoll: .suspend)
        case let .state(response):
            return SetupState(
                instruction: try response.toSetupInstruction(),
                nextPoll: response.instruction.nextPoll ?? .suspend,
                pollDelayMilliseconds: response.instruction.pollDelayMilliseconds ?? Self.defaultPollDelayMilliseconds,
                parameters: response.instruction.payload?.parameters,
                fingerprint: response.instruction.payload?.fingerprint
            )
        }
    }

    func fetchNextInstruction() async throws -> ClientInstruction {
        let response: ClientSessionInstructionResponse = try await request(.expandClientSession)
        return response.clientInstruction.toClientInstruction(response: response)
    }

    private func pay(_ endpoint: BackendDrivenCheckoutEndpoint) async throws -> ClientInstruction {
        let usesMerchantKey = PrimerInternal.shared.currentIdempotencyKey != nil
        var attempt = 1
        while true {
            do {
                let response: ClientSessionInstructionResponse = try await networkService.request(endpoint)
                return response.clientInstruction.toClientInstruction(response: response)
            } catch where attempt < Self.payAttempts && Self.isTransient(error) {
                attempt += 1
                try await Task.sleep(nanoseconds: UInt64(Self.retryDelayMilliseconds) * 1_000_000)
            } catch let InternalError.serverError(status, response?, diagnosticsId)
                where response.errorId == Self.idempotencyConflictErrorId {
                guard !usesMerchantKey || attempt > 1 else {
                    var redacted = response
                    redacted.paymentReference = nil
                    throw InternalError.serverError(status: status, response: redacted, diagnosticsId: diagnosticsId)
                }
                guard let paymentReference = response.paymentReference else {
                    return try await awaitInstruction(attempts: attempt)
                }
                return try await recover(paymentReference: paymentReference, attempts: attempt)
            }
        }
    }

    private func recover(paymentReference: String, attempts: Int) async throws -> ClientInstruction {
        do {
            let payment = try await readPayment(id: paymentReference)
            Self.log("BDC recovered the payment of an idempotency conflict.", severity: .info, attempts: attempts, status: payment.status)
            if payment.isPending { return .wait(delayMilliseconds: 0) }
            return .end(
                outcome: payment.succeeded ? .complete : .failure,
                payment: PaymentInfo(id: payment.id, orderId: payment.orderId, status: payment.status)
            )
        } catch {
            Self.log("BDC could not read the payment of an idempotency conflict: \(error)", severity: .error, attempts: attempts)
            throw error
        }
    }

    private func awaitInstruction(attempts: Int) async throws -> ClientInstruction {
        Self.log("BDC idempotency conflict names no payment yet, waiting for the session's instruction.", severity: .info, attempts: attempts)
        let deadline = Date().addingTimeInterval(instructionWaitTimeout)
        while true {
            let session: PendingClientSessionResponse = try await request(.expandClientSession, attempts: Self.pollAttempts)
            if let clientInstruction = session.clientInstruction {
                let response = ClientSessionInstructionResponse(clientInstruction: clientInstruction, currentAttempt: session.currentAttempt)
                return clientInstruction.toClientInstruction(response: response)
            }
            guard Date() < deadline else {
                Self.log("BDC found no instruction for the payment of an idempotency conflict.", severity: .error, attempts: attempts)
                throw ConflictRecoveryError.noInstruction
            }
            try await Task.sleep(nanoseconds: UInt64(Self.defaultPollDelayMilliseconds) * 1_000_000)
        }
    }

    private func readPayment(id: String) async throws -> PaymentStateResponse {
        let deadline = Date().addingTimeInterval(paymentReadTimeout)
        while true {
            let payment: PaymentStateResponse = try await request(.payment(id: id), attempts: Self.pollAttempts)
            if !payment.isPending || payment.requiredAction != nil { return payment }
            guard Date() < deadline else { throw ConflictRecoveryError.paymentStillPending }
            try await Task.sleep(nanoseconds: UInt64(Self.paymentReadDelayMilliseconds) * 1_000_000)
        }
    }

    private static func log(_ message: String, severity: Analytics.Event.Property.Severity, attempts: Int, status: String? = nil) {
        var context: [String: Any] = ["attempts": attempts]
        if let status { context["paymentStatus"] = status }
        let messageType: Analytics.Event.Property.MessageType = severity == .error ? .error : .info
        Analytics.Service.fire(event: .message(message: message, messageType: messageType, severity: severity, context: context))
    }

    private func request<T: Decodable>(_ endpoint: BackendDrivenCheckoutEndpoint, attempts: Int = 1) async throws -> T {
        var attempt = 1
        while true {
            do {
                return try await networkService.request(endpoint)
            } catch where attempt < attempts && Self.isTransient(error) {
                attempt += 1
                try await Task.sleep(nanoseconds: UInt64(Self.retryDelayMilliseconds) * 1_000_000)
            }
        }
    }

    private static func isTransient(_ error: Error) -> Bool {
        if error.isNetworkError { return true }
        if case let InternalError.missingHTTPResponse(underlyingError?, _) = error { return underlyingError.isNetworkError }
        if case let InternalError.serverError(status, _, _) = error { return (500...599).contains(status) }
        return false
    }
}

private extension ClientInstructionDataResponse {
    func toClientInstruction(response: ClientSessionInstructionResponse) -> ClientInstruction {
        switch response.clientInstruction.type {
        case let .wait(waitResponse):
            .wait(delayMilliseconds: waitResponse.pollDelayMilliseconds ?? 0)
        case let .execute(executeResponse):
            .execute(
                delayMilliseconds: executeResponse.pollDelayMilliseconds ?? 0,
                schema: executeResponse.schema,
                parameters: executeResponse.parameters,
                currentAttempt: response.currentAttempt
            )
        case let .end(endResponse):
            .end(
                outcome: endResponse.payload.checkoutOutcome?.toCheckoutOutcome(),
                payment: endResponse.payload.payment?.toPaymentInfo()
            )
        }
    }
}

private extension Response.Body.Payment.CheckoutOutcome {
    func toCheckoutOutcome() -> CheckoutOutcome {
        switch self {
        case .complete: .complete
        case .failure: .failure
        case .determineFromPaymentStatus: .determineFromPaymentStatus
        }
    }
}

private extension PrimerCheckoutDataPayment {
    func toPaymentInfo() -> PaymentInfo {
        PaymentInfo(id: id, orderId: orderId, status: status)
    }
}

extension ClientInstructionSetupStateResponse {
    func toSetupFlow(defaultPollDelayMilliseconds: Int, fingerprint: String?) throws -> SetupFlow {
        if instruction.type == .execute, instruction.payload?.parameters == nil { throw SetupStateError.missingParameters }
        return SetupFlow(
            instruction: try toSetupInstruction(),
            parameters: instruction.payload?.parameters ?? .object([:]),
            setupId: paymentMethodSetupId,
            nextPoll: instruction.nextPoll ?? .suspend,
            pollDelayMilliseconds: instruction.pollDelayMilliseconds ?? defaultPollDelayMilliseconds,
            fingerprint: fingerprint
        )
    }

    func toSetupInstruction() throws -> SetupInstruction {
        switch instruction.type {
        case .wait:
            return .wait
        case .execute:
            guard let schema = instruction.payload?.schema else { throw SetupStateError.missingScreen }
            return .execute(screen: schema)
        case .setupComplete:
            guard let token = instruction.payload?.paymentInstrumentToken?.token else { throw SetupStateError.missingToken }
            return .setupComplete(token: token)
        }
    }
}

private struct PendingClientSessionResponse: Decodable {
    let clientInstruction: ClientInstructionDataResponse?
    let currentAttempt: CurrentAttemptDataResponse?
}

private enum ConflictRecoveryError: Error {
    case paymentStillPending
    case noInstruction
}

private enum SetupStateError: Error {
    case missingScreen
    case missingParameters
    case missingToken
}

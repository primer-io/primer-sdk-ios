//
//  BackendDrivenCheckoutFlow.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import CryptoKit
import Foundation
@_spi(PrimerInternal) import PrimerBDCCore
@_spi(PrimerInternal) import PrimerBDCEngine
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerStepResolver

@MainActor
final class BackendDrivenCheckoutFlow {

    typealias OrchestratorFactory = (SDKContext) async throws -> BackendDrivenCheckoutOrchestrator
    typealias InstructionProviderFactory = (PrimerPaymentMethod) -> ClientInstructionProvider

    enum Outcome {
        case paid(PaymentInfo?)
        case failed(PrimerErrorProtocol)
    }

    private struct Session {
        let orchestrator: BackendDrivenCheckoutOrchestrator
        let instructionProvider: ClientInstructionProvider
        let pciUrl: String?
        let coreUrl: String?
    }

    struct Host {
        let willCreatePayment: @MainActor () async throws -> Void
        let presentUI: @MainActor () async -> Bool
        let dismissUI: @MainActor () async -> Void
        var onURLOpened: (() -> Void)?
    }

    /// Set when the checkout, not the shopper, dropped the merchant's decision, so this run logs neither an end nor a failure.
    var isDroppedByCheckout = false

    private let config: PrimerPaymentMethod
    private let makeOrchestrator: OrchestratorFactory
    private let makeInstructionProvider: InstructionProviderFactory
    private let tokenizationService: TokenizationServiceProtocol
    private let remoteLog: BDCRemoteLog
    private var orchestrator: BackendDrivenCheckoutOrchestrator?
    private var presenter: SDUIPresentingResolver?
    private var flowStarted = false
    private var flowEnded = false
    private var isLeaving = false
    private(set) var hasRequestedPayment = false
    private var runStartedAt = ProcessInfo.processInfo.systemUptime
    private var firstScreenAt: TimeInterval?
    private var setupId: String?
    private var paymentId: String?

    private var summary: BDCFlowSummary {
        BDCFlowSummary(
            durationMilliseconds: millisecondsSinceStart(at: ProcessInfo.processInfo.systemUptime),
            timeToFirstScreenMilliseconds: firstScreenAt.map(millisecondsSinceStart),
            setupId: setupId,
            paymentId: paymentId
        )
    }

    nonisolated init(
        config: PrimerPaymentMethod,
        makeOrchestrator: @escaping OrchestratorFactory = BackendDrivenCheckoutOrchestrator.init,
        makeInstructionProvider: @escaping InstructionProviderFactory = { NetworkClientInstructionProvider(paymentMethod: $0) },
        tokenizationService: TokenizationServiceProtocol = TokenizationService(),
        remoteLog: BDCRemoteLog = BDCRemoteLog()
    ) {
        self.config = config
        self.makeOrchestrator = makeOrchestrator
        self.makeInstructionProvider = makeInstructionProvider
        self.tokenizationService = tokenizationService
        self.remoteLog = remoteLog
    }

    func applyEvent(_ event: CodableValue) async throws {
        try await orchestrator?.applyEvent(event)
    }

    /// From the pay request on, so a close does not stop the payment. A finished setup screen holds the shopper too,
    /// but before the merchant answers a close still ends the flow.
    var holdsShopper: Bool { hasRequestedPayment && orchestrator?.holdsShopper == true }

    func leave() async -> Bool {
        guard !isLeaving else { return false }
        isLeaving = true
        defer { isLeaving = false }
        guard let orchestrator else { return true }
        return await orchestrator.leave()
    }

    func run(vaultedPaymentMethodId: String? = nil, host: Host) async -> Outcome {
        runStartedAt = ProcessInfo.processInfo.systemUptime
        do {
            let session = try await start(host: host)
            let result = try await pay(vaultedPaymentMethodId: vaultedPaymentMethodId, in: session, host: host)
            await host.dismissUI()
            return await outcome(of: result)
        } catch {
            await host.dismissUI()
            return .failed(await fail(error))
        }
    }

    private func start(host: Host) async throws -> Session {
        let context = SDKContext.generate(payment: SDKPayment(paymentMethodType: config.type))
        let orchestrator = try await makeOrchestrator(context)
        self.orchestrator = orchestrator
        orchestrator.onURLOpened = host.onURLOpened
        orchestrator.onFlowFinished = { [weak self] in await self?.hideUI(host: host) }
        orchestrator.onUIRendered = { [weak self] in self?.noteScreenRendered() }
        orchestrator.onSetupStarted = { [weak self] in self?.setupId = $0 }
        await logStarted()
        presenter = SDUIPresentingResolver(present: host.presentUI)
        let session = BackendDrivenSession()
        PrimerStepResolverRegistry.shared.register(HTTPRequestResolver(session: session), for: .httpRequest)
        return Session(
            orchestrator: orchestrator,
            instructionProvider: makeInstructionProvider(config),
            pciUrl: session.configuration?.pciUrl,
            coreUrl: session.configuration?.coreUrl
        )
    }

    private func pay(vaultedPaymentMethodId: String?, in session: Session, host: Host) async throws -> CheckoutResult {
        if let vaultedPaymentMethodId {
            let token = try await exchange(vaultedPaymentMethodId)
            return try await pay(withToken: token, in: session, host: host)
        }
        if config.entry.requiresSetup {
            let token = try await runSetup(in: session, host: host)
            return try await pay(withToken: token, in: session, host: host)
        }
        try await host.willCreatePayment()
        hasRequestedPayment = true
        return try await session.orchestrator.run(
            pciUrl: session.pciUrl,
            coreUrl: session.coreUrl,
            instructionProvider: session.instructionProvider
        )
    }

    private func exchange(_ vaultedPaymentMethodId: String) async throws -> String {
        let tokenData = try await tokenizationService.exchangePaymentMethodToken(
            vaultedPaymentMethodId,
            vaultedPaymentMethodAdditionalData: nil
        )
        guard let token = tokenData.token else {
            throw PrimerError.invalidValue(key: "paymentMethodTokenData.token")
        }
        return token
    }

    private func runSetup(in session: Session, host: Host) async throws -> String {
        // A checkout closed while the engine loaded shows no setup screen, so nothing would end the wait for it.
        try Task.checkCancellation()
        _ = await host.presentUI()
        let token = try await session.orchestrator.runSetup(
            pciUrl: session.pciUrl,
            coreUrl: session.coreUrl,
            instructionProvider: session.instructionProvider
        )
        await hideUI(host: host)
        return token
    }

    private func hideUI(host: Host) async {
        await host.dismissUI()
        presenter = SDUIPresentingResolver(present: host.presentUI)
    }

    private func pay(withToken token: String, in session: Session, host: Host) async throws -> CheckoutResult {
        try await host.willCreatePayment()
        hasRequestedPayment = true
        return try await session.orchestrator.pay(
            paymentInstrumentTokenId: token,
            pciUrl: session.pciUrl,
            coreUrl: session.coreUrl,
            instructionProvider: session.instructionProvider
        )
    }

    private func outcome(of result: CheckoutResult) async -> Outcome {
        switch result {
        case let .success(payment):
            paymentId = payment?.id
            await logEnded(outcome: BDCRemoteLog.Outcome.success)
            return .paid(payment)
        case let .failure(payment):
            paymentId = payment?.id
            return .failed(await fail(paymentFailure(payment)))
        }
    }

    private func paymentFailure(_ payment: PaymentInfo?) -> PrimerError {
        guard let payment, let paymentId = payment.id else {
            return PrimerError.unknown(message: "Payment or paymentId was nil")
        }
        return PrimerError.paymentFailed(
            paymentMethodType: config.type,
            paymentId: paymentId,
            orderId: payment.orderId,
            status: payment.status,
            diagnosticsId: .uuid
        )
    }

    private func fail(_ error: Swift.Error) async -> PrimerErrorProtocol {
        if error is BackendDrivenCheckoutCancellation || error is CancellationError {
            return await fail(PrimerError.cancelled(paymentMethodType: config.type))
        }
        if let ended = error as? SetupEnded {
            return await fail(PrimerError.paymentMethodSetupEnded(paymentMethodType: config.type, reason: ended.reason.rawValue))
        }
        let primerError: PrimerErrorProtocol = (error as? PrimerErrorProtocol) ?? PrimerError.unknown(
            message: error.localizedDescription,
            diagnosticsId: error.diagnosticId
        )
        let cancelled: Bool = if case .cancelled = error as? PrimerError { true } else { false }
        if cancelled, isDroppedByCheckout { return primerError }
        await logEnded(outcome: cancelled ? BDCRemoteLog.Outcome.cancelled : BDCRemoteLog.Outcome.error, error: primerError)
        Analytics.Service.fire(event: .message(
            message: "BDC Failed: \(error)",
            messageType: .error,
            severity: .error,
            diagnosticsId: primerError.diagnosticsId,
            context: ["paymentMethodType": config.type, "errorId": primerError.errorId]
        ))
        return primerError
    }

    private func noteScreenRendered() {
        guard firstScreenAt == nil else { return }
        firstScreenAt = ProcessInfo.processInfo.systemUptime
    }

    private func millisecondsSinceStart(at time: TimeInterval) -> Int {
        Int(((time - runStartedAt) * 1000).rounded())
    }

    private func logStarted() async {
        flowStarted = true
        let fingerprints = ManifestValidator.trustedPublicKeys.compactMap(\.fingerprint)
        let event = Analytics.Event.message(
            message: "BDC flow started.",
            messageType: .backendDrivenCheckoutStarted,
            severity: .info,
            context: [
                "paymentMethodType": config.type,
                "entry": config.entry.rawValue,
                "trustedKeyFingerprints": fingerprints
            ]
        )
        Analytics.Service.fire(event: event)
        await remoteLog.flowStarted(config, trustedKeyFingerprints: fingerprints)
    }

    private func logEnded(outcome: String, error: PrimerErrorProtocol? = nil) async {
        guard flowStarted, !flowEnded else { return }
        flowEnded = true
        await remoteLog.flowEnded(config, outcome: outcome, error: error, summary: summary)
        var context: [String: Any] = ["paymentMethodType": config.type, "entry": config.entry.rawValue, "outcome": outcome]
        if let error { context["errorId"] = error.errorId }
        let event = Analytics.Event.message(
            message: "BDC flow ended: \(outcome).",
            messageType: .backendDrivenCheckoutEnded,
            severity: outcome == "error" ? .error : .info,
            diagnosticsId: error?.diagnosticsId,
            context: context
        )
        Analytics.Service.fire(event: event)
    }
}

private extension Error {
    var diagnosticId: String { (self as? StateProcessorError)?.diagnosticsId ?? .uuid }
}

extension BackendDrivenCheckoutOrchestrator {
    convenience init(context: SDKContext) async throws {
        let provider = NetworkSignedManifestProvider(token: PrimerAPIConfigurationModule.decodedJWTToken)
        let engine: any BDCEngineProtocol
        do {
            engine = try await BDCEngineProvider.shared.engine(manifestProvider: provider)
        } catch {
            let message = "BDC engine failed to load: \(error)"
            Analytics.Service.fire(event: .message(message: message, messageType: .backendDrivenEngineLoadFailed, severity: .error))
            await BDCRemoteLog().engineLoadFailed(error)
            throw error
        }
        self.init(engine: engine, context: context)
    }
}

private extension String {
    var fingerprint: String? {
        guard let keyBytes = Data(base64Encoded: self) else { return nil }
        return SHA256.hash(data: keyBytes)
            .map { String(format: "%02x", $0) }
            .joined(separator: "")
    }
}

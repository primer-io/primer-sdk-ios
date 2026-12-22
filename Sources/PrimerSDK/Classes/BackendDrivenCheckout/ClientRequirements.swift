//
//  ClientRequirements.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerBDCCore
@_spi(PrimerInternal) import PrimerBDCEngine
@_spi(PrimerInternal) import PrimerBDCUI
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerStepResolver

enum ClientRequirements {
    private static var logger: PrimerLogger { PrimerLogging.shared.logger }
    private static let notBackendDriven =
        "It will not run backend-driven in this checkout; its native implementation is used where the SDK has one."

    @MainActor
    static func checkConfiguration() async {
        let methods = PrimerAPIConfiguration.paymentMethodConfigs
        methods?.forEach { $0.runsNatively = false }
        guard let methods, methods.contains(where: \.isBackendDriven) else { return }

        await PrimerUIComponentRegistry.shared.declarePrimitives()
        #if canImport(PrimerKlarnaSDK)
        await KlarnaWidgetComponent.register()
        #endif

        var failure: Error?
        let verdicts: ClientRequirementsVerdicts

        do {
            verdicts = try await check(methods.filter(\.isBackendDriven))
        } catch {
            failure = error
            verdicts = [:]
        }

        for method in methods where method.isBackendDriven {
            let verdict = method.id.flatMap { verdicts[$0] }
            if let failure {
                logger.warn(message: "\(method.type) could not be checked against this SDK's capabilities. \(notBackendDriven) \(failure)")
            } else if let verdict {
                guard !verdict.satisfied else { continue }
                await reportUnmet(verdict.unmet, for: method)
            } else {
                logger.warn(message: "\(method.type) is not in the checked configuration. \(notBackendDriven)")
            }
        }

        let available = fallingBackToNative(methods, verdicts: verdicts)
        let native = available.filter(\.runsNatively).map(\.type)
        let hidden = methods.filter { method in !available.contains { $0 === method } }.map(\.type)
        logger.info(message: "Client requirements checked, running natively: \(native), hidden: \(hidden)")
        PrimerAPIConfigurationModule.apiConfiguration?.paymentMethods = available
    }

    static func fallingBackToNative(
        _ methods: [PrimerPaymentMethod],
        verdicts: ClientRequirementsVerdicts
    ) -> [PrimerPaymentMethod] {
        let unmet = methods.filter { method in
            method.isBackendDriven && method.id.flatMap { verdicts[$0]?.satisfied } != true
        }
        unmet.forEach { $0.runsNatively = true }
        return methods.filter { !$0.runsNatively || $0.implementationType != .backendDriven }
    }

    @MainActor
    static func check(_ methods: [PrimerPaymentMethod]) async throws -> ClientRequirementsVerdicts {
        logger.info(message: "Client requirements: waiting for the state processor to load")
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
        let requirements = buildRequirements(from: methods)
        let client = await BDCClient(capabilities: .current(), context: .generate())
        logger.info(message: "Client requirements: asking the state processor about \(methods.map(\.type))")
        let probes = try await engine.probesToRun(items: requirements, client: client)
        logger.info(message: "Client requirements: running probes \(probes.map(\.probe))")
        let results = await runProbes(probes)
        return try await engine.checkClientRequirements(items: requirements, client: client, results: results)
    }

    static func runProbes(_ requests: [ProbeRequest], registry: PrimerProbeRegistry = .shared) async -> [String: ProbeResult] {
        await withTaskGroup(of: (key: String, result: ProbeResult).self) { group in
            for request in requests {
                group.addTask {
                    let result = await registry.run(request.probe, params: request.params)
                    return (request.key, result)
                }
            }

            var results: [String: ProbeResult] = [:]
            for await (key, result) in group {
                results[key] = result
            }
            return results
        }
    }

    private static func reportUnmet(_ unmet: [UnmetClientRequirement], for method: PrimerPaymentMethod) async {
        let data = try? unmet.data()
        let unmetJSON = data.flatMap { String(data: $0, encoding: .utf8) }
        guard let unmetJSON else { return }
        
        let message = "Client requirements not met for \(method.type)"
        logger.warn(message: "\(message): \(unmetJSON). \(notBackendDriven)")

        let context: [String: String] = ["paymentMethodType": method.type, "unmet": unmetJSON]
        let type: Analytics.Event.Property.MessageType = .backendDrivenClientRequirementsNotMet
        let event: Analytics.Event = .message(message: message, messageType: type, severity: .warning, context: context)
        
        Analytics.Service.fire(event: event)
        await BDCRemoteLog().requirementsNotMet(method, unmet: unmet)
    }

    private static func buildRequirements(from methods: [PrimerPaymentMethod]) -> [PaymentMethodRequirements] {
        methods.compactMap { method -> PaymentMethodRequirements? in
            guard let id = method.id else { return nil }
            return PaymentMethodRequirements(
                id: id,
                type: method.type,
                clientRequirements: method.clientRequirements
            )
        }
    }
}

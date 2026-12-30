//
//  PrimerStepOrchestrator.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerBDCEngine
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerStepResolver

@MainActor
protocol StepOrchestrating: AnyObject {
    var onURLOpen: (() -> Void)? { get set }
    var onFlowFinished: (@MainActor () async -> Void)? { get set }
    var onUIRendered: (() -> Void)? { get set }
    var holdsShopper: Bool { get }
    func start(rawSchema: String, initialState: CodableValue) async throws
    func applyEvent(_ value: CodableValue) async throws
    func leave() async -> Bool
    func holdShopper()
    func waitToPoll(milliseconds: Int) async throws
}

@MainActor
final class PrimerStepOrchestrator: StepOrchestrating {

    var onURLOpen: (() -> Void)? {
        didSet { harness.onURLOpen = onURLOpen }
    }

    var onFlowFinished: (@MainActor () async -> Void)?
    var onUIRendered: (() -> Void)?

    private let logger = Logger()
    private let engine: any BDCEngineProtocol
    private let context: SDKContext
    private let registry: PrimerStepResolverRegistry
    private var rawSchema: String!
    private let harness = SFSafariViewControllerHarness()
    private var state: CodableState = [:]
    private let pollWaker = SetupPollWaker()
    private var runningActions = 0
    private(set) var holdsShopper = false

    init(
        engine: any BDCEngineProtocol,
        context: SDKContext,
        registry: PrimerStepResolverRegistry = .shared
    ) {
        self.engine = engine
        self.context = context
        self.registry = registry
    }

    func start(rawSchema: String, initialState: CodableValue) async throws {
        self.rawSchema = rawSchema
        registry.register(harness, for: .urlOpen)
        do {
            let result = try await engine.startFlow(schema: rawSchema, context: context, state: initialState)
            try await decodeStep(result, rawSchema: rawSchema)
        } catch is CancellationError {
            throw CancellationError()
        } catch is BackendDrivenCheckoutCancellation {
            throw BackendDrivenCheckoutCancellation()
        } catch {
            throw PrimerStepOrchestratorError.startFailed(error: error)
        }
    }

    private func decodeStep(_ result: AnyDict, rawSchema: String) async throws {
        let step: FlowStep
        do {
            step = try JSONDecoder().decode(FlowStep.self, from: try result.data())
        } catch {
            throw PrimerStepOrchestratorError.decodeResultFailed(error: error)
        }
        try await handleStep(step, rawSchema: rawSchema)
    }

    private func handleStep(_ step: FlowStep, rawSchema: String) async throws {
        if case let .failed(message) = step.reply { logger.error("Event handler failed: \(message)") }

        switch step {
        case let .runAction(newState, layers, action, _):
            state = newState
            try await render(layers)
            try await handleAction(action, rawSchema: rawSchema)
        case let .awaitInput(newState, layers, _):
            state = newState
            try await render(layers)
            if layers.isEmpty {
                logger.info("Step settled without an action or terminal — waiting on the instruction loop.")
            } else {
                holdsShopper = false
            }
        case let .finished(outcome, _):
            if outcome == .success {
                holdsShopper = true
                await onFlowFinished?()
            }
            try handleOutcome(outcome)
        case let .failed(error, _):
            throw error
        }
    }

    private func render(_ layers: [RenderLayer]) async throws {
        guard let layer = layers.last else { return }
        let result = try await registry.resolve("ui.render", data: layer.processedUI)
        guard result.outcome == .success else {
            return logger.error("Error: \(layer.stepId): \(result.outcome.rawValue)")
        }
        onUIRendered?()
    }

    func applyEvent(_ value: CodableValue) async throws {
        // A screen from an earlier flow can still send an event before this flow has its schema.
        guard let rawSchema else { return }
        let result = try await engine.handleEvent(value, context: context, schema: rawSchema, state: state)
        try await decodeStep(result, rawSchema: rawSchema)
    }

    func holdShopper() {
        holdsShopper = true
    }

    func leave() async -> Bool {
        guard runningActions == 0, !holdsShopper else { return false }
        if rawSchema != nil {
            try? await applyEvent(.object(["type": .string("globalCancel")]))
        }
        return true
    }

    func waitToPoll(milliseconds: Int) async throws {
        try await pollWaker.wait(milliseconds: milliseconds)
    }

    private func handleAction(_ action: WorkflowStep, rawSchema: String) async throws {
        runningActions += 1
        defer { runningActions -= 1 }
        try await sleep(forMilliseconds: action.delayMs)
        let resolution = try await registry.resolve(action.type, data: action.params)
        if action.type == StepCapability.httpRequest.rawValue { pollWaker.wake() }
        try await applyResult(resolution, actionId: action.id, rawSchema: rawSchema)
    }

    private func sleep(forMilliseconds delayMs: Double?) async throws {
        guard let delayMs, delayMs.isFinite, delayMs > 0 else { return }
        let nanoseconds = delayMs * 1_000_000
        guard nanoseconds < Double(UInt64.max) else { return }
        try await Task.sleep(nanoseconds: UInt64(nanoseconds))
    }

    private func handleOutcome(_ outcome: TerminalOutcome) throws {
        let error: Error? = switch outcome {
        case .cancelled: BackendDrivenCheckoutCancellation()
        case .error: PrimerStepOrchestratorError.checkoutTerminalError
        case .unsupported: PrimerStepOrchestratorError.receivedUnexpectedTerminalOutcome(outcome: outcome)
        case .success: nil
        }
        guard let error else { return pollWaker.wake() }
        pollWaker.fail(error)
        throw error
    }

    private func applyResult(_ resolution: StepResolutionResult, actionId: String, rawSchema: String) async throws {
        do {
            let data = try resolution.data?.data()
            let result = try await engine.handleActionResult(
                schema: rawSchema,
                context: context,
                actionId: actionId,
                state: state,
                outcome: resolution.outcome.rawValue,
                data: data
            )
            try await decodeStep(result, rawSchema: rawSchema)
        } catch is CancellationError {
            throw CancellationError()
        } catch is BackendDrivenCheckoutCancellation {
            throw BackendDrivenCheckoutCancellation()
        } catch {
            throw PrimerStepOrchestratorError.applyWorkflowStepResponseFailed(error: error)
        }
    }
}

private enum PrimerStepOrchestratorError: LocalizedError {
    case startFailed(error: Error)
    case decodeResultFailed(error: Error)
    case applyWorkflowStepResponseFailed(error: Error)
    case receivedUnexpectedTerminalOutcome(outcome: TerminalOutcome)
    case checkoutTerminalError
    case missingActionAndOutcome

    var errorDescription: String? {
        switch self {
        case let .startFailed(error): "Start failed: \(error.localizedDescription)"
        case let .decodeResultFailed(error): "Decode result failed: \(error.localizedDescription)"
        case let .applyWorkflowStepResponseFailed(error): "Apply workflow step response failed: \(error.localizedDescription)"
        case let .receivedUnexpectedTerminalOutcome(outcome): "Received unexpected terminal outcome: \(outcome)"
        case .checkoutTerminalError: "Checkout ended with an error outcome."
        case .missingActionAndOutcome: "Processing result has no action nor outcome."
        }
    }
}

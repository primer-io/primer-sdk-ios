//
//  BackendDrivenCheckoutOrchestrator.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerBDCEngine
@_spi(PrimerInternal) import PrimerFoundation

@MainActor @_spi(PrimerInternal)
public final class BackendDrivenCheckoutOrchestrator {

    private static let suspendedPollFloorMilliseconds = 30000
    private static let maxDeadlineRestarts = 2

    public var onSetupStarted: ((String) -> Void)?

    public var onURLOpened: (() -> Void)? {
        get { stepOrchestrator.onURLOpen }
        set { stepOrchestrator.onURLOpen = newValue }
    }

    public var onFlowFinished: (@MainActor () async -> Void)? {
        get { stepOrchestrator.onFlowFinished }
        set { stepOrchestrator.onFlowFinished = newValue }
    }

    public var onUIRendered: (() -> Void)? {
        get { stepOrchestrator.onUIRendered }
        set { stepOrchestrator.onUIRendered = newValue }
    }

    private let stepOrchestrator: any StepOrchestrating

    public init(engine: any BDCEngineProtocol, context: SDKContext) {
        stepOrchestrator = PrimerStepOrchestrator(engine: engine, context: context)
    }

    init(stepOrchestrator: any StepOrchestrating) {
        self.stepOrchestrator = stepOrchestrator
    }
    
    public func applyEvent(_ value: CodableValue) async throws {
        try await stepOrchestrator.applyEvent(value)
    }

    public func leave() async -> Bool {
        await stepOrchestrator.leave()
    }

    /// Whether the flow keeps the shopper: from the pay request until a screen waits for input, and after a successful finish.
    public var holdsShopper: Bool { stepOrchestrator.holdsShopper }

    public func run(
        pciUrl: String?,
        coreUrl: String?,
        instructionProvider: ClientInstructionProvider
    ) async throws -> CheckoutResult {
        stepOrchestrator.holdShopper()
        let instruction = try await abandoningOnCancel { try await instructionProvider.fetchPayInstruction() }
        return try await follow(instruction, pciUrl: pciUrl, coreUrl: coreUrl, instructionProvider: instructionProvider)
    }

    public func pay(
        paymentInstrumentTokenId: String,
        pciUrl: String?,
        coreUrl: String?,
        instructionProvider: ClientInstructionProvider
    ) async throws -> CheckoutResult {
        stepOrchestrator.holdShopper()
        let instruction = try await abandoningOnCancel {
            try await instructionProvider.fetchPayInstruction(paymentInstrumentTokenId: paymentInstrumentTokenId)
        }
        return try await follow(instruction, pciUrl: pciUrl, coreUrl: coreUrl, instructionProvider: instructionProvider)
    }

    private func follow(
        _ firstInstruction: ClientInstruction,
        pciUrl: String?,
        coreUrl: String?,
        instructionProvider: ClientInstructionProvider
    ) async throws -> CheckoutResult {
        var instruction = firstInstruction
        while true {
            try Task.checkCancellation()
            switch instruction {
            case let .wait(delay):
                try await Task.sleep(nanoseconds: UInt64(max(0, delay)) * 1_000_000)
                instruction = try await abandoningOnCancel { try await instructionProvider.fetchNextInstruction() }
            case let .execute(delay, schema, parameters, currentAttempt):
                try await Task.sleep(nanoseconds: UInt64(max(0, delay)) * 1_000_000)
                let sdk = SDKUrls(pciUrl: pciUrl, coreUrl: coreUrl)
                let object = InitialState(params: parameters, sdk: sdk, currentAttempt: currentAttempt)
                let initialState = try object.casted(to: CodableValue.self)
                try await stepOrchestrator.start(rawSchema: schema.jsonString, initialState: initialState)
                instruction = try await abandoningOnCancel { try await instructionProvider.fetchNextInstruction() }
            case let .end(outcome, payment):
                return try resolveOutcome(outcome, payment: payment)
            }
        }
    }

    @discardableResult
    public func runSetup(
        pciUrl: String?,
        coreUrl: String?,
        instructionProvider: ClientInstructionProvider
    ) async throws -> String {
        var restarts = 0
        while true {
            do {
                return try await runSetupOnce(pciUrl: pciUrl, coreUrl: coreUrl, instructionProvider: instructionProvider)
            } catch let ended as SetupEnded where ended.reason.startsAgain && restarts < Self.maxDeadlineRestarts {
                restarts += 1
            }
        }
    }

    private func runSetupOnce(
        pciUrl: String?,
        coreUrl: String?,
        instructionProvider: ClientInstructionProvider
    ) async throws -> String {
        let flow = try await abandoningOnCancel { try await instructionProvider.fetchSetupFlow() }
        onSetupStarted?(flow.setupId)
        let sdk = SDKUrls(pciUrl: pciUrl, coreUrl: coreUrl)

        var screen: CodableValue?
        var fingerprint = flow.fingerprint
        var parameters = flow.parameters
        var state = SetupState(instruction: flow.instruction, nextPoll: flow.nextPoll, pollDelayMilliseconds: flow.pollDelayMilliseconds)
        while true {
            switch state.instruction {
            case .wait: break
            case let .setupComplete(token): return token
            case let .execute(next):
                let nextParameters = state.parameters ?? parameters
                if next != screen || nextParameters != parameters {
                    let object = InitialState(params: nextParameters, sdk: sdk, currentAttempt: nil)
                    try await stepOrchestrator.start(rawSchema: next.jsonString, initialState: try object.casted(to: CodableValue.self))
                    screen = next
                    parameters = nextParameters
                }
            case let .ended(reason):
                throw SetupEnded(reason: reason)
            }
            try Task.checkCancellation()
            try await stepOrchestrator.waitToPoll(milliseconds: pollWait(state.nextPoll, delay: state.pollDelayMilliseconds))
            let sentFingerprint = fingerprint
            state = try await abandoningOnCancel {
                try await instructionProvider.fetchSetupState(setupId: flow.setupId, fingerprint: sentFingerprint)
            }
            fingerprint = state.fingerprint ?? fingerprint
        }
    }

    private func pollWait(_ nextPoll: NextPoll, delay: Int) -> Int {
        nextPoll == .suspend ? Self.suspendedPollFloorMilliseconds : delay
    }

    private func resolveOutcome(_ outcome: CheckoutOutcome?, payment: PaymentInfo?) throws -> CheckoutResult {
        switch outcome {
        case .complete: .success(payment: payment)
        case .failure: .failure(payment: payment)
        case .none: throw Error.missingCheckoutOutcome
        case .determineFromPaymentStatus: throw Error.unexpectedOutcome
        }
    }
}

private extension BackendDrivenCheckoutOrchestrator {
    func abandoningOnCancel<Value>(_ operation: @escaping @MainActor () async throws -> Value) async throws -> Value {
        let result = AsyncThrowingStream<Value, Swift.Error> { continuation in
            Task { @MainActor in
                do {
                    continuation.yield(try await operation())
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
        for try await value in result { return value }
        throw CancellationError()
    }
}

private extension BackendDrivenCheckoutOrchestrator {
    enum Error: Swift.Error {
        case missingCheckoutOutcome
        case unexpectedOutcome
    }
}

private struct InitialState: Encodable {
    let params: CodableValue
    let sdk: SDKUrls
    let currentAttempt: CurrentAttemptDataResponse?

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        if case let .object(entries) = params {
            for (key, value) in entries { try container.encode(value, forKey: Key(key)) }
        }
        try container.encode(sdk, forKey: Key("sdk"))
        try container.encodeIfPresent(currentAttempt, forKey: Key("currentAttempt"))
    }

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(_ stringValue: String) { self.stringValue = stringValue }
        init?(stringValue: String) { self.init(stringValue) }
        init?(intValue: Int) { nil }
    }
}

private struct SDKUrls: Encodable {
    let pciUrl: String?
    let coreUrl: String?
}

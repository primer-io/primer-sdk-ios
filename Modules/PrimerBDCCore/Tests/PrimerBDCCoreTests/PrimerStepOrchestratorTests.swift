//
//  PrimerStepOrchestratorTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable @_spi(PrimerInternal) import PrimerBDCCore
import PrimerBDCEngine
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerStepResolver
import XCTest

@MainActor
final class PrimerStepOrchestratorTests: XCTestCase {

    func testTerminalSuccess() async throws {
        try await startWith(terminal: "success")
    }
    
    func testASuccessfulFlowReportsItFinished() async throws {
        let sut = makeSUT(startResult: terminal("success"))
        var finished = 0
        sut.onFlowFinished = { finished += 1 }

        try await sut.start(rawSchema: "{}", initialState: .object([:]))

        XCTAssertEqual(finished, 1)
    }

    func testAFailedFlowDoesNotReportItFinished() async {
        let sut = makeSUT(startResult: terminal("error"))
        var finished = 0
        sut.onFlowFinished = { finished += 1 }

        try? await sut.start(rawSchema: "{}", initialState: .object([:]))

        XCTAssertEqual(finished, 0)
    }

    func testTerminalCancelledThrowsCancellation() async {
        let sut = makeSUT(startResult: terminal("cancelled"))

        do {
            try await sut.start(rawSchema: "{}", initialState: .object([:]))
            XCTFail("Expected BackendDrivenCheckoutCancellation")
        } catch is BackendDrivenCheckoutCancellation {
            // Expected.
        } catch {
            XCTFail("Expected BackendDrivenCheckoutCancellation, got \(error)")
        }
    }

    func testTerminalErrorThrows() async {
        await assertStartThrows(terminal: "error")
    }

    func testTerminalUnsupportedThrows() async {
        await assertStartThrows(terminal: "unsupported")
    }

    func testLogActionDispatches() async throws {
        try await assertActionDispatches(actionType: "platform.log")
    }

    func testHttpActionDispatches() async throws {
        try await assertActionDispatches(actionType: "http.request")
    }

    func testRendersTheTopLayerOfTheRenderStack() async throws {
        let engine = MockBDCEngine()
        let resolver = MockStepResolver()
        let registry = PrimerStepResolverRegistry()
        registry.register(resolver, for: "ui.render")
        engine.startResult = [
            "kind": "awaitInput",
            "state": [:],
            "layers": [
                ["stepId": "base", "processedUI": ["type": "Text"]],
                ["stepId": "top", "processedUI": ["type": "Column"]],
            ]
        ]

        let sut = PrimerStepOrchestrator(engine: engine, context: stubContext, registry: registry)
        try await sut.start(rawSchema: "{}", initialState: .object([:]))

        XCTAssertEqual(resolver.resolvedData, [.object(["type": .string("Column")])])
    }

    func testADrawnScreenIsReported() async throws {
        let engine = MockBDCEngine()
        let registry = PrimerStepResolverRegistry()
        registry.register(MockStepResolver(), for: "ui.render")
        engine.startResult = [
            "kind": "awaitInput",
            "state": [:],
            "layers": [["stepId": "top", "processedUI": ["type": "Text"]]]
        ]
        let sut = PrimerStepOrchestrator(engine: engine, context: stubContext, registry: registry)
        var rendered = 0
        sut.onUIRendered = { rendered += 1 }

        try await sut.start(rawSchema: "{}", initialState: .object([:]))

        XCTAssertEqual(rendered, 1)
    }

    func testAScreenWithoutARendererIsNotReported() async throws {
        let engine = MockBDCEngine()
        engine.startResult = [
            "kind": "awaitInput",
            "state": [:],
            "layers": [["stepId": "top", "processedUI": ["type": "Text"]]]
        ]
        let sut = PrimerStepOrchestrator(engine: engine, context: stubContext, registry: PrimerStepResolverRegistry())
        var rendered = 0
        sut.onUIRendered = { rendered += 1 }

        try await sut.start(rawSchema: "{}", initialState: .object([:]))

        XCTAssertEqual(rendered, 0)
    }

    func testRenderStackWithoutARendererDoesNotFailTheStep() async throws {
        let engine = MockBDCEngine()
        engine.startResult = [
            "kind": "awaitInput",
            "state": [:],
            "layers": [["stepId": "top", "processedUI": ["type": "Text"]]]
        ]

        let sut = PrimerStepOrchestrator(engine: engine, context: stubContext, registry: PrimerStepResolverRegistry())
        try await sut.start(rawSchema: "{}", initialState: .object([:]))
    }

    func testLeavingAsksTheFlowToCancelWhenNoStepIsRunning() async throws {
        let engine = MockBDCEngine()
        engine.startResult = ["kind": "awaitInput", "state": [:]]
        let sut = PrimerStepOrchestrator(engine: engine, context: stubContext, registry: PrimerStepResolverRegistry())
        try await sut.start(rawSchema: "{}", initialState: .object([:]))

        let left = await sut.leave()

        XCTAssertTrue(left)
        XCTAssertEqual(engine.handledEvents, [.object(["type": .string("globalCancel")])])
    }

    func testLeavingIsRefusedWhileAStepRuns() async throws {
        let engine = MockBDCEngine()
        let resolver = HeldStepResolver()
        let registry = PrimerStepResolverRegistry()
        registry.register(resolver, for: "http.request")
        engine.startResult = action(type: "http.request")
        engine.applyResultResult = terminal("success")
        let sut = PrimerStepOrchestrator(engine: engine, context: stubContext, registry: registry)

        let flow = Task { try await sut.start(rawSchema: "{}", initialState: .object([:])) }
        while !resolver.isHolding { await Task.yield() }
        let left = await sut.leave()
        resolver.release()
        try await flow.value

        XCTAssertFalse(left)
        XCTAssertEqual(engine.handledEvents, [])
    }

    func testLeavingIsRefusedWhileThePaymentIsCreated() async throws {
        let engine = MockBDCEngine()
        engine.startResult = ["kind": "awaitInput", "state": [:]]
        let sut = PrimerStepOrchestrator(engine: engine, context: stubContext, registry: PrimerStepResolverRegistry())
        try await sut.start(rawSchema: "{}", initialState: .object([:]))

        sut.holdShopper()
        let left = await sut.leave()

        XCTAssertFalse(left)
        XCTAssertEqual(engine.handledEvents, [])
    }

    func testLeavingIsRefusedOnceAFlowHasFinished() async throws {
        let sut = makeSUT(startResult: terminal("success"))
        try await sut.start(rawSchema: "{}", initialState: .object([:]))

        let left = await sut.leave()

        XCTAssertFalse(left)
    }

    func testAScreenThatWaitsForTheShopperLetsThemLeaveAgain() async throws {
        let engine = MockBDCEngine()
        engine.startResult = [
            "kind": "awaitInput",
            "state": [:],
            "layers": [["stepId": "top", "processedUI": ["type": "Text"]]]
        ]
        let sut = PrimerStepOrchestrator(engine: engine, context: stubContext, registry: PrimerStepResolverRegistry())

        sut.holdShopper()
        try await sut.start(rawSchema: "{}", initialState: .object([:]))
        let left = await sut.leave()

        XCTAssertTrue(left)
    }

    func testAStepThatShowsNothingKeepsHoldingTheShopper() async throws {
        let engine = MockBDCEngine()
        engine.startResult = ["kind": "awaitInput", "state": [:]]
        let sut = PrimerStepOrchestrator(engine: engine, context: stubContext, registry: PrimerStepResolverRegistry())

        sut.holdShopper()
        try await sut.start(rawSchema: "{}", initialState: .object([:]))
        let left = await sut.leave()

        XCTAssertFalse(left)
    }

    func testLeavingBeforeAFlowStartsSendsNoEvent() async {
        let engine = MockBDCEngine()
        let sut = PrimerStepOrchestrator(engine: engine, context: stubContext, registry: PrimerStepResolverRegistry())

        let left = await sut.leave()

        XCTAssertTrue(left)
        XCTAssertEqual(engine.handledEvents, [])
    }

    func testNoResolverSendsUnsupported() async throws {
        let engine = MockBDCEngine()
        engine.startResult = action(type: "http.request")
        engine.applyResultResult = terminal("success")

        let sut = PrimerStepOrchestrator(engine: engine, context: stubContext, registry: PrimerStepResolverRegistry())
        try await sut.start(rawSchema: "{}", initialState: .object([:]))

        XCTAssertEqual(engine.lastApplyOutcome, "unsupported")
    }

    func testUnknownStepTypeSendsUnsupported() async throws {
        let engine = MockBDCEngine()
        engine.startResult = action(type: "future.new.step")
        engine.applyResultResult = terminal("success")

        let sut = PrimerStepOrchestrator(engine: engine, context: stubContext, registry: PrimerStepResolverRegistry())
        try await sut.start(rawSchema: "{}", initialState: .object([:]))

        XCTAssertEqual(engine.lastApplyOutcome, "unsupported")
    }

    func testEngineStartErrorWrapped() async {
        let engine = MockBDCEngine()
        engine.startError = Error.failed
        let sut = PrimerStepOrchestrator(engine: engine, context: stubContext)
        await XCTAssertThrowsErrorAsync { try await sut.start(rawSchema: "{}", initialState: .object([:])) }
    }

    // MARK: - applyEvent

    // The merchant can keep an old screen's view alive, whose event then arrives before the next run has its schema.
    func testAnEventBeforeTheFlowStartedIsIgnored() async throws {
        let engine = MockBDCEngine()
        let sut = PrimerStepOrchestrator(engine: engine, context: stubContext)

        try await sut.applyEvent(.object(["type": .string("click")]))

        XCTAssertEqual(engine.handledEvents, [])
    }

    func testApplyEventThreadsStateBetweenCalls() async throws {
        let engine = MockBDCEngine()
        let sut = try await startedSUT(engine: engine)
        engine.applyEventResult = ["kind": "awaitInput", "state": ["order": "o-1"]]

        try await sut.applyEvent(.object([:]))
        try await sut.applyEvent(.object([:]))

        XCTAssertEqual(engine.lastEventState, #"{"order":"o-1"}"#)
    }

    func testApplyEventDispatchesReturnedAction() async throws {
        let engine = MockBDCEngine()
        let resolver = MockStepResolver()
        let registry = PrimerStepResolverRegistry()
        await registry.register(resolver, for: "http.request")

        let sut = try await startedSUT(engine: engine, registry: registry)
        engine.applyEventResult = action(type: "http.request")
        engine.applyResultResult = terminal("success")

        try await sut.applyEvent(.object([:]))

        XCTAssertEqual(resolver.resolveCallCount, 1)
        XCTAssertEqual(engine.applyResultCallCount, 1)
    }

    func testApplyEventSettlesWhenOutcomeUnmapped() async throws {
        let engine = MockBDCEngine()
        let sut = try await startedSUT(engine: engine)
        engine.applyEventResult = ["kind": "awaitInput", "state": [:]]

        try await sut.applyEvent(.object([:]))
    }

    func testAFailedStepThrowsTheEnginesError() async throws {
        let engine = MockBDCEngine()
        let sut = try await startedSUT(engine: engine)
        engine.applyEventResult = [
            "kind": "failed",
            "error": ["code": "STEP_NOT_FOUND", "message": "no step 'pay'", "diagnosticsId": "d-1"]
        ]

        do {
            try await sut.applyEvent(.object([:]))
            XCTFail("Expected the engine's error")
        } catch let error as StateProcessorError {
            XCTAssertEqual(error.code, "STEP_NOT_FOUND")
        } catch {
            XCTFail("Expected StateProcessorError, got \(error)")
        }
    }

    func testAFailedReplyDoesNotFailTheStep() async throws {
        let engine = MockBDCEngine()
        let sut = try await startedSUT(engine: engine)
        engine.applyEventResult = [
            "kind": "awaitInput",
            "state": ["order": "o-2"],
            "reply": ["kind": "failed", "error": ["message": "resolveWith could not be evaluated"]]
        ]

        try await sut.applyEvent(.object([:]))
        try await sut.applyEvent(.object([:]))

        XCTAssertEqual(engine.lastEventState, #"{"order":"o-2"}"#)
    }

    func testAnUnknownStepKindFails() async throws {
        let engine = MockBDCEngine()
        let sut = try await startedSUT(engine: engine)
        engine.applyEventResult = ["kind": "someday"]

        await XCTAssertThrowsErrorAsync { try await sut.applyEvent(.object([:])) }
    }

    func testApplyEventTerminalErrorThrows() async throws {
        let engine = MockBDCEngine()
        let sut = try await startedSUT(engine: engine)
        engine.applyEventResult = terminal("error")

        await XCTAssertThrowsErrorAsync { try await sut.applyEvent(.object([:])) }
    }

    func testDelayedActionDispatchesAfterDelay() async throws {
        let (sut, engine, resolver) = try await delayedActionSUT(delayMs: 20)
        let start = DispatchTime.now()

        try await sut.start(rawSchema: "{}", initialState: .object([:]))

        let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
        XCTAssertGreaterThanOrEqual(elapsedMs, 20)
        XCTAssertEqual(resolver.resolveCallCount, 1)
        XCTAssertEqual(engine.applyResultCallCount, 1)
    }

    func testInvalidDelaysAreIgnored() async throws {
        let invalidDelays: [Double] = [-1, 0, 1e30, Double(UInt64.max)]
        for delayMs in invalidDelays {
            let (sut, engine, resolver) = try await delayedActionSUT(delayMs: delayMs)

            try await sut.start(rawSchema: "{}", initialState: .object([:]))

            XCTAssertEqual(resolver.resolveCallCount, 1, "delayMs: \(delayMs)")
            XCTAssertEqual(engine.applyResultCallCount, 1, "delayMs: \(delayMs)")
        }
    }

    func testCancellingDuringDelayThrowsCancellationErrorWithoutResolving() async throws {
        let (sut, engine, resolver) = try await delayedActionSUT(delayMs: 60_000)

        let task = Task { try await sut.start(rawSchema: "{}", initialState: .object([:])) }
        try await Task.sleep(nanoseconds: 20_000_000)
        task.cancel()

        do {
            try await task.value
            XCTFail("Expected the delay to be cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError, "Expected CancellationError, got \(error)")
        }
        XCTAssertEqual(resolver.resolveCallCount, 0)
        XCTAssertEqual(engine.applyResultCallCount, 0)
    }
}

private extension PrimerStepOrchestratorTests {

    var stubContext: SDKContext {
        SDKContext(
            sdk: SDK(type: "IOS_NATIVE", version: "1.0", integrationType: "DROP_IN", paymentHandling: "AUTO"),
            device: SDKDevice(
                platform: "IOS",    
                type: nil,
                make: "Apple",
                model: "iPhone",
                modelIdentifier: nil,
                platformVersion: "17.0",
                uniqueDeviceIdentifier: "test",
                locale: "en"
            ),
            app: SDKApp(identifier: "com.test"),
            session: SDKSession(checkoutSessionId: nil, clientSessionId: nil, customerId: nil),
            payment: SDKPayment(paymentMethodType: "PAYMENT_CARD"),
            merchant: SDKMerchant(primerAccountId: nil),
            analytics: SDKAnalytics(url: nil)
        )
    }

    func terminal(_ outcome: String) -> [String: Any] {
        ["kind": "finished", "outcome": outcome]
    }

    func action(id: String = "a1", type: String, params: [String: Any] = [:], delayMs: Double? = nil) -> [String: Any] {
        var action: [String: Any] = ["id": id, "type": type, "params": params]
        action["delayMs"] = delayMs
        return [
            "kind": "runAction",
            "state": [:],
            "layers": [],
            "action": action
        ]
    }

    func delayedActionSUT(
        delayMs: Double
    ) async throws -> (PrimerStepOrchestrator, MockBDCEngine, MockStepResolver) {
        let engine = MockBDCEngine()
        let resolver = MockStepResolver()
        let registry = PrimerStepResolverRegistry()
        await registry.register(resolver, for: "http.request")

        engine.startResult = action(type: "http.request", delayMs: delayMs)
        engine.applyResultResult = terminal("success")

        let sut = PrimerStepOrchestrator(engine: engine, context: stubContext, registry: registry)
        return (sut, engine, resolver)
    }

    func startedSUT(
        engine: MockBDCEngine,
        rawSchema: String = "{}",
        registry: PrimerStepResolverRegistry = PrimerStepResolverRegistry()
    ) async throws -> PrimerStepOrchestrator {
        engine.startResult = terminal("success")
        let sut = PrimerStepOrchestrator(engine: engine, context: stubContext, registry: registry)
        try await sut.start(rawSchema: rawSchema, initialState: .object([:]))
        return sut
    }

    func makeSUT(startResult: [String: Any]) -> PrimerStepOrchestrator {
        let engine = MockBDCEngine()
        engine.startResult = startResult
        return PrimerStepOrchestrator(engine: engine, context: stubContext)
    }

    func startWith(terminal outcome: String) async throws {
        let sut = makeSUT(startResult: terminal(outcome))
        try await sut.start(rawSchema: "{}", initialState: .object([:]))
    }

    func assertStartThrows(terminal outcome: String, file: StaticString = #file, line: UInt = #line) async {
        let sut = makeSUT(startResult: terminal(outcome))
        await XCTAssertThrowsErrorAsync(file: file, line: line) {
            try await sut.start(rawSchema: "{}", initialState: .object([:]))
        }
    }

    func assertActionDispatches(
        actionType: String,
        file: StaticString = #file,
        line: UInt = #line
    ) async throws {
        let engine = MockBDCEngine()
        let resolver = MockStepResolver()

        let registry = PrimerStepResolverRegistry()
        registry.register(resolver, for: actionType)

        engine.startResult = action(type: actionType)
        engine.applyResultResult = terminal("success")

        let sut = PrimerStepOrchestrator(engine: engine, context: stubContext, registry: registry)
        try await sut.start(rawSchema: "{}", initialState: .object([:]))

        XCTAssertEqual(resolver.resolveCallCount, 1, file: file, line: line)
        XCTAssertEqual(engine.applyResultCallCount, 1, file: file, line: line)
    }
    
    func XCTAssertThrowsErrorAsync(
        file: StaticString = #file, line: UInt = #line,
        _ expression: () async throws -> some Any
    ) async {
        do {
            _ = try await expression()
            XCTFail("Expected error", file: file, line: line) } catch {
            
        }
    }
}

private extension PrimerStepOrchestratorTests {
    enum Error: Swift.Error {
        case failed
    }
}

@MainActor
private final class HeldStepResolver: StepResolver {
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var isHolding = false

    func resolve(_ data: CodableValue) async throws -> StepResolutionResult {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            isHolding = true
        }
        return StepResolutionResult(outcome: .success)
    }

    func release() {
        continuation?.resume()
        continuation = nil
    }
}

//
//  BackendDrivenCheckoutOrchestratorTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable @_spi(PrimerInternal) import PrimerBDCCore
@_spi(PrimerInternal) import PrimerFoundation
import XCTest

@MainActor
final class BackendDrivenCheckoutOrchestratorTests: XCTestCase {

    private let payment = PaymentInfo(id: "pay_1", orderId: "ord_1", status: "SUCCESS")
    private let failedPayment = PaymentInfo(id: "pay_1", orderId: "ord_1", status: "FAILED")

    func testCancellingDuringASlowSetupPollEndsTheSetupAtOnce() async {
        let stepOrchestrator = MockStepOrchestrator()
        stepOrchestrator.pollWakes = 1
        let provider = MockInstructionProvider([])
        provider.setupStateDelayNanoseconds = 30_000_000_000
        let sut = BackendDrivenCheckoutOrchestrator(stepOrchestrator: stepOrchestrator)

        let setup = Task { try await sut.runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider) }
        while provider.fetchCount < 2 { await Task.yield() }
        let cancelledAt = Date()
        setup.cancel()

        do {
            _ = try await setup.value
            XCTFail("Expected the setup to be cancelled")
        } catch is CancellationError {
            XCTAssertLessThan(Date().timeIntervalSince(cancelledAt), 1)
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }
    }

    func testEndCompleteReturnsSuccess() async throws {
        try await assertRun(
            [.end(outcome: .complete, payment: payment)],
            returns: .success(payment: payment)
        )
    }

    func testEndFailureReturnsFailure() async throws {
        try await assertRun(
            [.end(outcome: .failure, payment: failedPayment)],
            returns: .failure(payment: failedPayment)
        )
    }

    func testDetermineFromPaymentStatusSuccessIsUnexpectedOutcome() async throws {
        await assertRunThrows(
            [.end(outcome: .determineFromPaymentStatus, payment: payment)],
            mock: MockStepOrchestrator()
        )
    }

    func testDetermineFromPaymentStatusFailedIsUnexpectedOutcome() async throws {
        try await assertRunThrows(
            [.end(outcome: .determineFromPaymentStatus, payment: failedPayment)],
            mock: MockStepOrchestrator()
        )
    }

    func testNilOutcomeThrows() async {
        await assertRunThrows(
            [.end(outcome: nil, payment: nil)],
            mock: MockStepOrchestrator()
        )
    }

    func testDetermineNilPaymentThrows() async {
        await assertRunThrows(
            [.end(outcome: .determineFromPaymentStatus, payment: nil)],
            mock: MockStepOrchestrator()
        )
    }

    func testWaitThenEnd() async throws {
        try await assertRun(
            [.wait(delayMilliseconds: 0), .end(outcome: .complete, payment: nil)],
            returns: .success(payment: nil)
        )
    }

    func testExecuteThenEnd() async throws {
        let mock = MockStepOrchestrator()
        let result = try await run(
            mock: mock,
            instructions: [
                .execute(delayMilliseconds: 0, schema: .object([:]), parameters: .object([:]), currentAttempt: nil),
                .end(outcome: .complete, payment: nil),
            ]
        )

        XCTAssertEqual(result, .success(payment: nil))
        XCTAssertEqual(mock.startCallCount, 1)
    }

    func testExecutePassesParametersAtTheTopLevelOfTheInitialState() async throws {
        let mock = MockStepOrchestrator()
        let parameters: CodableValue = .object(["klarna": .object(["clientToken": .string("token")])])
        try await run(
            mock: mock,
            instructions: [
                .execute(delayMilliseconds: 0, schema: .object([:]), parameters: parameters, currentAttempt: nil),
                .end(outcome: .complete, payment: nil),
            ]
        )

        guard case let .object(state)? = mock.startedInitialStates.first else { return XCTFail("Expected an object") }
        XCTAssertEqual(state["klarna"], .object(["clientToken": .string("token")]))
        XCTAssertNotNil(state["sdk"])
        XCTAssertNil(state["params"])
    }

    func testSetupWaitsForTheShopperUnderSuspend() async {
        let provider = MockInstructionProvider([])
        let mock = MockStepOrchestrator()

        do {
            try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
                .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)
            XCTFail("Expected the setup to end when the shopper leaves")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }

        XCTAssertEqual(provider.fetchCount, 1)
        XCTAssertEqual(mock.pollWaits, [30000])
    }

    func testSetupWaitsAsEachAnswerSays() async throws {
        let provider = MockInstructionProvider([])
        provider.setupStates = [
            SetupState(instruction: .wait, nextPoll: .interval, pollDelayMilliseconds: 1000),
            SetupState(instruction: .setupComplete(token: "token"), nextPoll: .interval),
        ]
        let mock = MockStepOrchestrator()
        mock.pollWakes = 2

        let token = try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(token, "token")
        XCTAssertEqual(mock.pollWaits, [30000, 1000])
    }

    func testAStartedSetupReportsItsId() async throws {
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(instruction: .execute(screen: .object([:])), parameters: .object([:]), setupId: "setup-1", nextPoll: .interval, fingerprint: nil)
        provider.setupStates = [SetupState(instruction: .setupComplete(token: "token"), nextPoll: .interval)]
        let mock = MockStepOrchestrator()
        mock.pollWakes = 1
        let sut = BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
        var reported: [String] = []
        sut.onSetupStarted = { reported.append($0) }

        try await sut.runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(reported, ["setup-1"])
    }

    func testSetupPollsUnderIntervalUntilComplete() async throws {
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(instruction: .execute(screen: .object([:])), parameters: .object([:]), setupId: "setup-1", nextPoll: .interval, fingerprint: nil)
        provider.setupStates = [
            SetupState(instruction: .wait, nextPoll: .interval),
            SetupState(instruction: .setupComplete(token: "token"), nextPoll: .interval),
        ]
        let mock = MockStepOrchestrator()
        mock.pollWakes = 2

        try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(provider.fetchCount, 3)
        XCTAssertEqual(mock.startCallCount, 1)
    }

    func testSetupReturnsTheTokenWhenComplete() async throws {
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(instruction: .execute(screen: .object([:])), parameters: .object([:]), setupId: "setup-1", nextPoll: .interval, fingerprint: nil)
        provider.setupStates = [SetupState(instruction: .setupComplete(token: "token"), nextPoll: .interval)]
        let mock = MockStepOrchestrator()
        mock.pollWakes = 1

        let token = try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(token, "token")
    }

    func testEveryPollSendsTheFingerprintTheStartReturned() async throws {
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(
            instruction: .execute(screen: .object([:])),
            parameters: .object([:]),
            setupId: "setup-1",
            nextPoll: .interval,
            fingerprint: "fp-1"
        )
        provider.setupStates = [
            SetupState(instruction: .wait, nextPoll: .interval),
            SetupState(instruction: .setupComplete(token: "token"), nextPoll: .interval),
        ]
        let mock = MockStepOrchestrator()
        mock.pollWakes = 2

        try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(provider.polledFingerprints, ["fp-1", "fp-1"])
    }

    func testAPollThatReturnsANewScreenChangesTheFingerprintSent() async throws {
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(
            instruction: .execute(screen: .object(["id": .string("a")])),
            parameters: .object([:]),
            setupId: "setup-1",
            nextPoll: .interval,
            fingerprint: "fp-1"
        )
        provider.setupStates = [
            SetupState(instruction: .execute(screen: .object(["id": .string("b")])), nextPoll: .interval, fingerprint: "fp-2"),
            SetupState(instruction: .wait, nextPoll: .interval),
            SetupState(instruction: .setupComplete(token: "token"), nextPoll: .interval),
        ]
        let mock = MockStepOrchestrator()
        mock.pollWakes = 3

        try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(provider.polledFingerprints, ["fp-1", "fp-2", "fp-2"])
    }

    func testAStartThatWaitsSendsTheFingerprintOfTheFirstScreenAPollReturns() async throws {
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(instruction: .wait, parameters: .object([:]), setupId: "setup-1", nextPoll: .interval, fingerprint: nil)
        provider.setupStates = [
            SetupState(instruction: .execute(screen: .object([:])), nextPoll: .interval, fingerprint: "fp-1"),
            SetupState(instruction: .setupComplete(token: "token"), nextPoll: .interval),
        ]
        let mock = MockStepOrchestrator()
        mock.pollWakes = 2

        try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(provider.polledFingerprints, [nil, "fp-1"])
    }

    func testAStartWithoutAFingerprintPollsWithoutOne() async throws {
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(instruction: .execute(screen: .object([:])), parameters: .object([:]), setupId: "setup-1", nextPoll: .interval, fingerprint: nil)
        provider.setupStates = [SetupState(instruction: .setupComplete(token: "token"), nextPoll: .interval)]
        let mock = MockStepOrchestrator()
        mock.pollWakes = 1

        try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(provider.polledFingerprints, [nil])
    }

    func testAStartThatIsAlreadyCompleteReturnsItsTokenWithoutRunningAScreen() async throws {
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(instruction: .setupComplete(token: "token"), parameters: .object([:]), setupId: "setup-1", nextPoll: .suspend, fingerprint: nil)
        let mock = MockStepOrchestrator()

        let token = try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(token, "token")
        XCTAssertEqual(provider.fetchCount, 1)
        XCTAssertEqual(mock.startCallCount, 0)
    }

    func testAStartThatWaitsRunsTheScreenAPollSendsLater() async throws {
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(instruction: .wait, parameters: .object([:]), setupId: "setup-1", nextPoll: .interval, fingerprint: nil)
        provider.setupStates = [
            SetupState(instruction: .execute(screen: .object([:])), nextPoll: .interval),
            SetupState(instruction: .setupComplete(token: "token"), nextPoll: .interval),
        ]
        let mock = MockStepOrchestrator()
        mock.pollWakes = 2

        let token = try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(token, "token")
        XCTAssertEqual(mock.startCallCount, 1)
    }

    func testSetupStartsAgainWhenItEndsAtTheDeadline() async throws {
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(instruction: .execute(screen: .object([:])), parameters: .object([:]), setupId: "setup-1", nextPoll: .interval, fingerprint: nil)
        provider.setupStates = [
            SetupState(instruction: .ended(reason: .deadline), nextPoll: .interval),
            SetupState(instruction: .setupComplete(token: "token"), nextPoll: .interval),
        ]
        let mock = MockStepOrchestrator()
        mock.pollWakes = 2

        let token = try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(token, "token")
        XCTAssertEqual(mock.startCallCount, 2)
        XCTAssertEqual(provider.fetchCount, 4)
    }

    func testSetupStartsAgainWhenItIsOutdated() async throws {
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(instruction: .execute(screen: .object([:])), parameters: .object([:]), setupId: "setup-1", nextPoll: .interval, fingerprint: nil)
        provider.setupStates = [
            SetupState(instruction: .ended(reason: .outdated), nextPoll: .interval),
            SetupState(instruction: .setupComplete(token: "token"), nextPoll: .interval),
        ]
        let mock = MockStepOrchestrator()
        mock.pollWakes = 2

        let token = try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(token, "token")
        XCTAssertEqual(mock.startCallCount, 2)
    }

    func testSetupKeepsAnIdenticalScreenOnScreen() async throws {
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(instruction: .execute(screen: .object(["id": .string("a")])), parameters: .object([:]), setupId: "setup-1", nextPoll: .interval, fingerprint: nil)
        provider.setupStates = [
            SetupState(instruction: .execute(screen: .object(["id": .string("a")])), nextPoll: .interval),
            SetupState(instruction: .execute(screen: .object(["id": .string("b")])), nextPoll: .interval),
            SetupState(instruction: .setupComplete(token: "token"), nextPoll: .interval),
        ]
        let mock = MockStepOrchestrator()
        mock.pollWakes = 3

        try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(mock.startCallCount, 2)
    }

    func testSetupFailsWithTheReasonWhenItEnds() async {
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(instruction: .execute(screen: .object([:])), parameters: .object([:]), setupId: "setup-1", nextPoll: .interval, fingerprint: nil)
        provider.setupStates = [SetupState(instruction: .ended(reason: .failed), nextPoll: .interval)]
        let mock = MockStepOrchestrator()
        mock.pollWakes = 1

        do {
            try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
                .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)
            XCTFail("Expected the setup to fail")
        } catch let ended as SetupEnded {
            XCTAssertEqual(ended.reason, .failed)
        } catch {
            XCTFail("Expected SetupEnded, got \(error)")
        }
        XCTAssertEqual(provider.fetchCount, 2)
    }

    func testSetupStopsStartingAgainAfterRepeatedDeadlines() async {
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(instruction: .execute(screen: .object([:])), parameters: .object([:]), setupId: "setup-1", nextPoll: .interval, fingerprint: nil)
        provider.setupStates = Array(repeating: SetupState(instruction: .ended(reason: .deadline), nextPoll: .interval), count: 3)
        let mock = MockStepOrchestrator()
        mock.pollWakes = 3

        do {
            try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
                .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)
            XCTFail("Expected the setup to give up")
        } catch let ended as SetupEnded {
            XCTAssertEqual(ended.reason, .deadline)
        } catch {
            XCTFail("Expected SetupEnded, got \(error)")
        }
        XCTAssertEqual(mock.startCallCount, 3)
    }

    func testPayWithATokenFollowsInstructionsToTheEnd() async throws {
        let provider = MockInstructionProvider([.wait(delayMilliseconds: 0), .end(outcome: .complete, payment: payment)])

        let result = try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: MockStepOrchestrator())
            .pay(paymentInstrumentTokenId: "token", pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(result, .success(payment: payment))
        XCTAssertEqual(provider.paidPaymentInstrumentTokenIds, ["token"])
    }

    func testSetupStartsANewScreenOnExecute() async throws {
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(instruction: .execute(screen: .object([:])), parameters: .object([:]), setupId: "setup-1", nextPoll: .interval, fingerprint: nil)
        provider.setupStates = [
            SetupState(instruction: .execute(screen: .object(["id": .string("next")])), nextPoll: .interval),
            SetupState(instruction: .setupComplete(token: "token"), nextPoll: .interval),
        ]
        let mock = MockStepOrchestrator()
        mock.pollWakes = 2

        try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(mock.startCallCount, 2)
    }

    func testAScreenFromAPollStartsWithItsOwnParameters() async throws {
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(
            instruction: .execute(screen: .object(["id": .string("a")])),
            parameters: .object(["step": .string("first")]),
            setupId: "setup-1",
            nextPoll: .interval,
            fingerprint: nil
        )
        provider.setupStates = [
            SetupState(
                instruction: .execute(screen: .object(["id": .string("b")])),
                nextPoll: .interval,
                parameters: .object(["step": .string("second")])
            ),
            SetupState(instruction: .setupComplete(token: "token"), nextPoll: .interval),
        ]
        let mock = MockStepOrchestrator()
        mock.pollWakes = 2

        try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(mock.startedInitialStates.map(step), ["first", "second"])
    }

    func testTheSameScreenWithNewParametersStartsAgain() async throws {
        let screen: CodableValue = .object(["id": .string("a")])
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(
            instruction: .execute(screen: screen),
            parameters: .object(["step": .string("first")]),
            setupId: "setup-1",
            nextPoll: .interval,
            fingerprint: nil
        )
        provider.setupStates = [
            SetupState(instruction: .execute(screen: screen), nextPoll: .interval, parameters: .object(["step": .string("second")])),
            SetupState(instruction: .setupComplete(token: "token"), nextPoll: .interval),
        ]
        let mock = MockStepOrchestrator()
        mock.pollWakes = 2

        try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(mock.startedInitialStates.map(step), ["first", "second"])
    }

    func testTheSameScreenWithTheSameParametersIsNotStartedAgain() async throws {
        let screen: CodableValue = .object(["id": .string("a")])
        let parameters: CodableValue = .object(["step": .string("first")])
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(instruction: .execute(screen: screen), parameters: parameters, setupId: "setup-1", nextPoll: .interval, fingerprint: nil)
        provider.setupStates = [
            SetupState(instruction: .execute(screen: screen), nextPoll: .interval, parameters: parameters),
            SetupState(instruction: .execute(screen: screen), nextPoll: .interval),
            SetupState(instruction: .setupComplete(token: "token"), nextPoll: .interval),
        ]
        let mock = MockStepOrchestrator()
        mock.pollWakes = 3

        try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(mock.startCallCount, 1)
    }

    func testPayingHoldsTheShopper() async throws {
        let mock = MockStepOrchestrator()

        try await run(mock: mock, instructions: [.end(outcome: .complete, payment: nil)])

        XCTAssertEqual(mock.holdShopperCallCount, 1)
    }

    func testPayingWithATokenHoldsTheShopper() async throws {
        let mock = MockStepOrchestrator()
        let provider = MockInstructionProvider([.end(outcome: .complete, payment: payment)])

        _ = try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .pay(paymentInstrumentTokenId: "token", pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(mock.holdShopperCallCount, 1)
    }

    func testASetupDoesNotHoldTheShopper() async throws {
        let provider = MockInstructionProvider([])
        provider.setupFlow = SetupFlow(instruction: .setupComplete(token: "token"), parameters: .object([:]), setupId: "setup-1", nextPoll: .suspend, fingerprint: nil)
        let mock = MockStepOrchestrator()

        try await BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
            .runSetup(pciUrl: nil, coreUrl: nil, instructionProvider: provider)

        XCTAssertEqual(mock.holdShopperCallCount, 0)
    }

    func testExecuteErrorPropagates() async {
        let mock = MockStepOrchestrator()
        mock.startError = Error.failed

        await assertRunThrows(
            [.execute(delayMilliseconds: 0, schema: .object([:]), parameters: .object([:]), currentAttempt: nil)],
            mock: mock
        )
    }
    
    func testCancellationPropagatesAndStopsPolling() async {
        let mock = MockStepOrchestrator()
        mock.startError = BackendDrivenCheckoutCancellation()
        let provider = MockInstructionProvider([
            .execute(delayMilliseconds: 0, schema: .object([:]), parameters: .object([:]), currentAttempt: nil),
            .end(outcome: .complete, payment: nil),
        ])

        let sut = BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)

        do {
            _ = try await sut.run(pciUrl: nil, coreUrl: nil, instructionProvider: provider)
            XCTFail("Expected BackendDrivenCheckoutCancellation")
        } catch is BackendDrivenCheckoutCancellation {
            XCTAssertEqual(mock.startCallCount, 1)
            XCTAssertEqual(provider.fetchCount, 1)
        } catch {
            XCTFail("Expected BackendDrivenCheckoutCancellation, got \(error)")
        }
    }

    func testProviderErrorPropagates() async {
        let provider = MockInstructionProvider([])
        provider.error = Error.failed

        let sut = BackendDrivenCheckoutOrchestrator(stepOrchestrator: MockStepOrchestrator())
        await XCTAssertThrowsErrorAsync { try await sut.run(pciUrl: "", coreUrl: "", instructionProvider: provider) }
    }
}

private extension BackendDrivenCheckoutOrchestratorTests {

    func assertRun(
        _ instructions: [ClientInstruction],
        returns expected: CheckoutResult,
        file: StaticString = #file,
        line: UInt = #line
    ) async throws {
        let result = try await run(mock: MockStepOrchestrator(), instructions: instructions)
        XCTAssertEqual(result, expected, file: file, line: line)
    }

    func assertRunThrows(
        _ instructions: [ClientInstruction],
        mock: MockStepOrchestrator,
        file: StaticString = #file,
        line: UInt = #line
    ) async {
        await XCTAssertThrowsErrorAsync(file: file, line: line) {
            try await run(mock: mock, instructions: instructions)
        }
    }

    @discardableResult
    func run(mock: MockStepOrchestrator, instructions: [ClientInstruction]) async throws -> CheckoutResult {
        let sut = BackendDrivenCheckoutOrchestrator(stepOrchestrator: mock)
        return try await sut.run(pciUrl: nil, coreUrl: nil, instructionProvider: MockInstructionProvider(instructions))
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

private extension BackendDrivenCheckoutOrchestratorTests {
    enum Error: Swift.Error {
        case failed
    }
}

private func step(_ initialState: CodableValue) -> String? {
    guard case let .object(state) = initialState, case let .string(step)? = state["step"] else { return nil }
    return step
}

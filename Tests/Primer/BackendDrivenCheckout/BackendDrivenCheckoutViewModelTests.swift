//
//  BackendDrivenCheckoutViewModelTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable @_spi(PrimerInternal) import PrimerBDCCore
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerSDK
import XCTest

@MainActor
final class BackendDrivenCheckoutViewModelTests: XCTestCase {
    
    private var uiManager: MockPrimerUIManager!
    private var delegate: MockPrimerHeadlessUniversalCheckoutDelegate!
    private var mockOrchestrator: MockBDCStepOrchestrator!
    private var analyticsStorage: MockAnalyticsStorage!
    private var remoteLogService: MockRemoteLoggingService!
    private var analyticsService: Analytics.Service!
    
    private let payment = PaymentInfo(id: "pay_1", orderId: "ord_1", status: "SUCCESS")
    private let failedPayment = PaymentInfo(id: "pay_1", orderId: "ord_1", status: "FAILED")
    // A short wait times out on a stalled CI runner, and the late callback then fails the next test.
    private static let callbackTimeout: TimeInterval = 10
    
    override func setUp() {
        super.setUp()
        SDKSessionHelper.setUp(withPaymentMethods: [stubConfig])
        delegate = MockPrimerHeadlessUniversalCheckoutDelegate()
        
        delegate.onWillCreatePaymentWithData = { data, decision in
            decision(.continuePaymentCreation())
        }
        
        PrimerHeadlessUniversalCheckout.current.delegate = delegate
        uiManager = MockPrimerUIManager()
        uiManager.primerRootViewController = MockPrimerRootViewController()
        mockOrchestrator = MockBDCStepOrchestrator()
        analyticsStorage = MockAnalyticsStorage()
        remoteLogService = MockRemoteLoggingService()
        analyticsService = Analytics.Service.shared
        Analytics.Service.shared = Analytics.Service(
            sdkLogsUrl: URL(string: "http://localhost/")!,
            batchSize: 1000,
            storage: analyticsStorage,
            apiClient: MockPrimerAPIAnalyticsClient()
        )
    }
    
    override func tearDown() {
        Analytics.Service.shared = analyticsService
        PrimerHeadlessUniversalCheckout.current.delegate = nil
        SDKSessionHelper.tearDown()
        super.tearDown()
    }
    
    func testSuccessOutcomeCallsComplete() {
        assertComplete {
            makeSUT(instructions: [.end(outcome: .complete, payment: payment)])
        }
    }
    
    func testVaultedTokenIsExchangedAndPaysWithoutSetup() {
        let provider = MockBDCInstructionProvider([.end(outcome: .complete, payment: payment)])
        let exp = expectation(description: "complete")
        delegate.onDidCompleteCheckoutWithData = { _ in exp.fulfill() }

        let sut = makeSUT(makeInstructionProvider: { _ in provider }, tokenizationService: .exchanging(["tok_1": "tok_once"]))
        Task { await sut.start(paymentInstrumentTokenId: "tok_1") }

        wait(for: [exp], timeout: Self.callbackTimeout)
        XCTAssertEqual(provider.paidWithTokenIds, ["tok_once"])
        XCTAssertEqual(provider.setupFlowFetches, 0)
    }

    func testExecuteThenEndCompletes() {
        assertComplete {
            makeSUT(instructions: [
                .execute(delayMilliseconds: 0, schema: .object([:]), parameters: .object([:]), currentAttempt: nil),
                .end(outcome: .complete, payment: nil)
            ])
        }
    }
    
    func testFailureOutcomeCallsDidFail() {
        let errorToMatch: (Swift.Error) -> Bool = {
            guard case PrimerError.paymentFailed = $0 else { return false }
            return true
        }
        assertDidFail(matching: errorToMatch) {
            makeSUT(instructions: [.end(outcome: .failure, payment: failedPayment)])
        }
    }
    
    func testNilOutcomeCallsDidFail() {
        assertDidFail { makeSUT(instructions: [.end(outcome: nil, payment: nil)]) }
    }
    
    func testOrchestratorCreationFailureCallsDidFail() {
        assertDidFail { makeSUT(makeOrchestrator: { _ in throw Error.orchestratorFailed }) }
    }
    
    func testInstructionProviderErrorCallsDidFail() {
        let provider = MockBDCInstructionProvider([])
        provider.error = Error.providerFailed
        assertDidFail { makeSUT(makeInstructionProvider: { _ in provider })}
    }
    
    func testCancelledReportsCancelledExactlyOnce() {
        mockOrchestrator.startError = BackendDrivenCheckoutCancellation()

        let errors = collectFailures {
            makeSUT(instructions: [
                .execute(delayMilliseconds: 0, schema: .object([:]), parameters: .object([:]), currentAttempt: nil)
            ])
        }

        XCTAssertEqual(errors.count, 1, "Cancellation must report one error, got \(errors)")
        guard case PrimerError.cancelled = errors[0] else {
            return XCTFail("Expected PrimerError.cancelled, got \(errors[0])")
        }
    }

    func testAStartedFlowReportsItsStartAndASuccessfulEnd() {
        assertComplete {
            makeSUT(instructions: [.end(outcome: .complete, payment: payment)])
        }

        let events = bdcEvents(count: 2)
        XCTAssertEqual(events.map(\.messageType), [.backendDrivenCheckoutStarted, .backendDrivenCheckoutEnded])
        XCTAssertEqual(events.first?.context?["paymentMethodType"] as? String, stubConfig.type)
        XCTAssertEqual(events.first?.context?["entry"] as? String, stubConfig.entry.rawValue)
        XCTAssertEqual(events.last?.context?["outcome"] as? String, "success")
        XCTAssertNil(events.last?.context?["errorId"])
    }

    func testAFailedFlowEndsWithTheErrorId() {
        let errors = collectFailures {
            makeSUT(instructions: [.end(outcome: .failure, payment: failedPayment)])
        }

        let end = bdcEvents(count: 2).last
        XCTAssertEqual(end?.messageType, .backendDrivenCheckoutEnded)
        XCTAssertEqual(end?.context?["outcome"] as? String, "error")
        XCTAssertEqual(end?.context?["errorId"] as? String, (errors.first as? PrimerErrorProtocol)?.errorId)
        XCTAssertEqual(end?.severity, .error)
    }

    func testACancelledFlowEndsAsCancelledExactlyOnce() {
        mockOrchestrator.startError = BackendDrivenCheckoutCancellation()
        _ = collectFailures {
            makeSUT(instructions: [
                .execute(delayMilliseconds: 0, schema: .object([:]), parameters: .object([:]), currentAttempt: nil)
            ])
        }

        let ends = bdcEvents(count: 2).filter { $0.messageType == .backendDrivenCheckoutEnded }
        XCTAssertEqual(ends.count, 1)
        XCTAssertEqual(ends.first?.context?["outcome"] as? String, "cancelled")
    }

    func testAStartedFlowReportsItsStartAndEndToDatadog() {
        assertComplete {
            makeSUT(instructions: [.end(outcome: .complete, payment: payment)])
        }

        let entries = remoteEntries()
        XCTAssertEqual(entries.map(\.event), ["bdc-flow-started", "bdc-flow-ended"])
        XCTAssertEqual(entries.first?.userInfo?["payment_method_type"] as? String, stubConfig.type)
        XCTAssertEqual(entries.last?.userInfo?["outcome"] as? String, "success")
    }

    func testAFailedFlowReportsTheErrorIdToDatadog() {
        let errors = collectFailures {
            makeSUT(instructions: [.end(outcome: .failure, payment: failedPayment)])
        }

        let end = remoteEntries().last
        XCTAssertEqual(end?.event, "bdc-flow-ended")
        XCTAssertEqual(end?.status, "warn")
        XCTAssertEqual(end?.userInfo?["outcome"] as? String, "error")
        XCTAssertEqual(end?.userInfo?["error_id"] as? String, (errors.first as? PrimerErrorProtocol)?.errorId)
    }

    func testAFlowThatNeverStartedReportsNoEnd() {
        assertDidFail { makeSUT(makeOrchestrator: { _ in throw Error.orchestratorFailed }) }

        XCTAssertTrue(bdcEvents(count: 0).isEmpty)
    }

    func testCancelledStopsLoopBeforeNextFetch() {
        mockOrchestrator.startError = BackendDrivenCheckoutCancellation()

        let provider = MockBDCInstructionProvider([
            .execute(delayMilliseconds: 0, schema: .object([:]), parameters: .object([:]), currentAttempt: nil)
        ])
        provider.errorAfterFirstFetch = URLError(.cancelled)

        let errors = collectFailures {
            makeSUT(makeInstructionProvider: { _ in provider })
        }

        XCTAssertEqual(errors.count, 1, "Expected one error, got \(errors)")
        guard case PrimerError.cancelled = errors[0] else {
            return XCTFail("Expected PrimerError.cancelled, got \(errors[0])")
        }
        XCTAssertEqual(provider.fetchCount, 1)
    }

}

private extension BackendDrivenCheckoutViewModelTests {
    func remoteEntries() -> [MockRemoteLoggingService.Entry] {
        let read = expectation(description: "remote log entries")
        var entries: [MockRemoteLoggingService.Entry] = []
        Task.detached { [remoteLogService] in
            entries = await remoteLogService?.entries ?? []
            read.fulfill()
        }
        wait(for: [read], timeout: 2)
        return entries
    }

    func bdcEvents(count: Int, timeout: TimeInterval = 2) -> [MessageEventProperties] {
        let flowTypes: Set<Analytics.Event.Property.MessageType> = [.backendDrivenCheckoutStarted, .backendDrivenCheckoutEnded]
        let read: () -> [MessageEventProperties] = { [analyticsStorage] in
            (analyticsStorage?.loadEvents() ?? []).partitioned().sdk
                .sorted { $0.createdAt < $1.createdAt }
                .compactMap { $0.properties as? MessageEventProperties }
                .filter { flowTypes.contains($0.messageType) }
        }
        let deadline = Date().addingTimeInterval(timeout)
        while read().count < count, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return read()
    }

    var stubConfig: PrimerPaymentMethod {
        PrimerPaymentMethod(
            id: "mock_bdc_id", implementationType: .nativeSdk,
            type: "MOCK_BDC", name: "Mock BDC",
            processorConfigId: "pid", surcharge: nil, options: nil, displayMetadata: nil
        )
    }
    
    func makeSUT(
        instructions: [ClientInstruction] = [],
        makeOrchestrator: BackendDrivenCheckoutViewModel.OrchestratorFactory? = nil,
        makeInstructionProvider: BackendDrivenCheckoutViewModel.InstructionProviderFactory? = nil,
        tokenizationService: MockTokenizationService = MockTokenizationService()
    ) -> BackendDrivenCheckoutViewModel {
        BackendDrivenCheckoutViewModel(
            config: stubConfig,
            uiManager: uiManager,
            tokenizationService: tokenizationService,
            paymentService: MockCreateResumePaymentService(),
            makeOrchestrator: makeOrchestrator ?? { [mockOrchestrator] _ in
                BackendDrivenCheckoutOrchestrator(stepOrchestrator: mockOrchestrator!)
            },
            makeInstructionProvider: makeInstructionProvider ?? { _ in
                MockBDCInstructionProvider(instructions)
            },
            remoteLog: BDCRemoteLog(service: remoteLogService)
        )
    }
    
    func assertComplete(
        timeout: TimeInterval = callbackTimeout,
        file: StaticString = #file, line: UInt = #line,
        _ makeSUT: () -> BackendDrivenCheckoutViewModel
    ) {
        let exp = expectation(description: "complete")
        delegate.onDidCompleteCheckoutWithData = { _ in exp.fulfill() }
        makeSUT().start()
        wait(for: [exp], timeout: timeout)
    }
    
    func collectFailures(
        timeout: TimeInterval = callbackTimeout,
        settle: TimeInterval = 0.5,
        _ makeSUT: () -> BackendDrivenCheckoutViewModel
    ) -> [Swift.Error] {
        var errors: [Swift.Error] = []
        let failed = expectation(description: "fail")
        delegate.onDidFail = { error in
            errors.append(error)
            if errors.count == 1 { failed.fulfill() }
        }
        makeSUT().start()
        wait(for: [failed], timeout: timeout)

        let settled = expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + settle) { settled.fulfill() }
        wait(for: [settled], timeout: settle + 2.0)
        return errors
    }

    func assertDidFail(
        matching predicate: ((Swift.Error) -> Bool)? = nil,
        timeout: TimeInterval = callbackTimeout,
        file: StaticString = #file, line: UInt = #line,
        _ makeSUT: () -> BackendDrivenCheckoutViewModel
    ) {
        let exp = expectation(description: "fail")
        delegate.onDidFail = { error in
            if let predicate, !predicate(error) {
                XCTFail("Error did not match predicate: \(error)", file: file, line: line)
            }
            exp.fulfill()
        }
        makeSUT().start()
        wait(for: [exp], timeout: timeout)
    }
}

private extension BackendDrivenCheckoutViewModelTests {
    enum Error: Swift.Error {
        case orchestratorFailed
        case providerFailed
    }
}

@MainActor
final class MockBDCStepOrchestrator: StepOrchestrating {
    var onURLOpen: (() -> Void)?
    var onFlowFinished: (@MainActor () async -> Void)?
    var onUIRendered: (() -> Void)?
    var rendersOnStart = false
    var startCallCount = 0
    var startError: Error?
    var pollsReturn = false
    var finishesFlowOnStart = false
    var onWaitToPoll: (() -> Void)?
    var onStart: (() async throws -> Void)?

    func start(rawSchema: String, initialState: CodableValue) async throws {
        startCallCount += 1
        if let startError { throw startError }
        try await onStart?()
        if rendersOnStart { onUIRendered?() }
        if finishesFlowOnStart {
            // A flow that finished keeps the shopper, as the step orchestrator does.
            holdsShopper = true
            await onFlowFinished?()
        }
    }
    
    func applyEvent(_ value: PrimerFoundation.CodableValue) async throws {
        
    }

    func leave() async -> Bool { true }

    private(set) var holdsShopper = false

    func holdShopper() {
        holdsShopper = true
    }

    func waitToPoll(milliseconds: Int) async throws {
        onWaitToPoll?()
        guard pollsReturn else { throw CancellationError() }
    }
}

final class MockBDCInstructionProvider: ClientInstructionProvider {
    var error: Error?
    var errorAfterFirstFetch: Swift.Error?
    var setupCompleteToken: String?
    private(set) var fetchCount = 0
    private(set) var paidWithTokenIds: [String] = []
    private(set) var setupFlowFetches = 0
    private var instructions: [ClientInstruction]
    private var index = 0

    init(_ instructions: [ClientInstruction]) { self.instructions = instructions }

    func fetchPayInstruction() async throws -> ClientInstruction { try next() }

    func fetchPayInstruction(paymentInstrumentTokenId: String) async throws -> ClientInstruction {
        paidWithTokenIds.append(paymentInstrumentTokenId)
        return try next()
    }

    func fetchSetupState(setupId: String, fingerprint: String?) async throws -> SetupState {
        SetupState(instruction: setupCompleteToken.map { .setupComplete(token: $0) } ?? .wait, nextPoll: .suspend)
    }

    func fetchSetupFlow() async throws -> SetupFlow {
        setupFlowFetches += 1
        return SetupFlow(instruction: .execute(screen: .object([:])), parameters: .object([:]), setupId: "setup-1", nextPoll: .suspend, fingerprint: nil)
    }
    func fetchNextInstruction() async throws -> ClientInstruction { try next() }
    
    private func next() throws -> ClientInstruction {
        fetchCount += 1
        if let error { throw error }
        if fetchCount > 1, let errorAfterFirstFetch { throw errorAfterFirstFetch }
        guard index < instructions.count else { return .wait(delayMilliseconds: 0) }
        defer { index += 1 }
        return instructions[index]
    }
}

extension MockTokenizationService {
    static func exchanging(_ tokens: [String: String?]) -> MockTokenizationService {
        let service = MockTokenizationService()
        service.onExchangePaymentMethodToken = { id, _ in
            guard let token = tokens[id] else { return .failure(PrimerError.unknown()) }
            return .success(PrimerPaymentMethodTokenData(
                analyticsId: "analytics", id: id, isVaulted: true, isAlreadyVaulted: true,
                paymentInstrumentType: .unknown, paymentMethodType: "MOCK_BDC",
                paymentInstrumentData: nil, threeDSecureAuthentication: nil,
                token: token, tokenType: .singleUse, vaultData: nil
            ))
        }
        return service
    }
}

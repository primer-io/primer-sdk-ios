//
//  ClientInstructionDecodingTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerBDCCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

final class ClientInstructionDecodingTests: XCTestCase {

    func testDecodesWaitInstruction() throws {
        let result = try decode(#"{"type": "WAIT", "pollDelayMilliseconds": 1000}"#)
        guard case let .wait(wait) = result.type else { return XCTFail("Expected .wait") }
        XCTAssertEqual(wait.pollDelayMilliseconds, 1000)
    }

    func testDecodesExecuteAndFlattensPayload() throws {
        let payload = #"{"schema": { "steps": [] }, "parameters": { "key": "value" } }"#
        let result = try decode(#"{"type": "EXECUTE", "pollDelayMilliseconds": 500, "payload": \#(payload) }"#)
        guard case let .execute(exec) = result.type else { return XCTFail("Expected .execute") }
        XCTAssertEqual(exec.pollDelayMilliseconds, 500)
        XCTAssertEqual(exec.schema, .object(["steps": .array([])]))
        XCTAssertEqual(exec.parameters, .object(["key": .string("value")]))
    }

    func testDecodesEndInstruction() throws {
        let payload = #"{ "payment": { "id": "pay_123", "orderId": "ord_456", "status": "SUCCESS" } }"#
        let result = try decode(#"{"type": "END", "payload": \#(payload) }"#)
        guard case let .end(end) = result.type else { return XCTFail("Expected .end") }
        XCTAssertEqual(end.payload.payment?.id, "pay_123")
        XCTAssertEqual(end.payload.payment?.orderId, "ord_456")
    }

    func testThrowsOnUnknownType() {
        XCTAssertThrowsError(try decode(#"{"type": "UNKNOWN"}"#))
    }
}

final class SetupStartDecodingTests: XCTestCase {

    func testAnExecuteStartCarriesItsScreenAndParameters() throws {
        let json = #"{"id": "setup-1", "instruction": {"type": "EXECUTE", "pollDelayMilliseconds": 1000, "nextPoll": "INTERVAL", "payload": {"schema": { "steps": [] }, "parameters": { "key": "value" } } } }"#
        let flow = try decode(json)
        XCTAssertEqual(flow.setupId, "setup-1")
        XCTAssertEqual(flow.nextPoll, .interval)
        XCTAssertEqual(flow.pollDelayMilliseconds, 1000)
        XCTAssertEqual(flow.parameters, .object(["key": .string("value")]))
        guard case let .execute(screen) = flow.instruction else { return XCTFail("Expected an execute start") }
        XCTAssertEqual(screen, .object(["steps": .array([])]))
    }

    func testAnExecuteStartCarriesItsFingerprint() throws {
        let json = #"{"id": "setup-1", "instruction": {"type": "EXECUTE", "nextPoll": "INTERVAL", "payload": {"schema": {}, "parameters": {}, "fingerprint": "fp-1"} } }"#
        XCTAssertEqual(try decode(json).fingerprint, "fp-1")
    }

    func testAStartWithoutAFingerprintHasNone() throws {
        let json = #"{"id": "setup-1", "instruction": {"type": "EXECUTE", "nextPoll": "INTERVAL", "payload": {"schema": {}, "parameters": {} } } }"#
        XCTAssertNil(try decode(json).fingerprint)
    }

    func testACompletedStartCarriesItsToken() throws {
        let flow = try decode(#"{"id": "setup-1", "instruction": {"type": "SETUP_COMPLETE", "payload": {"paymentInstrumentToken": "tok_123"} } }"#)
        guard case let .setupComplete(token) = flow.instruction else { return XCTFail("Expected a completed start") }
        XCTAssertEqual(token, "tok_123")
    }

    func testAWaitingStartKeepsItsPollTiming() throws {
        let flow = try decode(#"{"id": "setup-1", "instruction": {"type": "WAIT", "pollDelayMilliseconds": 1000, "nextPoll": "INTERVAL"} }"#)
        guard case .wait = flow.instruction else { return XCTFail("Expected a waiting start") }
        XCTAssertEqual(flow.nextPoll, .interval)
        XCTAssertEqual(flow.pollDelayMilliseconds, 1000)
    }

    func testDoesNotDecodeBareSchemaAndParameters() {
        let json = #"{"schema": { "steps": [] }, "parameters": { "key": "value" }, "id": "setup-1", "nextPoll": "INTERVAL" }"#
        XCTAssertThrowsError(try decode(json))
    }

    func testAnExecuteStartWithoutParametersThrows() {
        let json = #"{"id": "setup-1", "instruction": {"type": "EXECUTE", "nextPoll": "SUSPEND", "payload": {"schema": { "steps": [] } } } }"#
        XCTAssertThrowsError(try decode(json))
    }

    func testAnExecuteStartWithoutAScreenThrows() {
        let json = #"{"id": "setup-1", "instruction": {"type": "EXECUTE", "nextPoll": "SUSPEND", "payload": {"parameters": {} } } }"#
        XCTAssertThrowsError(try decode(json))
    }
}

final class ClientInstructionSetupStateResponseDecodingTests: XCTestCase {

    func testDecodesWait() throws {
        let result = try decode(#"{"id": "setup-1", "instruction": {"type": "WAIT", "pollDelayMilliseconds": 1000, "nextPoll": "INTERVAL"} }"#)
        XCTAssertEqual(result.instruction.type, .wait)
        XCTAssertEqual(result.instruction.nextPoll, .interval)
        XCTAssertNil(result.instruction.payload)
    }

    func testDecodesExecute() throws {
        let result = try decode(#"{"id": "setup-1", "instruction": {"type": "EXECUTE", "nextPoll": "SUSPEND", "payload": {"schema": { "steps": [] }, "parameters": {} } } }"#)
        XCTAssertEqual(result.instruction.type, .execute)
        XCTAssertEqual(result.instruction.payload?.schema, .object(["steps": .array([])]))
    }

    func testDecodesTheFingerprintInAPayload() throws {
        let result = try decode(#"{"id": "setup-1", "instruction": {"type": "EXECUTE", "nextPoll": "SUSPEND", "payload": {"schema": {}, "parameters": {}, "fingerprint": "fp-1"} } }"#)
        XCTAssertEqual(result.instruction.payload?.fingerprint, "fp-1")
    }

    func testDecodesSetupCompleteWithoutNextPoll() throws {
        let result = try decode(#"{"id": "setup-1", "instruction": {"type": "SETUP_COMPLETE", "payload": {"paymentInstrumentToken": "tok_123"} } }"#)
        XCTAssertEqual(result.instruction.type, .setupComplete)
        XCTAssertNil(result.instruction.nextPoll)
        XCTAssertEqual(result.instruction.payload?.paymentInstrumentToken?.token, "tok_123")
    }

    func testDecodesSetupCompleteWithATokenObject() throws {
        let token = #"{"token": "tok_123", "tokenType": "SINGLE_USE", "paymentInstrumentType": "KLARNA_AUTHORIZATION_TOKEN", "paymentMethodType": "KLARNA", "paymentInstrumentData": {}, "analyticsId": "a1", "isVaulted": false}"#
        let result = try decode(#"{"id": "setup-1", "instruction": {"type": "SETUP_COMPLETE", "payload": {"paymentInstrumentToken": \#(token)} } }"#)
        XCTAssertEqual(result.instruction.payload?.paymentInstrumentToken?.token, "tok_123")
    }
}

final class ClientInstructionSetupEndedResponseDecodingTests: XCTestCase {

    func testAStartThatEndedDecodesTheReason() throws {
        let json = #"{"id": "setup-1", "paymentMethodConfigId": "config-1", "clientSessionId": "cs-1", "status": "ENDED", "reason": "FAILED"}"#
        guard case let .ended(ended) = try JSONDecoder().decode(SetupStartResponse.self, from: Data(json.utf8)) else {
            return XCTFail("Expected an ended start")
        }
        XCTAssertEqual(ended.paymentMethodSetupId, "setup-1")
        XCTAssertEqual(ended.reason, .failed)
    }

    func testAPollThatEndedDecodesTheReason() throws {
        let json = #"{"id": "setup-1", "status": "ENDED", "reason": "DEADLINE"}"#
        guard case let .ended(ended) = try JSONDecoder().decode(SetupStateResponse.self, from: Data(json.utf8)) else {
            return XCTFail("Expected an ended poll")
        }
        XCTAssertEqual(ended.reason, .deadline)
    }

    func testAnUnknownReasonReadsAsFailed() throws {
        let json = #"{"id": "setup-1", "status": "ENDED", "reason": "SOMETHING_NEW"}"#
        guard case let .ended(ended) = try JSONDecoder().decode(SetupStateResponse.self, from: Data(json.utf8)) else {
            return XCTFail("Expected an ended poll")
        }
        XCTAssertEqual(ended.reason, .failed)
    }

    func testAStartedSetupStillDecodesAsStarted() throws {
        let json = #"{"id": "setup-1", "status": "STARTED", "instruction": {"type": "EXECUTE", "nextPoll": "SUSPEND", "payload": {"schema": {}, "parameters": {}}}}"#
        guard case let .started(started) = try JSONDecoder().decode(SetupStartResponse.self, from: Data(json.utf8)) else {
            return XCTFail("Expected a started setup")
        }
        XCTAssertEqual(started.paymentMethodSetupId, "setup-1")
    }

    func testTheEndedBodyIsDecodedOnA410() {
        XCTAssertEqual(SetupStartResponse.decodableStatusCodes, [410])
        XCTAssertEqual(SetupStateResponse.decodableStatusCodes, [410])
    }
}

private extension ClientInstructionSetupStateResponseDecodingTests {
    func decode(_ json: String) throws -> ClientInstructionSetupStateResponse {
        try JSONDecoder().decode(ClientInstructionSetupStateResponse.self, from: Data(json.utf8))
    }
}

private extension SetupStartDecodingTests {
    struct NotStarted: Error {}

    func decode(_ json: String) throws -> SetupFlow {
        guard case let .started(started) = try JSONDecoder().decode(SetupStartResponse.self, from: Data(json.utf8)) else {
            throw NotStarted()
        }
        return try started.toSetupFlow(defaultPollDelayMilliseconds: 0, fingerprint: started.instruction.payload?.fingerprint)
    }
}

private extension ClientInstructionDecodingTests {
    func decode(_ json: String, file: StaticString = #file, line: UInt = #line) throws -> ClientInstructionDataResponse {
        try JSONDecoder().decode(ClientInstructionDataResponse.self, from: Data(json.utf8))
    }
}

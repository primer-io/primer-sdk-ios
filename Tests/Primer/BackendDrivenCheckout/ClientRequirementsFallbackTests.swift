//
//  ClientRequirementsFallbackTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerBDCEngine
@testable @_spi(PrimerInternal) import PrimerSDK
import XCTest

final class ClientRequirementsFallbackTests: XCTestCase {
    func testMetMethodStaysBackendDriven() throws {
        let klarna = try method(id: "klarna-id", type: "KLARNA", implementationType: "NATIVE_SDK", backendDrivenCapability: true)

        let available = ClientRequirements.fallingBackToNative([klarna], verdicts: ["klarna-id": .init(satisfied: true)])

        XCTAssertEqual(available.map(\.type), ["KLARNA"])
        XCTAssertTrue(klarna.isBackendDriven)
    }

    func testUnmetMethodWithNativeImplementationRunsNatively() throws {
        let klarna = try method(id: "klarna-id", type: "KLARNA", implementationType: "NATIVE_SDK", backendDrivenCapability: true)

        let available = ClientRequirements.fallingBackToNative([klarna], verdicts: ["klarna-id": .init(satisfied: false)])

        XCTAssertEqual(available.map(\.type), ["KLARNA"])
        XCTAssertFalse(klarna.isBackendDriven)
    }

    func testUncheckedMethodWithNativeImplementationRunsNatively() throws {
        let klarna = try method(id: "klarna-id", type: "KLARNA", implementationType: "NATIVE_SDK", backendDrivenCapability: true)

        let available = ClientRequirements.fallingBackToNative([klarna], verdicts: [:])

        XCTAssertEqual(available.map(\.type), ["KLARNA"])
        XCTAssertFalse(klarna.isBackendDriven)
    }

    func testUnmetMethodWithoutNativeImplementationIsRemoved() throws {
        let card = try method(id: nil, type: "PAYMENT_CARD", implementationType: "NATIVE_SDK", backendDrivenCapability: false)
        let schemaOnly = try method(id: "schema-id", type: "SCHEMA_ONLY", implementationType: "BACKEND_DRIVEN", backendDrivenCapability: false)

        let available = ClientRequirements.fallingBackToNative([card, schemaOnly], verdicts: [:])

        XCTAssertEqual(available.map(\.type), ["PAYMENT_CARD"])
    }

    private func method(
        id: String?,
        type: String,
        implementationType: String,
        backendDrivenCapability: Bool
    ) throws -> PrimerPaymentMethod {
        var json: [String: Any] = ["implementationType": implementationType, "type": type, "name": type]
        json["id"] = id
        json["capabilities"] = backendDrivenCapability ? ["BACKEND_DRIVEN"] : []
        let data = try JSONSerialization.data(withJSONObject: json)
        return try JSONDecoder().decode(PrimerPaymentMethod.self, from: data)
    }
}

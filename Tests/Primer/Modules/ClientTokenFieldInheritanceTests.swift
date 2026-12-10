//
//  ClientTokenFieldInheritanceTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerNetworking
@_spi(PrimerInternal) @testable import PrimerSDK
import XCTest

final class ClientTokenFieldInheritanceTests: XCTestCase {

    private let fields: [(String, WritableKeyPath<DecodedJWTToken, String?>)] = [
        ("env", \.env),
        ("analyticsUrl", \.analyticsUrl),
        ("configurationUrl", \.configurationUrl),
        ("coreUrl", \.coreUrl),
        ("pciUrl", \.pciUrl)
    ]

    override func setUp() {
        super.setUp()
        resetGlobalState()
    }

    override func tearDown() {
        resetGlobalState()
        super.tearDown()
    }

    private func resetGlobalState() {
        ConfigurationCache.shared.clearCache()
        PrimerAPIConfigurationModule.resetSession()
        PrimerAPIConfigurationModule.apiClient = nil
    }

    func test_setupSession_neverTakesAMissingFieldFromThePreviousToken() async throws {
        for previousEnv in [nil, "SANDBOX", "PRODUCTION"] {
            for (name, keyPath) in fields {
                resetGlobalState()
                PrimerAPIConfigurationModule.apiClient = makeApiClient()
                let sut = PrimerAPIConfigurationModule()
                if let previousEnv {
                    try await sut.setupSession(forClientToken: makeToken { $0.env = previousEnv })
                }

                try await sut.setupSession(forClientToken: makeToken { $0.env = "SANDBOX"; $0[keyPath: keyPath] = nil })

                XCTAssertNil(PrimerAPIConfigurationModule.decodedJWTToken?[keyPath: keyPath], "\(name), previous env \(previousEnv ?? "none")")
            }
        }
    }

    func test_storeRequiredActionClientToken_neverTakesAMissingFieldFromThePreviousToken() async throws {
        for (name, keyPath) in fields {
            resetGlobalState()
            PrimerAPIConfigurationModule.apiClient = makeApiClient()
            let sut = PrimerAPIConfigurationModule()
            try await sut.setupSession(forClientToken: makeToken { $0.env = "PRODUCTION" })

            try await sut.storeRequiredActionClientToken(makeToken { $0.env = "SANDBOX"; $0[keyPath: keyPath] = nil })

            XCTAssertNil(PrimerAPIConfigurationModule.decodedJWTToken?[keyPath: keyPath], name)
        }
    }

    func test_setupSession_usesTheNewTokensOwnValues() async throws {
        PrimerAPIConfigurationModule.apiClient = makeApiClient()
        let sut = PrimerAPIConfigurationModule()
        try await sut.setupSession(forClientToken: makeToken { $0.env = "SANDBOX" })

        let newToken = try makeToken {
            $0.env = "PRODUCTION"
            $0.analyticsUrl = "https://analytics.api.production.core.primer.io/mixpanel"
            $0.configurationUrl = "https://api.primer.io/client-sdk/configuration"
            $0.coreUrl = "https://api.primer.io"
            $0.pciUrl = "https://sdk.api.primer.io"
        }
        try await sut.setupSession(forClientToken: newToken)

        let expected = try XCTUnwrap(newToken.decodedJWTToken)
        let stored = try XCTUnwrap(PrimerAPIConfigurationModule.decodedJWTToken)
        for (name, keyPath) in fields {
            XCTAssertEqual(stored[keyPath: keyPath], expected[keyPath: keyPath], name)
        }
    }

    // MARK: - Helpers

    private func makeApiClient() -> MockPrimerAPIClient {
        let apiClient = MockPrimerAPIClient()
        apiClient.validateClientTokenResult = (SuccessResponse(), nil)
        apiClient.fetchConfigurationResult = (Mocks.createMockAPIConfiguration(clientSession: nil, paymentMethods: []), nil)
        return apiClient
    }

    private func makeToken(_ modify: (inout DecodedJWTToken) -> Void) throws -> String {
        var token = try DecodedJWTToken.createMock(
            coreUrl: "https://api.sandbox.primer.io",
            configurationUrl: "https://api.sandbox.primer.io/client-sdk/configuration",
            pciUrl: "https://sdk.api.sandbox.primer.io"
        )
        token.analyticsUrl = "https://analytics.api.sandbox.core.primer.io/mixpanel"
        modify(&token)
        // DecodedJWTToken's encoder drops analyticsUrl, so write it into the payload directly.
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(token)) as? [String: Any])
        payload["analyticsUrl"] = token.analyticsUrl
        let segment = try JSONSerialization.data(withJSONObject: payload).base64EncodedString()
        return "header.\(segment).signature"
    }
}

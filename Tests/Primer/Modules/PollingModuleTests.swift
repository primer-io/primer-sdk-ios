//
//  PollingModuleTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@_spi(PrimerInternal) @testable import PrimerSDK
import XCTest

class PollingModuleTests: XCTestCase {
    override func tearDown() {
        PollingModule.apiClient = nil
        PrimerAPIConfigurationModule.clientToken = nil
        super.tearDown()
    }

    func test_start_withValidTokenAndSuccessfulPolling_shouldSucceed() async throws {
        // Given
        PrimerAPIConfigurationModule.clientToken = MockAppState.mockClientToken

        let mockApiClient = MockPrimerAPIClient()
        mockApiClient.mockedNetworkDelay = 0
        mockApiClient.pollingResults = [
            (PollingResponse(status: .pending, id: "0", source: "src"), nil),
            (PollingResponse(status: .pending, id: "0", source: "src"), nil),
            (PollingResponse(status: .complete, id: "0", source: "src"), nil)
        ]

        PollingModule.apiClient = mockApiClient
        let pollingModule = PollingModule(url: URL(string: "https://random.url")!)

        // When & Then
        do {
            _ = try await pollingModule.start()
            // Expected to succeed without throwing
        } catch {
            XCTFail("Polling failed with error: \(error.localizedDescription)")
        }
    }

    func test_start_withNetworkErrorDuringPolling_shouldEventuallySucceed() async throws {
        // Given
        PrimerAPIConfigurationModule.clientToken = MockAppState.mockClientToken

        let mockApiClient = MockPrimerAPIClient()
        mockApiClient.mockedNetworkDelay = 0
        mockApiClient.pollingResults = [
            (PollingResponse(status: .pending, id: "0", source: "src"), nil),
            (nil, NSError(domain: "dummy-network-error", code: 100)),
            (PollingResponse(status: .complete, id: "0", source: "src"), nil)
        ]

        PollingModule.apiClient = mockApiClient
        let pollingModule = PollingModule(url: URL(string: "https://random.url")!)

        // When & Then
        do {
            _ = try await pollingModule.start()
            // Expected to succeed despite intermediate network error
        } catch {
            XCTFail("Polling failed with error: \(error.localizedDescription)")
        }
    }

    func test_start_withMissingClientToken_shouldFail() async throws {
        // Given
        let mockApiClient = MockPrimerAPIClient()
        mockApiClient.mockedNetworkDelay = 0
        mockApiClient.pollingResults = [
            (PollingResponse(status: .pending, id: "0", source: "src"), nil),
            (PollingResponse(status: .pending, id: "0", source: "src"), nil),
            (PollingResponse(status: .complete, id: "0", source: "src"), nil)
        ]

        PollingModule.apiClient = mockApiClient
        AppState.current.clientToken = nil

        let pollingModule = PollingModule(url: URL(string: "https://random.url")!)

        // When & Then
        do {
            _ = try await pollingModule.start()
            XCTFail("Polling succeeded, but it should fail with error .invalidClientToken")
        } catch {
            guard let primerErr = error as? PrimerError, case .invalidClientToken = primerErr else {
                return XCTFail("Polling failed with error \(error.localizedDescription), but it should fail with error .invalidClientToken")
            }
            // Expected to throw .invalidClientToken error
        }
    }

    // The module itself polls again after a failure; the mock client above retries on its own instead.
    func test_start_afterAServerError_pollsAgainAndReturnsTheId() async throws {
        PrimerAPIConfigurationModule.clientToken = MockAppState.mockClientToken
        let pollable = FailingOncePollable()
        let pollingModule = PollingModule(
            url: URL(string: "https://random.url")!,
            pollable: pollable,
            token: PrimerAPIConfigurationModule.decodedJWTToken
        )

        let id = try await pollingModule.start()

        XCTAssertEqual(id, "payment_id")
        XCTAssertEqual(pollable.calls, 2)
    }
}

private final class FailingOncePollable: Pollable {
    private(set) var calls = 0

    func poll(clientToken: DecodedJWTToken?, url: String, retryConfig: RetryConfig?, completion: @escaping APICompletion<PollingResponse>) {
        calls += 1
        completion(calls == 1
            ? .failure(InternalError.serverError(status: 500))
            : .success(PollingResponse(status: .complete, id: "payment_id", source: "src")))
    }
}

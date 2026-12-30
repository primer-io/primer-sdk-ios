//
//  MockProcessFormRedirectPaymentInteractor.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK

@available(iOS 15.0, *)
final class MockProcessFormRedirectPaymentInteractor: ProcessFormRedirectPaymentInteractor {

    // MARK: - Execute

    private(set) var executeCallCount = 0
    private(set) var executePaymentMethodType: String?
    private(set) var executeSessionInfo: (any OffSessionPaymentSessionInfo)?
    var executeResult: Result<PaymentResult, Error> = .success(FormRedirectTestData.successPaymentResult)
    var executeDelay: TimeInterval = 0
    /// When set, execute() suspends until release() is called.
    var shouldHold = false
    var shouldCallOnPollingStarted: Bool = false
    /// When set, a successful run that polled suspends again after `onPollingCompleted`, as during the resume,
    /// until the next release().
    var shouldHoldResume = false
    /// Runs right after `onPollingCompleted` returns, in its main-actor step, so before SwiftUI renders anything it changed.
    var onPollingCompletedReturned: (@MainActor () -> Void)?
    private(set) var executeOnPollingStarted: (() -> Void)?
    /// Whether the paying task was cancelled when a held execution was released; nil until then.
    private(set) var executeWasCancelled: Bool?
    private var heldExecutions: [CheckedContinuation<Void, Never>] = []

    // On the main actor, so a test that sees the count rise can release the run it holds.
    @MainActor
    func execute(
        paymentMethodType: String,
        sessionInfo: any OffSessionPaymentSessionInfo,
        onPollingStarted: (() -> Void)? = nil,
        onPollingCompleted: (@MainActor () async throws -> Void)? = nil
    ) async throws -> PaymentResult {
        executeCallCount += 1
        executePaymentMethodType = paymentMethodType
        executeSessionInfo = sessionInfo
        executeOnPollingStarted = onPollingStarted

        if shouldCallOnPollingStarted {
            onPollingStarted?()
        }

        if executeDelay > 0 {
            try await Task.sleep(nanoseconds: UInt64(executeDelay * 1_000_000_000))
        }

        if shouldHold {
            await withCheckedContinuation { heldExecutions.append($0) }
            executeWasCancelled = Task.isCancelled
        }

        // A run that polled and succeeds ended its polling first, as the real interactor does before the resume.
        if shouldCallOnPollingStarted, case .success = executeResult {
            try await completePolling(onPollingCompleted)
            if shouldHoldResume {
                await withCheckedContinuation { heldExecutions.append($0) }
            }
        }

        switch executeResult {
        case let .success(result):
            return result
        case let .failure(error):
            throw error
        }
    }

    @MainActor
    private func completePolling(_ onPollingCompleted: (@MainActor () async throws -> Void)?) async throws {
        try await onPollingCompleted?()
        onPollingCompletedReturned?()
    }

    var isHolding: Bool { !heldExecutions.isEmpty }

    func release() {
        heldExecutions.forEach { $0.resume() }
        heldExecutions = []
    }

    // MARK: - Cancel Polling

    private(set) var cancelPollingCallCount = 0
    private(set) var cancelPollingPaymentMethodType: String?

    func cancelPolling(paymentMethodType: String) {
        cancelPollingCallCount += 1
        cancelPollingPaymentMethodType = paymentMethodType
    }

    // MARK: - Reset

    func reset() {
        executeCallCount = 0
        executePaymentMethodType = nil
        executeSessionInfo = nil
        executeResult = .success(FormRedirectTestData.successPaymentResult)
        executeDelay = 0
        shouldHold = false
        shouldCallOnPollingStarted = false
        shouldHoldResume = false
        onPollingCompletedReturned = nil
        executeOnPollingStarted = nil
        cancelPollingCallCount = 0
        cancelPollingPaymentMethodType = nil
    }
}

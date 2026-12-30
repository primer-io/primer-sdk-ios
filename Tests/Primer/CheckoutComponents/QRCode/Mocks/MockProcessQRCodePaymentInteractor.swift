//
//  MockProcessQRCodePaymentInteractor.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK

@available(iOS 15.0, *)
final class MockProcessQRCodePaymentInteractor: ProcessQRCodePaymentInteractor {

    // MARK: - Configurable Return Values

    var startPaymentResult: Result<QRCodePaymentData, Error>?
    /// Set to finish the payment at creation instead of returning `startPaymentResult`.
    var completedAtCreation: PaymentResult?
    var pollAndCompleteResult: Result<PaymentResult, Error>?

    // MARK: - Closures for Custom Behavior

    /// Answers the last poll.
    var onPollAndComplete: (() async throws -> PaymentResult)?
    /// Runs while the payment resumes.
    var onResume: (() async throws -> Void)?
    /// Runs before `startPaymentResult` is returned, for example to hold the payment while it is created.
    var onStartPayment: (() async -> Void)?

    // MARK: - Call Tracking

    private(set) var startPaymentCallCount = 0
    private(set) var pollAndCompleteCallCount = 0
    private(set) var cancelPollingCallCount = 0
    private(set) var resumeCallCount = 0

    // MARK: - Captured Parameters

    private(set) var lastPollStatusUrl: URL?
    private(set) var lastPollPaymentId: String?

    // MARK: - ProcessQRCodePaymentInteractor Protocol

    func startPayment() async throws -> CreatedPayment<QRCodePaymentData> {
        startPaymentCallCount += 1
        await onStartPayment?()
        if let completedAtCreation { return .completed(completedAtCreation) }
        guard let result = startPaymentResult else { throw TestError.unknown }
        return try .requiresAction(result.get())
    }

    func pollAndComplete(statusUrl: URL, paymentId: String, onPollingCompleted: @MainActor () throws -> Void) async throws -> PaymentResult {
        pollAndCompleteCallCount += 1
        lastPollStatusUrl = statusUrl
        lastPollPaymentId = paymentId

        let result: PaymentResult
        if let onPollAndComplete {
            result = try await onPollAndComplete()
        } else {
            guard let pollAndCompleteResult else { throw TestError.unknown }
            result = try pollAndCompleteResult.get()
        }
        try await onPollingCompleted()
        resumeCallCount += 1
        try await onResume?()
        return result
    }

    func cancelPolling() {
        cancelPollingCallCount += 1
    }
}

// MARK: - Factory Methods

@available(iOS 15.0, *)
extension MockProcessQRCodePaymentInteractor {

    static func withFullSuccessFlow() -> MockProcessQRCodePaymentInteractor {
        let interactor = MockProcessQRCodePaymentInteractor()
        interactor.startPaymentResult = .success(QRCodeTestData.defaultPaymentData)
        interactor.pollAndCompleteResult = .success(QRCodeTestData.successPaymentResult)
        return interactor
    }
}

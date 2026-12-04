//
//  MockPrimerCheckoutPresenterDelegate.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK

@available(iOS 15.0, *)
final class MockPrimerCheckoutPresenterDelegate: PrimerCheckoutPresenterDelegate {

    private(set) var didCompleteWithSuccessCallCount = 0
    private(set) var capturedSuccessResult: PaymentResult?

    private(set) var didFailWithErrorCallCount = 0
    private(set) var capturedError: PrimerError?
    private(set) var capturedCheckoutData: PrimerCheckoutData?

    private(set) var didDismissCallCount = 0
    private(set) var sessionWasActiveOnDismiss: Bool?

    /// Run inside the failure and dismiss callbacks, as a merchant's own handling would.
    var onDidFail: (() -> Void)?
    var onDidDismiss: (() -> Void)?

    func primerCheckoutPresenterDidCompleteWithSuccess(_ result: PaymentResult) {
        didCompleteWithSuccessCallCount += 1
        capturedSuccessResult = result
    }

    func primerCheckoutPresenterDidFailWithError(_ error: PrimerError, checkoutData: PrimerCheckoutData?) {
        didFailWithErrorCallCount += 1
        capturedError = error
        capturedCheckoutData = checkoutData
        onDidFail?()
    }

    func primerCheckoutPresenterDidDismiss() {
        didDismissCallCount += 1
        sessionWasActiveOnDismiss = Primer.shared.checkoutSessionIsActive()
        onDidDismiss?()
    }

    func reset() {
        didCompleteWithSuccessCallCount = 0
        capturedSuccessResult = nil
        didFailWithErrorCallCount = 0
        capturedError = nil
        didDismissCallCount = 0
        sessionWasActiveOnDismiss = nil
        onDidFail = nil
        onDidDismiss = nil
    }
}

//
//  MockIPay88Presenter.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK

@available(iOS 15.0, *)
@MainActor
final class MockIPay88Presenter: IPay88Presenting {

    var resultOnPresent: IPay88PageResult?
    private(set) var presentedRequests: [IPay88PaymentRequest] = []
    private(set) var dismissCount = 0
    private var onResult: (@MainActor (IPay88PageResult) -> Void)?

    func present(_ request: IPay88PaymentRequest, onResult: @escaping @MainActor (IPay88PageResult) -> Void) {
        presentedRequests.append(request)
        self.onResult = onResult
        resultOnPresent.map(onResult)
    }

    func dismiss() {
        dismissCount += 1
    }

    func finish(with result: IPay88PageResult) {
        onResult?(result)
    }
}

//
//  IPay88Presenting.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

enum IPay88PageResult: Equatable {
    case completed
    case failed(String)
    case cancelled
}

@available(iOS 15.0, *)
@MainActor
protocol IPay88Presenting: AnyObject {
    func present(_ request: IPay88PaymentRequest, onResult: @escaping @MainActor (IPay88PageResult) -> Void)
    func dismiss()
}

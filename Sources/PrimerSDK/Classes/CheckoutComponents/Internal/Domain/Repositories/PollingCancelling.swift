//
//  PollingCancelling.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@available(iOS 15.0, *)
protocol PollingCancelling {
    func cancelPolling(paymentMethodType: String)
    /// Called when a new attempt starts, so a cancel from an earlier one does not stop it.
    func resetCancellation()
}

@available(iOS 15.0, *)
extension PollingCancelling {
    func resetCancellation() {
        // Only a repository that remembers a cancel has something to reset.
    }
}

//
//  PrimerNolPayState.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

/// Nol Pay flow: `phoneNumber` -> `cards` (-> `linking` -> `otp` -> `cards`) -> `paying` -> `success` | `failure`.
/// Starts in `nfcUnavailable` on a device that cannot read nol cards.
struct PrimerNolPayState: Equatable, Sendable {

    enum Step: Equatable, Sendable {
        case nfcUnavailable
        case phoneNumber
        case cards
        case linking
        case otp
        case paying
        case success
        case failure(String)
    }

    var step: Step = .phoneNumber
    var phoneNumber = ""
    var otpCode = ""
    /// Card numbers linked to the phone number.
    var cards: [String] = []
    var isLoading = false
    var errorMessage: String?
}

//
//  PrimerMultibancoState.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

/// Multibanco flow: `ready` -> `submitting` -> `success` | `failure`
struct PrimerMultibancoState: Equatable, Sendable {

    /// When switching on this enum, always include a `default` case to handle future additions.
    enum Status: Equatable, Sendable {
        case ready
        case submitting
        case success
        case failure(String)
    }

    var status: Status = .ready
}

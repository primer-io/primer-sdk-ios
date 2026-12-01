//
//  PrimerRetailOutletsState.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation

/// Retail outlets flow: `idle` -> `loading` -> `outletSelection` -> `submitting` -> `success` | `failure`
struct PrimerRetailOutletsState: Equatable, Sendable {

    /// When switching on this enum, always include a `default` case to handle future additions.
    enum Status: Equatable, Sendable {
        case idle
        case loading
        case outletSelection
        case submitting
        case success
        case failure(String)
    }

    var status: Status = .idle
    var outlets: [RetailOutlet] = []
    var selectedOutlet: RetailOutlet?
}

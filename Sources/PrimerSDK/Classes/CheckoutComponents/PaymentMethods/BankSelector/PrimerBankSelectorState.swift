//
//  PrimerBankSelectorState.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation

/// Bank selector flow: `idle` -> `loading` -> `bankSelection` -> `submitting` -> `redirecting` -> `success` | `failure`
struct PrimerBankSelectorState: Equatable, Sendable {

    /// When switching on this enum, always include a `default` case to handle future additions.
    enum Status: Equatable, Sendable {
        case idle
        case loading
        case bankSelection
        case submitting
        case redirecting
        case success
        case failure(String)
    }

    var status: Status = .idle
    var banks: [BankSelectorBank] = []
    var searchQuery = ""
    var selectedBank: BankSelectorBank?

    var filteredBanks: [BankSelectorBank] {
        searchQuery.isEmpty ? banks : banks.filter { $0.name.localizedStandardContains(searchQuery) }
    }
}

//
//  RetailOutlet.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation

struct RetailOutlet: Equatable, Sendable {
    let id: String
    let name: String
    let iconUrl: URL?
    let isDisabled: Bool
}

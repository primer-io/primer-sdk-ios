//
//  SDUIAccessibilityIdentifier.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

enum SDUIAccessibilityIdentifier {
    private static let prefix = "primer_bdc"

    static func component(id: String?) -> String {
        id.map { "\(prefix)_\($0)" } ?? ""
    }

    static func option(groupID: String?, value: String) -> String {
        groupID.map { "\(prefix)_\($0)_\(value)" } ?? ""
    }
}

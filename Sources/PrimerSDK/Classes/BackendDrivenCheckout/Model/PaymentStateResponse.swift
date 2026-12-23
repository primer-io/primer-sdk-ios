//
//  PaymentStateResponse.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation

struct PaymentStateResponse: Decodable {
    struct RequiredAction: Decodable {}

    let id: String
    let orderId: String?
    let status: String
    let requiredAction: RequiredAction?

    var isPending: Bool { status == "PENDING" }
    var succeeded: Bool { status == "SUCCESS" }
}

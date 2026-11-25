//
//  IPay88PaymentRequest.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

/// What the iPay88 page needs, kept free of the vendor SDK so it can be tested without it.
struct IPay88PaymentRequest: Equatable {
    let merchantCode: String
    let paymentId: String
    let refNo: String
    let amount: String
    let currency: String
    let prodDesc: String
    let userName: String
    let userEmail: String
    let userContact = ""
    let remark: String?
    let lang = "UTF-8"
    let country: String
    let backendPostURL: String
    let actionType: String
}

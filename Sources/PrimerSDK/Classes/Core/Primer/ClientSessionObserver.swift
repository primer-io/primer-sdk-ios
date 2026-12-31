//
//  ClientSessionObserver.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

/// Hears each client-session update the SDK makes mid-checkout. Drop-in and headless set none.
@MainActor
protocol ClientSessionObserver: AnyObject {
    func clientSessionDidUpdate(_ clientSession: PrimerClientSession)
}

//
//  MockClientSessionObserver.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK

@MainActor
final class MockClientSessionObserver: ClientSessionObserver {

    private(set) var updates: [PrimerClientSession] = []

    func clientSessionDidUpdate(_ clientSession: PrimerClientSession) {
        updates.append(clientSession)
    }
}

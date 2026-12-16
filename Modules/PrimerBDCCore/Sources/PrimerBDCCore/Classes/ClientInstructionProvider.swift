//
//  ClientInstructionProvider.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal)
public protocol ClientInstructionProvider {
    func fetchPayInstruction() async throws -> ClientInstruction
    func fetchPayInstruction(paymentInstrumentTokenId: String) async throws -> ClientInstruction
    func fetchSetupFlow() async throws -> SetupFlow
    func fetchSetupState(setupId: String, fingerprint: String?) async throws -> SetupState
    func fetchNextInstruction() async throws -> ClientInstruction
}

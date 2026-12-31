//
//  MockClientSessionActionsModule.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK

@available(iOS 15.0, *)
final class MockClientSessionActionsModule: ClientSessionActionsProtocol {

    // Production code calls this from concurrent tasks; unguarded state here corrupts the heap and crashes the runner.
    private let lock = NSLock()
    private var _selectPaymentMethodError: Error?
    private var _unselectPaymentMethodError: Error?
    private var _dispatchActionsError: Error?
    private var _selectPaymentMethodCalls: [(type: String, network: String?)] = []
    private var _unselectPaymentMethodCallCount = 0
    private var _dispatchActionsCalls: [[ClientSession.Action]] = []
    private var _onSelectPaymentMethod: (() async throws -> Void)?
    private var _onDispatchActions: (([ClientSession.Action]) -> Void)?

    var onDispatchActions: (([ClientSession.Action]) -> Void)? {
        get { synchronized { _onDispatchActions } }
        set { synchronized { _onDispatchActions = newValue } }
    }

    var selectPaymentMethodError: Error? {
        get { synchronized { _selectPaymentMethodError } }
        set { synchronized { _selectPaymentMethodError = newValue } }
    }

    var onSelectPaymentMethod: (() async throws -> Void)? {
        get { synchronized { _onSelectPaymentMethod } }
        set { synchronized { _onSelectPaymentMethod = newValue } }
    }

    var unselectPaymentMethodError: Error? {
        get { synchronized { _unselectPaymentMethodError } }
        set { synchronized { _unselectPaymentMethodError = newValue } }
    }

    var dispatchActionsError: Error? {
        get { synchronized { _dispatchActionsError } }
        set { synchronized { _dispatchActionsError = newValue } }
    }

    var selectPaymentMethodCalls: [(type: String, network: String?)] {
        synchronized { _selectPaymentMethodCalls }
    }

    var unselectPaymentMethodCallCount: Int {
        synchronized { _unselectPaymentMethodCallCount }
    }

    var dispatchActionsCalls: [[ClientSession.Action]] {
        synchronized { _dispatchActionsCalls }
    }

    var lastSelectPaymentMethodCall: (type: String, network: String?)? {
        selectPaymentMethodCalls.last
    }

    var lastDispatchActionsCall: [ClientSession.Action]? {
        dispatchActionsCalls.last
    }

    func reset() {
        synchronized {
            _selectPaymentMethodCalls = []
            _unselectPaymentMethodCallCount = 0
            _dispatchActionsCalls = []
            _selectPaymentMethodError = nil
            _unselectPaymentMethodError = nil
            _dispatchActionsError = nil
            _onSelectPaymentMethod = nil
            _onDispatchActions = nil
        }
    }

    func selectPaymentMethodIfNeeded(_ paymentMethodType: String, cardNetwork: String?) async throws {
        synchronized { _selectPaymentMethodCalls.append((paymentMethodType, cardNetwork)) }
        try await onSelectPaymentMethod?()
        if let selectPaymentMethodError {
            throw selectPaymentMethodError
        }
    }

    func unselectPaymentMethodIfNeeded() async throws {
        synchronized { _unselectPaymentMethodCallCount += 1 }
        if let unselectPaymentMethodError {
            throw unselectPaymentMethodError
        }
    }

    func dispatch(actions: [ClientSession.Action]) async throws {
        synchronized { _dispatchActionsCalls.append(actions) }
        onDispatchActions?(actions)
        if let dispatchActionsError {
            throw dispatchActionsError
        }
    }

    private func synchronized<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}

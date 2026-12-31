//
//  ApplePayShippingSession.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

/// Per-attempt state for Express Checkout's dynamic shipping updates: the merchant's option list, the
/// commit of the selected option (merchant callback, then a forced re-read of the client session, then
/// a check that `order.shipping` matches), and the authorization gate on that commit.
///
/// Kept free of PassKit so the contract is testable on its own and so a second wallet could drive it.
@available(iOS 15.0, *)
@MainActor
final class ApplePayShippingSession: LogReporter {

  /// Where the sheet's shipping options come from.
  enum Mode {
    /// The client session carries a baked-in list; `SELECT_SHIPPING_METHOD` resolves the selection
    /// server-side. This is the pre-Express Checkout behaviour and it always wins when configured.
    case legacy
    /// The merchant app supplies options per address and commits the selection through its own
    /// backend `PATCH`. Primer stores no list.
    case callbacks
    /// No shipping method: the merchant may `PATCH` per address, and the SDK only re-reads the total.
    case addressOnly
  }

  /// These gate a live Apple Pay sheet against a real merchant backend `PATCH`, so a hung backend must
  /// fail the attempt rather than freeze the sheet or silently continue on an uncommitted amount.
  /// Matches web's `SHIPPING_CALLBACK_TIMEOUT_MS` and nests inside Apple's own sheet window.
  nonisolated static let callbackTimeout: TimeInterval = 20

  let mode: Mode
  private(set) var options: [PrimerShippingOption] = []
  private(set) var verifiedCommit: PrimerShippingOption?

  private let addressChangeProvider: () -> ShippingAddressChangeHandler?
  private let optionChangeProvider: () -> ShippingOptionChangeHandler?
  private let refreshConfiguration: () async throws -> Void
  private let currentShipping: () -> ClientSession.Order.ShippingMethod?
  private let timeout: TimeInterval
  private let report: (ExpressCheckoutShippingLog) -> Void
  /// Apple sends the first shipping contact when the sheet opens.
  private var addressSeen = false
  /// A handler can still finish after the sheet closed, and it must not flag a later payment.
  private(set) var isFinished = false

  init(
    mode: Mode,
    addressChangeProvider: @escaping () -> ShippingAddressChangeHandler?,
    optionChangeProvider: @escaping () -> ShippingOptionChangeHandler?,
    refreshConfiguration: @escaping () async throws -> Void = {
      try await PrimerAPIConfigurationModule().refreshSession()
    },
    currentShipping: @escaping () -> ClientSession.Order.ShippingMethod? = {
      PrimerAPIConfigurationModule.apiConfiguration?.clientSession?.order?.shippingMethod
    },
    timeout: TimeInterval = ApplePayShippingSession.callbackTimeout,
    report: @escaping (ExpressCheckoutShippingLog) -> Void = ExpressCheckoutShippingLog.send
  ) {
    self.mode = mode
    self.addressChangeProvider = addressChangeProvider
    self.optionChangeProvider = optionChangeProvider
    self.refreshConfiguration = refreshConfiguration
    self.currentShipping = currentShipping
    self.timeout = timeout
    self.report = report
  }

  /// Resolves the mode from the client session and the registered handlers. A legacy SHIPPING module
  /// always wins. The handlers turn on what the sheet needs, so the Apple Pay shipping options are not read.
  static func resolveMode(
    checkoutModules: [Response.Body.Configuration.CheckoutModule]?,
    hasAddressChangeHandler: Bool,
    hasOptionChangeHandler: Bool
  ) -> Mode {
    guard hasAddressChangeHandler else {
      if hasOptionChangeHandler {
        PrimerLogging.shared.logger.warn(
          message: "onShippingOptionChange is set without onShippingAddressChange, so neither runs. Set both."
        )
      }
      return .legacy
    }

    let hasLegacyShippingModule = checkoutModules?.contains { module in
      guard module.type == "SHIPPING" else { return false }
      let options = module.options as? Response.Body.Configuration.CheckoutModule.ShippingMethodOptions
      return options?.callbackMode != true
    } ?? false
    guard !hasLegacyShippingModule else {
      PrimerLogging.shared.logger.warn(
        message: "The client session has a SHIPPING checkout module, so the shipping handlers do not run."
      )
      return .legacy
    }
    return hasOptionChangeHandler ? .callbacks : .addressOnly
  }

  // MARK: - Sheet events

  /// Asks the merchant for the options available at `address`, re-orders them so the option the
  /// session already holds shows as selected, and eagerly commits the new default.
  ///
  /// Apple calls this when the sheet opens with a shipping contact and on every later address edit, so
  /// it is also the "on sheet open" call the contract asks for.
  func handleShippingAddressChange(_ address: PrimerAddress) async throws {
    guard mode != .legacy else { return }
    // A fresh address makes any prior commit stale, even when the handler then fails.
    verifiedCommit = nil
    let trigger: ExpressCheckoutShippingLog.Trigger = addressSeen ? .addressEdit : .sheetOpen
    addressSeen = true

    let received = try await requestOptions(for: address, trigger: trigger)
    // The merchant may have patched the session for this address, so only the total is re-read.
    guard mode == .callbacks else { return try await refresh() }

    options = received
    moveToFront(currentShipping()?.methodId)

    if let first = options.first {
      try await commit(first, trigger: .defaultOption)
    }
  }

  /// Commits the option the shopper picked, and falls back to the held option when that fails.
  func handleShippingOptionChange(optionId: String?) async throws {
    guard mode == .callbacks else { return }
    // Apple also reports the pre-selected first option when the sheet opens, so only another one is the shopper's.
    let trigger: ExpressCheckoutShippingLog.Trigger = options.first?.id == optionId ? .defaultOption : .shopper
    guard let selected = moveToFront(optionId) else { return }
    do {
      try await commit(selected, trigger: trigger)
    } catch {
      await restoreHeldOption()
      throw error
    }
  }

  /// Apple takes no new total at authorization, so a failed in-sheet commit blocks instead of retrying.
  func requireVerifiedCommit(selectedOptionId: String?) throws {
    guard mode == .callbacks else { return }
    guard let selectedOptionId, verifiedCommit?.id == selectedOptionId else {
      throw handled(primerError: .merchantError(
        message: "Apple Pay authorization was blocked: the shipping option the sheet reported "
          + "(\(selectedOptionId ?? "none")) has no verified commit."
      ))
    }
  }

  /// True when the sheet must show Apple's "cannot deliver to this address" error instead of a list.
  var isAddressUnserviceable: Bool {
    mode == .callbacks && options.isEmpty
  }

  /// Ends the attempt. Steps that settle later log and commit nothing.
  func finish() {
    isFinished = true
  }

  // MARK: - Internals

  private func requestOptions(
    for address: PrimerAddress,
    trigger: ExpressCheckoutShippingLog.Trigger
  ) async throws -> [PrimerShippingOption] {
    guard let handler = addressChangeProvider() else {
      logger.warn(
        message: "Shipping address changed for APPLE_PAY but no onShippingAddressChange handler is "
          + "registered — no shipping options will be shown."
      )
      record(ExpressCheckoutShippingLog(event: .addressChange, trigger: trigger, outcome: .noHandler))
      return []
    }

    return try await runHandler(named: "onShippingAddressChange", event: .addressChange, trigger: trigger) {
      try await handler(PrimerShippingAddressChange(
        paymentMethodType: PrimerPaymentMethodType.applePay.rawValue,
        shippingAddress: address
      ))
    }
  }

  private func commit(_ option: PrimerShippingOption, trigger: ExpressCheckoutShippingLog.Trigger) async throws {
    guard !isFinished else { throw CancellationError() }
    // Dropped up front, not on the way out: from here until the new commit verifies, nothing the
    // session holds describes the amount Apple would charge.
    verifiedCommit = nil

    if let handler = optionChangeProvider() {
      try await runHandler(named: "onShippingOptionChange", event: .optionChange, trigger: trigger) {
        try await handler(PrimerShippingOptionChange(
          paymentMethodType: PrimerPaymentMethodType.applePay.rawValue,
          selectedShippingOption: option
        ))
      }
    } else {
      logger.warn(
        message: "Shipping option selected for APPLE_PAY but no onShippingOptionChange handler is "
          + "registered — the order's shipping amount will not be committed."
      )
      record(ExpressCheckoutShippingLog(event: .optionChange, trigger: trigger, outcome: .noHandler))
    }

    do {
      try await refresh()
    } catch {
      record(ExpressCheckoutShippingLog(event: .commit, trigger: trigger, outcome: .refreshFailed))
      throw error
    }

    let shipping = currentShipping()
    guard shipping?.methodId == option.id, shipping?.amount == option.amount else {
      record(ExpressCheckoutShippingLog(event: .commit, trigger: trigger, outcome: .mismatch))
      throw handled(primerError: .merchantError(
        message: "The merchant's shipping commit did not update order.shipping to match the selected "
          + "option (expected methodId \"\(option.id)\" / amount \(option.amount), got methodId "
          + "\"\(shipping?.methodId ?? "nil")\" / amount \(shipping.map { String($0.amount) } ?? "nil")). "
          + "PATCH /client-session with order.shipping.methodId and order.shipping.amount set to the "
          + "committed option before returning from onShippingOptionChange."
      ))
    }
    verifiedCommit = option
    record(ExpressCheckoutShippingLog(event: .commit, trigger: trigger, outcome: .committed, shippingMethodId: option.id))
  }

  private func record(_ log: ExpressCheckoutShippingLog) {
    guard !isFinished else { return }
    report(log)
  }

  private func refresh() async throws {
    await PrimerDelegateProxy.primerClientSessionWillUpdate()
    try await refreshConfiguration()
    if let configuration = PrimerAPIConfigurationModule.apiConfiguration {
      await PrimerDelegateProxy.primerClientSessionDidUpdate(PrimerClientSession(from: configuration))
    }
  }

  /// Re-verifies the held option after a fresh read, since a failed handler may already have patched.
  private func restoreHeldOption() async {
    guard (try? await refresh()) != nil else { return }
    let held = currentShipping()
    guard let option = options.first(where: { $0.id == held?.methodId && $0.amount == held?.amount })
    else { return }
    moveToFront(option.id)
    verifiedCommit = option
  }

  /// Moves the option matching `methodId` to the front, because Apple shows the first option of a
  /// resent list as selected. Returns the option, or nil when it is not in the current list.
  @discardableResult
  private func moveToFront(_ methodId: String?) -> PrimerShippingOption? {
    guard let methodId, let index = options.firstIndex(where: { $0.id == methodId }) else { return nil }
    if index > 0 {
      options.insert(options.remove(at: index), at: 0)
    }
    return options[0]
  }

  /// Runs a merchant handler under the timeout and reports how it settled. A cancelled attempt reports nothing.
  private func runHandler<T: Sendable>(
    named name: String,
    event: ExpressCheckoutShippingLog.Event,
    trigger: ExpressCheckoutShippingLog.Trigger,
    _ operation: @escaping @Sendable () async throws -> T
  ) async throws -> T {
    let timeoutError = PrimerError.merchantError(
      message: "The \(name) handler did not return within \(Int(timeout))s. Return from it once "
        + "your backend has responded, or the payment attempt fails with nothing charged."
    )
    let start = Date()
    do {
      let result = try await withCallbackTimeout(timeoutError: timeoutError, operation)
      record(ExpressCheckoutShippingLog(
        event: event,
        trigger: trigger,
        outcome: .answered,
        durationMs: start.elapsedMilliseconds,
        optionsCount: (result as? [PrimerShippingOption])?.count
      ))
      return result
    } catch {
      guard !Task.isCancelled, !(error is CancellationError) else { throw error }
      let timedOut = (error as? PrimerError)?.diagnosticsId == timeoutError.diagnosticsId
      record(ExpressCheckoutShippingLog(
        event: event,
        trigger: trigger,
        outcome: timedOut ? .timeout : .failed,
        durationMs: start.elapsedMilliseconds
      ))
      throw error
    }
  }

  private func withCallbackTimeout<T: Sendable>(
    timeoutError: PrimerError,
    _ operation: @escaping @Sendable () async throws -> T
  ) async throws -> T {
    // A task group waits for its children on exit, so it would wait out a handler that ignores cancellation.
    let work = Task { try await operation() }
    let timer = Task { [timeout] in try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000)) }
    defer {
      work.cancel()
      timer.cancel()
    }

    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        Self.resume(OneShotContinuation(continuation), with: work, orTimeout: timer, timeoutError: timeoutError)
      }
    } onCancel: {
      work.cancel()
    }
  }

  /// Resumes with the handler's result, or with `timeoutError` if the timer finishes first.
  private nonisolated static func resume<T: Sendable>(
    _ oneShot: OneShotContinuation<T>,
    with work: Task<T, Error>,
    orTimeout timer: Task<Void, Error>,
    timeoutError: Error
  ) {
    Task { oneShot.resume(with: await work.result) }
    Task {
      guard case .success = await timer.result else { return }
      oneShot.resume(throwing: timeoutError)
    }
  }
}

private extension Date {
  var elapsedMilliseconds: Int { Int(Date().timeIntervalSince(self) * 1000) }
}

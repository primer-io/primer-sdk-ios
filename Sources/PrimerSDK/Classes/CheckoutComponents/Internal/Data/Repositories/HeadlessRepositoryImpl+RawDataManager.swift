//
//  HeadlessRepositoryImpl+RawDataManager.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

@available(iOS 15.0, *)
extension HeadlessRepositoryImpl: @preconcurrency PrimerHeadlessUniversalCheckoutRawDataManagerDelegate {

  func primerRawDataManager(
    _ rawDataManager: PrimerHeadlessUniversalCheckout.RawDataManager,
    dataIsValid isValid: Bool,
    errors: [Error]?
  ) {}

  func primerRawDataManager(
    _ rawDataManager: PrimerHeadlessUniversalCheckout.RawDataManager,
    metadataDidChange metadata: [String: Any]?
  ) {}

  func primerRawDataManager(
    _ rawDataManager: PrimerHeadlessUniversalCheckout.RawDataManager,
    willFetchMetadataForState cardState: PrimerValidationState
  ) {}

  func primerRawDataManager(
    _ rawDataManager: PrimerHeadlessUniversalCheckout.RawDataManager,
    didReceiveMetadata metadata: PrimerPaymentMethodMetadata,
    forState cardState: PrimerValidationState
  ) {
    guard let metadataModel = metadata as? PrimerCardNumberEntryMetadata,
      let cardState = cardState as? PrimerCardNumberEntryState
    else {
      return
    }

    // A late lookup for a number the shopper has since replaced or shortened must not bring back its networks.
    let bin = cardState.cardNumber.prefix(8)
    let currentBin = rawCardData.cardNumber.prefix(8)
    guard bin.hasPrefix(currentBin) || currentBin.hasPrefix(bin), metadataModel.source == .local || bin == currentBin
    else { return }

    // Extract networks following traditional SDK pattern
    let primerNetworks: [PrimerCardNetwork] = if metadataModel.source == .remote,
      let selectable = metadataModel.selectableCardNetworks?.items,
      !selectable.isEmpty {
      selectable
    } else if let preferred = metadataModel.detectedCardNetworks.preferred {
      [preferred]
    } else if let first = metadataModel.detectedCardNetworks.items.first {
      [first]
    } else {
      []
    }

    let filteredNetworks = primerNetworks.filter { $0.displayName != "Unknown" }

    // Convert PrimerCardNetwork to CardNetwork
    let cardNetworks = filteredNetworks.compactMap { CardNetwork(rawValue: $0.network.rawValue) }

    // Only emit if networks changed to avoid duplicate notifications
    if cardNetworks != lastDetectedNetworks {
      lastDetectedNetworks = cardNetworks

      // Emit networks via AsyncStream for SwiftUI consumption
      networkDetectionContinuation.yield(cardNetworks)
    }
  }

  func primerRawDataManager(
    _ rawDataManager: PrimerHeadlessUniversalCheckout.RawDataManager,
    didReceiveBinData binData: PrimerBinData
  ) {
    // Complete BIN data comes from a lookup, which can answer after the number is cleared or shortened.
    guard binData.status != .complete || rawCardData.cardNumber.count >= 8 else { return }
    binDataContinuation.yield(binData)
  }
}

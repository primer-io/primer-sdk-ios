//
//  CardNetworkSelector.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
struct CardNetworkSelector: View {
  let availableNetworks: [CardNetwork]
  @Binding var selectedNetwork: CardNetwork
  let options: PrimerCardFormUIOptions
  let onNetworkSelected: ((CardNetwork) -> Void)?

  var body: some View {
    if availableNetworks.contains(where: { !$0.allowsUserSelection }) {
      DualBadgeDisplay(networks: availableNetworks)
    } else {
      switch options.networkSelectorStyle {
      case .dropdown:
        DropdownCardNetworkSelector(
          availableNetworks: availableNetworks,
          selectedNetwork: $selectedNetwork,
          position: options.networkSelectorPosition,
          onNetworkSelected: onNetworkSelected
        )
      case .inline:
        InlineCardNetworkSelector(
          availableNetworks: availableNetworks,
          selectedNetwork: $selectedNetwork,
          onNetworkSelected: onNetworkSelected
        )
      }
    }
  }
}

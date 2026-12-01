//
//  KlarnaViewAccessibilityTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// The identifiers UI tests select on. A unit test's accessibility tree leaves out scroll view content,
/// so only the header outside the scroll view is checked here.
@available(iOS 15.0, *)
@MainActor
final class KlarnaViewAccessibilityTests: XCTestCase {

    func test_header_keepsItsOwnIdentifiersInsideTheScreenContainer() async {
        // Given
        let checkoutScope = DefaultCheckoutScope(
            clientToken: KlarnaTestData.Constants.mockToken,
            settings: PrimerSettings(),
            navigator: CheckoutNavigator()
        )
        let scope = DefaultKlarnaScope(
            checkoutScope: checkoutScope,
            processKlarnaInteractor: MockProcessKlarnaPaymentInteractor()
        )

        // When
        let identifiers = await SwiftUIRenderProbe.accessibilityElements(of: KlarnaView(scope: scope))
            .compactMap { ($0 as AnyObject).accessibilityIdentifier ?? nil }

        // Then
        XCTAssertTrue(identifiers.contains(AccessibilityIdentifiers.Klarna.container), "\(identifiers)")
        XCTAssertTrue(identifiers.contains(AccessibilityIdentifiers.Common.backButton), "\(identifiers)")
        XCTAssertTrue(identifiers.contains(AccessibilityIdentifiers.Klarna.logo), "\(identifiers)")
    }
}

//
//  ThirdPartyWindowTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import UIKit
import XCTest

@available(iOS 15.0, *)
@MainActor
final class ThirdPartyWindowTests: XCTestCase {

    func test_show_putsTheControllerInAKeyWindow_andHideRemovesIt() throws {
        let sut = ThirdPartyWindow()
        let controller = UIViewController()

        sut.show(controller)
        let window = try XCTUnwrap(controller.view.window)
        XCTAssertFalse(window.isHidden)
        XCTAssertTrue(window.isKeyWindow)

        sut.hide()
        XCTAssertTrue(window.isHidden)
    }
}

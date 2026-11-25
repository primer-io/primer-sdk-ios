//
//  ThirdPartyWindow.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import UIKit

/// Shows a third-party controller full screen in its own window, as the 3DS service does.
@available(iOS 15.0, *)
@MainActor
final class ThirdPartyWindow {

    private var window: UIWindow?

    func show(_ controller: UIViewController) {
        let window = UIApplication.shared.connectedScenes
            .first { $0.activationState == .foregroundActive }
            .flatMap { $0 as? UIWindowScene }
            .map(UIWindow.init(windowScene:)) ?? UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = controller
        window.windowLevel = .normal
        window.makeKeyAndVisible()
        self.window = window
    }

    func hide() {
        window?.isHidden = true
        window = nil
    }
}

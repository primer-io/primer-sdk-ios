//
//  ClosingSheet.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import UIKit

/// A sheet the app closes while it keeps the sheet's controller. The test host never presents a controller,
/// so this one reports `isBeingDismissed` itself and runs the appearance callbacks UIKit runs as a close starts.
final class ClosingSheet: UIViewController {
    private var isClosing = false

    init(content: UIViewController) {
        super.init(nibName: nil, bundle: nil)
        addChild(content)
        view.addSubview(content.view)
        content.view.frame = view.bounds
        content.didMove(toParent: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isBeingDismissed: Bool { isClosing }

    func close() {
        isClosing = true
        beginAppearanceTransition(false, animated: false)
        endAppearanceTransition()
    }
}

//
//  SwiftUIRenderProbe.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
import SwiftUI
import UIKit

/// Hosts a SwiftUI view offscreen and forces a layout pass so its `body` — and the bodies of its
/// children — execute, exercising view code that is otherwise only reachable through rendering.
@available(iOS 15.0, *)
@MainActor
enum SwiftUIRenderProbe {
  @discardableResult
  static func render(_ view: some View, width: CGFloat = 390, height: CGFloat = 844) -> Bool {
    let controller = UIHostingController(rootView: view)
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
    window.rootViewController = controller
    // Make the window visible enough to trigger a render pass, but deliberately do NOT call
    // makeKeyAndVisible(): that hijacks the global key window and can break presentation-based
    // tests that run later in the same process. A visible (non-key) window still evaluates bodies.
    window.isHidden = false
    controller.view.setNeedsLayout()
    controller.view.layoutIfNeeded()
    RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    window.isHidden = true
    window.rootViewController = nil
    return true
  }

  /// Hosts the view as `render` does and reads its accessibility tree. A unit test's tree leaves out scroll view content.
  /// Waits until `isReady`, up to 10 seconds, for a view that changes after its first render.
  static func accessibilityElements(
    of view: some View,
    until isReady: ([NSObject]) -> Bool = { _ in true }
  ) async -> [NSObject] {
    let wasEnabled = AccessibilityRuntime.isEnabled
    AccessibilityRuntime.isEnabled = true
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    let controller = UIHostingController(rootView: view)
    window.rootViewController = controller
    window.isHidden = false
    defer {
      window.isHidden = true
      window.rootViewController = nil
      AccessibilityRuntime.isEnabled = wasEnabled
    }
    let deadline = Date().addingTimeInterval(10)
    var found: [NSObject]
    repeat {
      controller.view.layoutIfNeeded()
      try? await Task.sleep(nanoseconds: 200_000_000)
      controller.view.layoutIfNeeded()
      found = elements(in: controller.view)
    } while !isReady(found) && Date() < deadline
    return found
  }

  private static func elements(in element: NSObject) -> [NSObject] {
    let children = element.accessibilityElements ?? (element as? UIView)?.subviews ?? []
    return [element] + children.compactMap { $0 as? NSObject }.flatMap(elements(in:))
  }
}

/// SwiftUI builds no accessibility tree while the accessibility runtime is off, as on a fresh simulator.
private enum AccessibilityRuntime {
  static var isEnabled: Bool {
    get { symbol("_AXSApplicationAccessibilityEnabled", as: (@convention(c) () -> Bool).self)?() ?? false }
    set { symbol("_AXSApplicationAccessibilitySetEnabled", as: (@convention(c) (Bool) -> Void).self)?(newValue) }
  }

  private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
    dlsym(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), name).map { unsafeBitCast($0, to: type) }
  }
}

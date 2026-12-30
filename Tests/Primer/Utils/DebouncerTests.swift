//
//  DebouncerTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

class DebouncerTests: XCTestCase {

    func testDebounce() {
        let expectation = expectation(description: "Debouncer should debounce multiple calls and only execute the last one")
        let debouncer = Debouncer(delay: 0.2)
        var executedActions = [String]()

        debouncer.debounce {
            executedActions.append("First")
        }
        debouncer.debounce {
            executedActions.append("Second")
        }
        debouncer.debounce {
            executedActions.append("Third")
            expectation.fulfill()
        }

        waitForExpectations(timeout: 0.3) { _ in
            XCTAssertEqual(executedActions, ["Third"], "Debouncer did not debounce correctly")
        }
    }

    func testCancel() {
        let expectation = expectation(description: "Debouncer should cancel the action")
        let debouncer = Debouncer(delay: 0.2)
        var executedActions = [String]()

        debouncer.debounce {
            executedActions.append("First")
        }
        debouncer.debounce {
            executedActions.append("Second")
        }
        debouncer.cancel()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            XCTAssertTrue(executedActions.isEmpty, "Debouncer did not cancel correctly")
            expectation.fulfill()
        }

        waitForExpectations(timeout: 0.4)
    }

    func testExecuteAfterDelay() {
        let expectation = expectation(description: "Debouncer should execute the action after the specified delay")
        let debouncer = Debouncer(delay: 0.2)
        var executedActions = [String]()

        debouncer.debounce {
            executedActions.append("First")
            expectation.fulfill()
        }

        waitForExpectations(timeout: 0.3) { _ in
            XCTAssertEqual(executedActions, ["First"], "Debouncer did not execute the action after the specified delay")
        }
    }

    func test_debounce_fromManyThreadsAtOnce_runsExactlyOneAction() {
        // Given
        let debouncer = Debouncer(delay: 0.1)
        var runs = 0

        // When
        DispatchQueue.concurrentPerform(iterations: 1000) { _ in
            debouncer.debounce { runs += 1 }
        }

        // Then
        let windowPassed = expectation(description: "Debounce window passed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { windowPassed.fulfill() }
        wait(for: [windowPassed], timeout: 1)
        XCTAssertEqual(runs, 1)
    }
}

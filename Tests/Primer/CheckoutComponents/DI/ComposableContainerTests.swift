//
//  ComposableContainerTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
final class ComposableContainerTests: XCTestCase {

    private var savedContainer: ContainerProtocol?

    override func setUp() async throws {
        try await super.setUp()
        savedContainer = await DIContainer.current
        await DIContainer.clearContainer()
    }

    override func tearDown() async throws {
        if let savedContainer {
            await DIContainer.setContainer(savedContainer)
        } else {
            await DIContainer.clearContainer()
        }
        try await super.tearDown()
    }

    // MARK: - Happy Path

    func test_configure_withValidSettings_doesNotThrow() async throws {
        let sut = ComposableContainer(settings: PrimerSettings())

        try await sut.configure()

        let current = await DIContainer.current
        XCTAssertNotNil(current, "Container should be published only after successful configuration")
    }

    // MARK: - Critical Dependency Validation

    func test_configure_registersAllCriticalDependencies_resolvable() async throws {
        let sut = ComposableContainer(settings: PrimerSettings())

        try await sut.configure()

        guard let container = await DIContainer.current else {
            XCTFail("Container should be published after configure")
            return
        }

        // Each critical dependency must be resolvable post-configure; if any
        // factory threw during validation, configure() would have failed.
        _ = try await container.resolve(PrimerSettings.self)
        _ = try await container.resolve(CheckoutComponentsAnalyticsServiceProtocol.self)
        _ = try await container.resolve(CheckoutComponentsAnalyticsInteractorProtocol.self)
        _ = try await container.resolve(ConfigurationService.self)
        _ = try await container.resolve(ValidationService.self)
        _ = try await container.resolve(HeadlessRepository.self)
        _ = try await container.resolve(PaymentMethodMapper.self)
    }

    func test_configure_givesTheHeadlessRepositoryTheAnalyticsInteractor() async throws {
        try await ComposableContainer(settings: PrimerSettings()).configure()
        guard let container = await DIContainer.current else { return XCTFail("Container should be published after configure") }

        let repository = try await container.resolve(HeadlessRepository.self) as? HeadlessRepositoryImpl
        let analytics = try await container.resolve(CheckoutComponentsAnalyticsInteractorProtocol.self)

        let injected = await MainActor.run { repository?.analyticsInteractor }
        XCTAssertTrue(injected === analytics)
    }

    func test_configure_registersARetailOutletsRepositoryPerResolve() async throws {
        try await ComposableContainer(settings: PrimerSettings()).configure()
        guard let container = await DIContainer.current else { return XCTFail("Container should be published after configure") }

        let first = try await container.resolve(RetailOutletsRepository.self)
        let second = try await container.resolve(RetailOutletsRepository.self)

        XCTAssertTrue(first is RetailOutletsRepositoryImpl)
        // Each scope keeps its own, so one checkout's outlet list never pays for another.
        XCTAssertFalse(first === second)
    }

    func test_configure_registersAMultibancoRepository() async throws {
        try await ComposableContainer(settings: PrimerSettings()).configure()
        guard let container = await DIContainer.current else { return XCTFail("Container should be published after configure") }

        let repository = try await container.resolve(MultibancoRepository.self)

        XCTAssertTrue(repository is MultibancoRepositoryImpl)
    }

    // MARK: - Container Publishing Ordering

    func test_configure_beforeCall_doesNotPublishContainer() async {
        _ = ComposableContainer(settings: PrimerSettings())

        let current = await DIContainer.current
        XCTAssertNil(current, "Container should not be published until configure() runs")
    }
}

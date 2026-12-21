//
//  ProcessIPay88PaymentInteractorTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
final class ProcessIPay88PaymentInteractorTests: XCTestCase {

    private var repository: MockIPay88Repository!
    private var clientSessionActions: MockClientSessionActionsModule!
    private var sut: ProcessIPay88PaymentInteractorImpl!

    override func setUp() {
        super.setUp()
        repository = MockIPay88Repository()
        clientSessionActions = MockClientSessionActionsModule()
        sut = ProcessIPay88PaymentInteractorImpl(repository: repository) { [unowned self] in clientSessionActions }
    }

    override func tearDown() {
        sut = nil
        clientSessionActions = nil
        repository = nil
        super.tearDown()
    }

    func test_execute_selectsTheMethodThenShowsThePageAndResumes() async throws {
        let result = try await sut.execute(paymentMethodType: IPay88TestData.type)

        XCTAssertEqual(clientSessionActions.selectPaymentMethodCalls.map(\.type), [IPay88TestData.type])
        XCTAssertEqual(repository.calls, ["createPayment", "showPaymentPage", "resumePayment:resume-token"])
        XCTAssertEqual(result.paymentId, "pay_ipay88")
    }

    func test_execute_paymentTheBackendFinished_returnsItWithoutThePage() async throws {
        let finished = PaymentResult(paymentId: "pay_done", status: .success, paymentMethodType: IPay88TestData.type)
        repository.createPaymentResult = .success(.completed(finished))

        let result = try await sut.execute(paymentMethodType: IPay88TestData.type)

        XCTAssertEqual(result.paymentId, "pay_done")
        XCTAssertEqual(repository.calls, ["createPayment"])
    }

    func test_execute_pageFails_reportsTheCreatedPayment() async {
        repository.showPaymentPageResult = .failure(PrimerError.failedToCreatePayment(paymentMethodType: IPay88TestData.type, description: "Invalid merchant"))

        do {
            _ = try await sut.execute(paymentMethodType: IPay88TestData.type)
            XCTFail("Expected a failure")
        } catch {
            let failure = error as? PaymentFailure
            XCTAssertTrue(failure?.checkoutData === MockIPay88Repository.payment.checkoutData)
            guard case .failedToCreatePayment = failure?.error else { return XCTFail("Expected failedToCreatePayment, got \(error)") }
        }
    }

    func test_execute_shopperCancels_staysACancel() async {
        repository.showPaymentPageResult = .failure(PrimerError.cancelled(paymentMethodType: IPay88TestData.type))

        do {
            _ = try await sut.execute(paymentMethodType: IPay88TestData.type)
            XCTFail("Expected a cancel")
        } catch {
            guard case .cancelled = error as? PrimerError else { return XCTFail("Expected cancelled, got \(error)") }
        }
    }
}

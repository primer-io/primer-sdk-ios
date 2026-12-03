//
//  ProcessFormRedirectPaymentInteractorTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
final class ProcessFormRedirectPaymentInteractorTests: XCTestCase {

    // MARK: - Properties

    private var sut: ProcessFormRedirectPaymentInteractorImpl!
    private var mockRepository: MockFormRedirectRepository!
    private var mockClientSessionActions: MockClientSessionActionsModule!

    // MARK: - Setup / Teardown

    override func setUp() {
        super.setUp()
        mockRepository = MockFormRedirectRepository()
        let clientSessionActions = MockClientSessionActionsModule()
        mockClientSessionActions = clientSessionActions
        sut = ProcessFormRedirectPaymentInteractorImpl(
            formRedirectRepository: mockRepository,
            clientSessionActionsFactory: { clientSessionActions }
        )
    }

    override func tearDown() {
        sut = nil
        mockClientSessionActions = nil
        mockRepository = nil
        super.tearDown()
    }

    // MARK: - BLIK Payment Tests

    func test_execute_blikPayment_callsTokenize() async throws {
        // Given
        let sessionInfo = FormRedirectTestData.blikSessionInfo

        // When
        _ = try await sut.execute(
            paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
            sessionInfo: sessionInfo
        )

        // Then
        XCTAssertEqual(mockRepository.tokenizeCallCount, 1)
        XCTAssertEqual(mockRepository.tokenizePaymentMethodType, FormRedirectTestData.Constants.blikPaymentMethodType)
    }

    func test_execute_blikPayment_passesBlikSessionInfo() async throws {
        // Given
        let sessionInfo = FormRedirectTestData.blikSessionInfo

        // When
        _ = try await sut.execute(
            paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
            sessionInfo: sessionInfo
        )

        // Then
        XCTAssertTrue(mockRepository.tokenizeSessionInfo is BlikSessionInfo)
        if let passedSessionInfo = mockRepository.tokenizeSessionInfo as? BlikSessionInfo {
            XCTAssertEqual(passedSessionInfo.blikCode, FormRedirectTestData.Constants.validBlikCode)
        }
    }

    func test_execute_blikPayment_callsCreatePayment() async throws {
        // Given
        let sessionInfo = FormRedirectTestData.blikSessionInfo
        mockRepository.createPaymentResult = .success(FormRedirectTestData.successPaymentResponse)

        // When
        _ = try await sut.execute(
            paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
            sessionInfo: sessionInfo
        )

        // Then
        XCTAssertEqual(mockRepository.createPaymentCallCount, 1)
        XCTAssertEqual(mockRepository.createPaymentPaymentMethodType, FormRedirectTestData.Constants.blikPaymentMethodType)
        XCTAssertNotNil(mockRepository.createPaymentToken)
    }

    func test_execute_blikPayment_withPendingStatusAndStatusUrl_pollsForCompletion() async throws {
        // Given
        let sessionInfo = FormRedirectTestData.blikSessionInfo
        mockRepository.createPaymentResult = .success(FormRedirectTestData.pendingPaymentResponse)
        mockRepository.resumePaymentResult = .success(FormRedirectTestData.successPaymentResponse)

        // When
        _ = try await sut.execute(
            paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
            sessionInfo: sessionInfo
        )

        // Then
        XCTAssertEqual(mockRepository.pollForCompletionCallCount, 1)
        XCTAssertEqual(mockRepository.pollForCompletionStatusUrl, FormRedirectTestData.Constants.statusUrl)
    }

    func test_execute_blikPayment_withPendingStatusAndStatusUrl_resumesPayment() async throws {
        // Given
        let sessionInfo = FormRedirectTestData.blikSessionInfo
        mockRepository.createPaymentResult = .success(FormRedirectTestData.pendingPaymentResponse)
        mockRepository.resumePaymentResult = .success(FormRedirectTestData.successPaymentResponse)

        // When
        _ = try await sut.execute(
            paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
            sessionInfo: sessionInfo
        )

        // Then
        XCTAssertEqual(mockRepository.resumePaymentCallCount, 1)
        XCTAssertEqual(mockRepository.resumePaymentPaymentId, FormRedirectTestData.Constants.paymentId)
        XCTAssertEqual(mockRepository.resumePaymentResumeToken, FormRedirectTestData.Constants.resumeToken)
        XCTAssertEqual(mockRepository.resumePaymentPaymentMethodType, FormRedirectTestData.Constants.blikPaymentMethodType)
    }

    func test_execute_pendingPayment_endsPollingBeforeTheResume() async throws {
        // Given
        mockRepository.createPaymentResult = .success(FormRedirectTestData.pendingPaymentResponse)
        mockRepository.resumePaymentResult = .success(FormRedirectTestData.successPaymentResponse)
        let repository = mockRepository!
        let pollingEnded = expectation(description: "polling ended")

        // When
        _ = try await sut.execute(
            paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
            sessionInfo: FormRedirectTestData.blikSessionInfo,
            onPollingCompleted: {
                XCTAssertEqual(repository.pollForCompletionCallCount, 1)
                XCTAssertEqual(repository.resumePaymentCallCount, 0)
                pollingEnded.fulfill()
            }
        )

        // Then
        await fulfillment(of: [pollingEnded], timeout: 1)
        XCTAssertEqual(mockRepository.resumePaymentCallCount, 1)
    }

    func test_execute_pendingPayment_whenTheEndOfPollingThrows_doesNotResume() async {
        // Given - the shopper left the wait while the last poll was in flight
        mockRepository.createPaymentResult = .success(FormRedirectTestData.pendingPaymentResponse)
        let type = FormRedirectTestData.Constants.blikPaymentMethodType

        // When / Then
        do {
            _ = try await sut.execute(
                paymentMethodType: type,
                sessionInfo: FormRedirectTestData.blikSessionInfo,
                onPollingCompleted: { throw PrimerError.cancelled(paymentMethodType: type) }
            )
            XCTFail("Expected the cancel to end the payment")
        } catch {
            guard case .cancelled = PaymentFailure(unwrapping: error).error else { return XCTFail("Expected a cancel, got \(error)") }
        }
        XCTAssertEqual(mockRepository.resumePaymentCallCount, 0)
    }

    func test_execute_blikPayment_withPendingStatusAndStatusUrl_callsPollingStartedCallback() async throws {
        // Given
        let sessionInfo = FormRedirectTestData.blikSessionInfo
        mockRepository.createPaymentResult = .success(FormRedirectTestData.pendingPaymentResponse)
        mockRepository.resumePaymentResult = .success(FormRedirectTestData.successPaymentResponse)
        var callbackCalled = false

        // When
        _ = try await sut.execute(
            paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
            sessionInfo: sessionInfo,
            onPollingStarted: {
                callbackCalled = true
            }
        )

        // Then
        XCTAssertTrue(callbackCalled, "onPollingStarted callback should be called when polling begins")
    }

    func test_execute_blikPayment_withSuccessStatus_doesNotCallPollingStartedCallback() async throws {
        // Given
        let sessionInfo = FormRedirectTestData.blikSessionInfo
        mockRepository.createPaymentResult = .success(FormRedirectTestData.successPaymentResponse)
        var callbackCalled = false

        // When
        _ = try await sut.execute(
            paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
            sessionInfo: sessionInfo,
            onPollingStarted: {
                callbackCalled = true
            }
        )

        // Then
        XCTAssertFalse(callbackCalled, "onPollingStarted callback should not be called when payment succeeds immediately")
    }

    func test_execute_blikPayment_withSuccessStatus_doesNotPoll() async throws {
        // Given
        let sessionInfo = FormRedirectTestData.blikSessionInfo
        mockRepository.createPaymentResult = .success(FormRedirectTestData.successPaymentResponse)

        // When
        _ = try await sut.execute(
            paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
            sessionInfo: sessionInfo
        )

        // Then
        XCTAssertEqual(mockRepository.pollForCompletionCallCount, 0)
        XCTAssertEqual(mockRepository.resumePaymentCallCount, 0)
    }

    func test_execute_blikPayment_withPendingStatusWithoutStatusUrl_throwsError() async {
        // Given
        let sessionInfo = FormRedirectTestData.blikSessionInfo
        mockRepository.createPaymentResult = .success(FormRedirectTestData.pendingPaymentResponseWithoutStatusUrl)

        // When / Then
        do {
            _ = try await sut.execute(
                paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
                sessionInfo: sessionInfo
            )
            XCTFail("Expected error to be thrown")
        } catch let error as PrimerError {
            switch error {
            case let .invalidValue(key, _, _, _):
                XCTAssertEqual(key, "statusUrl")
            default:
                XCTFail("Expected invalidValue error, got \(error)")
            }
        } catch {
            XCTFail("Expected PrimerError, got \(error)")
        }

        XCTAssertEqual(mockRepository.pollForCompletionCallCount, 0)
        XCTAssertEqual(mockRepository.resumePaymentCallCount, 0)
    }

    func test_execute_blikPayment_returnsPaymentResult() async throws {
        // Given
        let sessionInfo = FormRedirectTestData.blikSessionInfo
        mockRepository.createPaymentResult = .success(FormRedirectTestData.successPaymentResponse)

        // When
        let result = try await sut.execute(
            paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
            sessionInfo: sessionInfo
        )

        // Then
        XCTAssertEqual(result.status, .success)
        XCTAssertEqual(result.paymentMethodType, FormRedirectTestData.Constants.blikPaymentMethodType)
        XCTAssertEqual(result.paymentId, FormRedirectTestData.Constants.paymentId)
    }

    // MARK: - Error Handling Tests

    func test_execute_tokenizationFails_throwsError() async {
        // Given
        let sessionInfo = FormRedirectTestData.blikSessionInfo
        let expectedError = PrimerError.unknown(message: "Tokenization failed")
        mockRepository.tokenizeResult = .failure(expectedError)

        // When / Then
        do {
            _ = try await sut.execute(
                paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
                sessionInfo: sessionInfo
            )
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertTrue(error is PrimerError)
        }
    }

    func test_execute_createPaymentFails_throwsError() async {
        // Given
        let sessionInfo = FormRedirectTestData.blikSessionInfo
        let expectedError = PrimerError.unknown(message: "Payment creation failed")
        mockRepository.createPaymentResult = .failure(expectedError)

        // When / Then
        do {
            _ = try await sut.execute(
                paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
                sessionInfo: sessionInfo
            )
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertTrue(error is PrimerError)
        }
    }

    func test_execute_paymentStatusFailed_returnsFailedResult() async throws {
        // Given
        mockRepository.createPaymentResult = .success(FormRedirectTestData.failedPaymentResponse)

        // When
        let result = try await sut.execute(
            paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
            sessionInfo: FormRedirectTestData.blikSessionInfo
        )

        // Then
        XCTAssertEqual(result.status, .failed)
        XCTAssertEqual(result.paymentId, FormRedirectTestData.Constants.paymentId)
        XCTAssertEqual(result.paymentMethodType, FormRedirectTestData.Constants.blikPaymentMethodType)
        XCTAssertEqual(mockRepository.pollForCompletionCallCount, 0)
    }

    func test_execute_pollingFails_throwsError() async {
        // Given
        let sessionInfo = FormRedirectTestData.blikSessionInfo
        mockRepository.createPaymentResult = .success(FormRedirectTestData.pendingPaymentResponse)
        let expectedError = PrimerError.unknown(message: "Polling failed")
        mockRepository.pollForCompletionResult = .failure(expectedError)

        // When / Then
        do {
            _ = try await sut.execute(
                paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
                sessionInfo: sessionInfo
            )
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertTrue(error is PrimerError)
        }
    }

    func test_execute_resumeFailsAfterPaymentCreated_attachesCreatedPayment() async {
        // Given
        let created = TestData.createdPayment()
        var pending = FormRedirectTestData.pendingPaymentResponse
        pending.checkoutData = created
        mockRepository.createPaymentResult = .success(pending)
        mockRepository.resumePaymentResult = .failure(
            PrimerError.failedToResumePayment(paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType, description: "timeout")
        )

        // When / Then
        do {
            _ = try await sut.execute(
                paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
                sessionInfo: FormRedirectTestData.blikSessionInfo
            )
            XCTFail("Expected error to be thrown")
        } catch {
            let failure = error as? PaymentFailure
            XCTAssertEqual(failure?.error.errorId, "failed-to-resume-payment")
            XCTAssertTrue(failure?.checkoutData === created)
        }
    }

    func test_execute_resumePaymentFailed_returnsFailedResult() async throws {
        // Given
        mockRepository.createPaymentResult = .success(FormRedirectTestData.pendingPaymentResponse)
        mockRepository.resumePaymentResult = .success(FormRedirectTestData.failedPaymentResponse)

        // When
        let result = try await sut.execute(
            paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
            sessionInfo: FormRedirectTestData.blikSessionInfo
        )

        // Then
        XCTAssertEqual(result.status, .failed)
        XCTAssertEqual(result.paymentId, FormRedirectTestData.Constants.paymentId)
        XCTAssertEqual(result.paymentMethodType, FormRedirectTestData.Constants.blikPaymentMethodType)
    }

    func test_execute_resumePaymentStillPending_returnsPendingResult() async throws {
        // Given
        mockRepository.createPaymentResult = .success(FormRedirectTestData.pendingPaymentResponse)
        mockRepository.resumePaymentResult = .success(FormRedirectTestData.pendingPaymentResponse)

        // When
        let result = try await sut.execute(
            paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
            sessionInfo: FormRedirectTestData.blikSessionInfo
        )

        // Then
        XCTAssertEqual(result.status, .pending)
        XCTAssertEqual(result.paymentId, FormRedirectTestData.Constants.paymentId)
        XCTAssertEqual(result.paymentMethodType, FormRedirectTestData.Constants.blikPaymentMethodType)
    }

    func test_execute_mbwayResumePaymentStillPending_returnsPendingResult() async throws {
        // Given
        mockRepository.createPaymentResult = .success(FormRedirectTestData.pendingPaymentResponse)
        mockRepository.resumePaymentResult = .success(FormRedirectTestData.pendingPaymentResponse)

        // When
        let result = try await sut.execute(
            paymentMethodType: FormRedirectTestData.Constants.mbwayPaymentMethodType,
            sessionInfo: FormRedirectTestData.mbwaySessionInfo
        )

        // Then
        XCTAssertEqual(result.status, .pending)
        XCTAssertEqual(result.paymentId, FormRedirectTestData.Constants.paymentId)
        XCTAssertEqual(result.paymentMethodType, FormRedirectTestData.Constants.mbwayPaymentMethodType)
    }

    // MARK: - Tokenization Nil Token Tests

    func test_execute_tokenizationReturnsNilToken_throwsInvalidValueError() async {
        // Given
        let sessionInfo = FormRedirectTestData.blikSessionInfo
        let tokenDataWithNilToken = PrimerPaymentMethodTokenData(
            analyticsId: "analytics_123",
            id: FormRedirectTestData.Constants.paymentId,
            isVaulted: false,
            isAlreadyVaulted: false,
            paymentInstrumentType: .offSession,
            paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
            paymentInstrumentData: nil,
            threeDSecureAuthentication: nil,
            token: nil,
            tokenType: .singleUse,
            vaultData: nil
        )
        mockRepository.tokenizeResult = .success(
            FormRedirectTokenizationResponse(tokenData: tokenDataWithNilToken)
        )

        // When / Then
        do {
            _ = try await sut.execute(
                paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
                sessionInfo: sessionInfo
            )
            XCTFail("Expected error to be thrown")
        } catch let error as PrimerError {
            switch error {
            case let .invalidValue(key, _, _, _):
                XCTAssertEqual(key, "token")
            default:
                XCTFail("Expected invalidValue error for nil token, got \(error)")
            }
        } catch {
            XCTFail("Expected PrimerError, got \(error)")
        }

        XCTAssertEqual(mockRepository.createPaymentCallCount, 0)
    }

    func test_execute_selectsMethodWithoutNetwork() async throws {
        _ = try await sut.execute(
            paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
            sessionInfo: FormRedirectTestData.blikSessionInfo
        )

        XCTAssertEqual(
            mockClientSessionActions.selectPaymentMethodCalls.map(\.type),
            [FormRedirectTestData.Constants.blikPaymentMethodType]
        )
        XCTAssertEqual(mockClientSessionActions.selectPaymentMethodCalls.map(\.network), [nil])
    }

    func test_execute_selectFails_doesNotTokenizeOrCreateThePayment() async {
        mockClientSessionActions.selectPaymentMethodError = TestError.networkFailure

        do {
            _ = try await sut.execute(
                paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
                sessionInfo: FormRedirectTestData.blikSessionInfo
            )
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertEqual(error as? TestError, .networkFailure)
            XCTAssertEqual(mockRepository.tokenizeCallCount, 0)
            XCTAssertEqual(mockRepository.createPaymentCallCount, 0)
        }
    }

    // MARK: - Cancel Polling Tests

    func test_cancelPolling_delegatesToRepository() {
        sut.cancelPolling(paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType)

        XCTAssertEqual(mockRepository.cancelPollingCallCount, 1)
        if case let .cancelled(paymentMethodType, _) = mockRepository.cancelPollingError {
            XCTAssertEqual(paymentMethodType, FormRedirectTestData.Constants.blikPaymentMethodType)
        } else {
            XCTFail("Expected cancelled error")
        }
    }
}

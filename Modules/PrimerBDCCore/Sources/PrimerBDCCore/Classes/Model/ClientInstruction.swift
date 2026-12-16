//
//  ClientInstruction.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerFoundation

@_spi(PrimerInternal)
public enum ClientInstruction {
    case wait(delayMilliseconds: Int)
    case execute(delayMilliseconds: Int, schema: CodableValue, parameters: CodableValue, currentAttempt: CurrentAttemptDataResponse?)
    case end(outcome: CheckoutOutcome?, payment: PaymentInfo?)
}

@_spi(PrimerInternal)
public struct CurrentAttemptDataResponse: Codable {
    let id: String
    let paymentInstrumentTokenId: String?
    let paymentId: String?
    let approvalStatus: String?
}

@_spi(PrimerInternal)
public enum SetupInstruction {
    case wait
    case execute(screen: CodableValue)
    case setupComplete(token: String)
    case ended(reason: SetupEndedReason)
}

@_spi(PrimerInternal)
public enum SetupEndedReason: String, Sendable {
    case deadline = "DEADLINE"
    case failed = "FAILED"
    case outdated = "OUTDATED"

    public var startsAgain: Bool {
        switch self {
        case .deadline, .outdated: true
        case .failed: false
        }
    }
}

@_spi(PrimerInternal)
public struct SetupEnded: Error, Equatable {
    public let reason: SetupEndedReason
    public init(reason: SetupEndedReason) { self.reason = reason }
}

@_spi(PrimerInternal)
public struct SetupState {
    public let instruction: SetupInstruction
    public let nextPoll: NextPoll
    public let pollDelayMilliseconds: Int
    public let parameters: CodableValue?
    public let fingerprint: String?

    public init(
        instruction: SetupInstruction,
        nextPoll: NextPoll,
        pollDelayMilliseconds: Int = 0,
        parameters: CodableValue? = nil,
        fingerprint: String? = nil
    ) {
        self.instruction = instruction
        self.nextPoll = nextPoll
        self.pollDelayMilliseconds = pollDelayMilliseconds
        self.parameters = parameters
        self.fingerprint = fingerprint
    }
}

@_spi(PrimerInternal)
public enum NextPoll: String, SingleValueContained {
    case interval = "INTERVAL"
    case suspend = "SUSPEND"
}

@_spi(PrimerInternal)
public struct SetupFlow {
    public let instruction: SetupInstruction
    public let parameters: CodableValue
    public let setupId: String
    public let nextPoll: NextPoll
    public let pollDelayMilliseconds: Int
    public let fingerprint: String?

    public init(
        instruction: SetupInstruction,
        parameters: CodableValue,
        setupId: String,
        nextPoll: NextPoll,
        pollDelayMilliseconds: Int = 0,
        fingerprint: String?
    ) {
        self.instruction = instruction
        self.parameters = parameters
        self.setupId = setupId
        self.nextPoll = nextPoll
        self.pollDelayMilliseconds = pollDelayMilliseconds
        self.fingerprint = fingerprint
    }
}

public enum CheckoutOutcome {
    case complete
    case failure
    case determineFromPaymentStatus
}

public struct PaymentInfo: Equatable {
    public let id: String?
    public let orderId: String?
    public let status: String

    public init(id: String?, orderId: String?, status: String) {
        self.id = id
        self.orderId = orderId
        self.status = status
    }
}

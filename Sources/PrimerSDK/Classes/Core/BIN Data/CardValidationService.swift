//
//  CardValidationService.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerNetworking

protocol CardValidationService {
    func validateCardNetworks(withCardNumber cardNumber: String)
    func createValidationMetadata(networks: [CardNetwork], source: PrimerCardValidationSource) -> PrimerCardNumberEntryMetadata
    func cachedMetadata(forCardNumber cardNumber: String) -> PrimerCardNumberEntryMetadata?
    func remoteMetadata(forCardNumber cardNumber: String) async -> PrimerCardNumberEntryMetadata?
}

final class DefaultCardValidationService: CardValidationService, LogReporter {
    static let maximumBinLength = 8

    private var delegate: PrimerHeadlessUniversalCheckoutRawDataManagerDelegate? {
        rawDataManager.delegate
    }

    private let apiClient: PrimerAPIClientBINDataProtocol

    private let debouncer: Debouncer

    private let rawDataManager: PrimerHeadlessUniversalCheckout.RawDataManager

    private let allowedCardNetworks: [CardNetwork]

    // Validation runs on several threads at once, so each check-and-set of these fields is one locked step.
    private let lock = NSLock()
    private var mostRecentCardNumber: String?
    private var lastAnalyticsEventTime: Date?
    private var lastValidatedCardNumber: String?
    private var fetchBinDataTask: CancellableTask<Response.Body.Bin.Data>?

    // MARK: Thread‐safe metadata cache

    private let metadataCacheQueue = DispatchQueue(label: "com.primer.cardValidationService.metadataCacheQueue", attributes: .concurrent)
    private var metadataCacheBacking: [String: PrimerCardNumberEntryMetadata] = [:]
    private var binDataCacheBacking: [String: PrimerBinData] = [:]

    private func getCachedMetadata(for key: String) -> PrimerCardNumberEntryMetadata? {
        metadataCacheQueue.sync {
            metadataCacheBacking[key]
        }
    }

    private func setCachedMetadata(_ metadata: PrimerCardNumberEntryMetadata, for key: String) {
        metadataCacheQueue.async(flags: .barrier) {
            self.metadataCacheBacking[key] = metadata
        }
    }

    private func getCachedBinData(for key: String) -> PrimerBinData? {
        metadataCacheQueue.sync {
            binDataCacheBacking[key]
        }
    }

    private func setCachedBinData(_ binData: PrimerBinData, for key: String) {
        metadataCacheQueue.async(flags: .barrier) {
            self.binDataCacheBacking[key] = binData
        }
    }

    init(
        rawDataManager: PrimerHeadlessUniversalCheckout.RawDataManager,
        allowedCardNetworks: [CardNetwork] = [CardNetwork].allowedCardNetworks,
        apiClient: PrimerAPIClientBINDataProtocol = PrimerAPIClient(),
        debouncer: Debouncer = .init(delay: 0.35)
    ) {
        self.rawDataManager = rawDataManager
        self.allowedCardNetworks = allowedCardNetworks
        self.apiClient = apiClient
        self.debouncer = debouncer
    }

    func cachedMetadata(forCardNumber cardNumber: String) -> PrimerCardNumberEntryMetadata? {
        getCachedMetadata(for: binKey(for: cardNumber.withoutWhiteSpace))
    }

    func remoteMetadata(forCardNumber cardNumber: String) async -> PrimerCardNumberEntryMetadata? {
        let bin = binKey(for: cardNumber.withoutWhiteSpace)
        if let cached = getCachedMetadata(for: bin) {
            return cached
        }

        guard let token = PrimerAPIConfigurationModule.decodedJWTToken,
              let response = try? await apiClient.fetchBinData(clientToken: token, bin: bin),
              !response.binData.isEmpty
        else { return nil }

        let (metadata, binData) = remoteResult(from: response)
        setCachedMetadata(metadata, for: bin)
        setCachedBinData(binData, for: bin)
        return metadata
    }

    private func binKey(for cardNumber: String) -> String {
        String(cardNumber.prefix(Self.maximumBinLength))
    }

    // MARK: Core Validation

    func validateCardNetworks(withCardNumber cardNumber: String) {
        let sanitizedCardNumber = cardNumber.withoutWhiteSpace
        let cardState = PrimerCardNumberEntryState(cardNumber: sanitizedCardNumber)

        let bin = String(sanitizedCardNumber.prefix(Self.maximumBinLength))

        let isSameBin = lock.withLock {
            if let mostRecent = mostRecentCardNumber,
               mostRecent.prefix(Self.maximumBinLength) == bin {
                return true
            }
            mostRecentCardNumber = sanitizedCardNumber
            lastValidatedCardNumber = nil
            return false
        }

        if isSameBin {
            if let cached = getCachedMetadata(for: bin) {
                handle(cardMetadata: cached, forCardState: cardState)
            }
            if let cachedBin = getCachedBinData(for: bin) {
                delegate?.primerRawDataManager?(rawDataManager, didReceiveBinData: cachedBin)
            }
            return
        }

        if sanitizedCardNumber.count < Self.maximumBinLength {
            useLocalValidation(withCardState: cardState, isFallback: false)
            return
        }

        debouncer.debounce { [weak self] in
            self?.useRemoteValidation(withCardState: cardState)
        }
    }

    private func useRemoteValidation(withCardState cardState: PrimerCardNumberEntryState) {
        delegate?.primerRawDataManager?(
            rawDataManager,
            willFetchMetadataForState: cardState
        )

        let cacheKey = binKey(for: cardState.cardNumber)
        if let cached = getCachedMetadata(for: cacheKey) {
            handle(cardMetadata: cached, forCardState: cardState)
            if let cachedBin = getCachedBinData(for: cacheKey) {
                delegate?.primerRawDataManager?(rawDataManager, didReceiveBinData: cachedBin)
            }
            return
        }

        Task { @MainActor in
            do {
                let result = try await fetchBinData(cardState.cardNumber)
                guard !result.binData.isEmpty else {
                    useLocalValidation(withCardState: cardState, isFallback: true)
                    return
                }

                let (metadata, binData) = remoteResult(from: result)

                handle(cardMetadata: metadata, forCardState: cardState)

                setCachedBinData(binData, for: binKey(for: cardState.cardNumber))
                delegate?.primerRawDataManager?(rawDataManager, didReceiveBinData: binData)
            } catch {
                sendEvent(forError: error)
                logger.warn(message: "Remote card validation failed: \(error.localizedDescription)")
                useLocalValidation(withCardState: cardState, isFallback: true)
            }
        }
    }

    private func useLocalValidation(withCardState cardState: PrimerCardNumberEntryState, isFallback: Bool) {
        // Only build the network if there's actually a card number
        let networks: [CardNetwork] = cardState.cardNumber.isEmpty ? [] : [CardNetwork(cardNumber: cardState.cardNumber)]
        let metadata = createValidationMetadata(
            networks: networks,
            source: isFallback ? .localFallback : .local
        )

        if cardState.cardNumber.count >= Self.maximumBinLength {
            let logMessage = """
            Local validation was used where remote validation \
            would have been preferred (max BIN length exceeded).
            """
            logger.warn(message: logMessage)
            let event = Analytics.Event.message(
                message: logMessage,
                messageType: .other,
                severity: .warning
            )
            Analytics.Service.fire(event: event)
        }

        delegate?.primerRawDataManager?(
            rawDataManager,
            didReceiveMetadata: metadata,
            forState: cardState
        )

        let localNetworks = networks.map(PrimerCardNetwork.init(network:))
        let binData = buildBinData(from: localNetworks, firstDigits: nil, status: .partial)
        delegate?.primerRawDataManager?(rawDataManager, didReceiveBinData: binData)

        if isFallback {
            Task {
                try? await rawDataManager.validateRawData(withCardNetworksMetadata: metadata)
            }
        }
    }

    private func handle(cardMetadata: PrimerCardNumberEntryMetadata, forCardState cardState: PrimerCardNumberEntryState) {
        setCachedMetadata(cardMetadata, for: binKey(for: cardState.cardNumber))

        let trackable = cardMetadata.selectableCardNetworks ?? cardMetadata.detectedCardNetworks
        sendEvent(forNetworks: trackable.items, source: cardMetadata.source)

        delegate?.primerRawDataManager?(
            rawDataManager,
            didReceiveMetadata: cardMetadata,
            forState: cardState
        )

        let isNewNumber = lock.withLock {
            guard lastValidatedCardNumber != cardState.cardNumber else { return false }
            lastValidatedCardNumber = cardState.cardNumber
            return true
        }
        guard isNewNumber else { return }

        Task {
            try? await self.rawDataManager.validateRawData(withCardNetworksMetadata: cardMetadata)
        }
    }

    private func remoteResult(from response: Response.Body.Bin.Data) -> (metadata: PrimerCardNumberEntryMetadata, binData: PrimerBinData) {
        let enrichedNetworks = response.binData.compactMap { item -> PrimerCardNetwork? in
            guard let networkStr = item.network else { return nil }
            let cardNetwork = CardNetwork(cardNetworkStr: networkStr)
            return PrimerCardNetwork(
                displayName: item.displayName ?? cardNetwork.displayName,
                network: cardNetwork,
                issuerCountryCode: item.issuerCountryCode,
                issuerName: item.issuerName,
                accountFundingType: item.accountFundingType,
                prepaidReloadableIndicator: item.prepaidReloadableIndicator,
                productUsageType: item.productUsageType,
                productCode: item.productCode,
                productName: item.productName,
                issuerCurrencyCode: item.issuerCurrencyCode,
                regionalRestriction: item.regionalRestriction,
                accountNumberType: item.accountNumberType
            )
        }

        let networks = enrichedNetworks.map(\.network)
        let metadata = createValidationMetadata(networks: networks, source: .remote, enrichedNetworks: enrichedNetworks)

        // The metadata's order is the merchant's, whatever order the server sent
        let binData = buildBinData(from: metadata.detectedCardNetworks.items, firstDigits: response.firstDigits, status: .complete)
        return (metadata, binData)
    }

    private func buildBinData(from networks: [PrimerCardNetwork], firstDigits: String?, status: PrimerBinDataStatus) -> PrimerBinData {
        let preferred = networks.first(where: \.allowed)
        let alternatives = networks.filter { $0 !== preferred }
        return PrimerBinData(
            preferred: preferred,
            alternatives: alternatives,
            status: status,
            firstDigits: firstDigits
        )
    }

    // MARK: Model generation

    func createValidationMetadata(
        networks: [CardNetwork],
        source: PrimerCardValidationSource
    ) -> PrimerCardNumberEntryMetadata {
        createValidationMetadata(networks: networks, source: source, enrichedNetworks: nil)
    }

    private func createValidationMetadata(
        networks: [CardNetwork],
        source: PrimerCardValidationSource,
        enrichedNetworks: [PrimerCardNetwork]?
    ) -> PrimerCardNumberEntryMetadata
    {
        let selectable: [PrimerCardNetwork]
        let detected: [PrimerCardNetwork]

        if let enrichedNetworks {
            selectable = allowedCardNetworks.compactMap { allowed in
                enrichedNetworks.first { $0.network == allowed }
            }
            let unallowed = enrichedNetworks.filter { !allowedCardNetworks.contains($0.network) }
            detected = selectable + unallowed
        } else {
            selectable = allowedCardNetworks
                .filter(networks.contains)
                .map(PrimerCardNetwork.init(network:))

            detected = selectable + networks.filter { !allowedCardNetworks.contains($0) }
                .map(PrimerCardNetwork.init(network:))
        }

        let containsDisallowedNetwork = networks.contains(where: [CardNetwork].selectionDisallowedCardNetworks.contains)

        return .init(
            source: source,
            selectableCardNetworks: selectable.isEmpty ? nil : selectable,
            detectedCardNetworks: detected,
            autoSelectedCardNetwork: containsDisallowedNetwork && selectable.count > 1 ? selectable.first : nil
        )
    }

    // MARK: Analytics

    private func sendEvent(forNetworks networks: [PrimerCardNetwork], source: PrimerCardValidationSource) {
        // Throttle analytics events to prevent queue backup during rapid validation
        let now = Date()
        let isThrottled = lock.withLock {
            if let lastEventTime = lastAnalyticsEventTime,
               now.timeIntervalSince(lastEventTime) < 1.0 {
                return true
            }
            lastAnalyticsEventTime = now
            return false
        }
        guard !isThrottled else { return }

        let event = Analytics.Event.ui(
            action: .view,
            context: .init(cardNetworks: networks.map(\.network.rawValue)),
            extra: "Source = \(source.rawValue)",
            objectType: .list,
            objectId: .cardNetwork,
            objectClass: String(describing: CardNetwork.self),
            place: .cardForm
        )
        Analytics.Service.fire(event: event)
    }

    private func sendEvent(forError error: Error) {
        let event = Analytics.Event.message(
            message: "Failed to remotely validate card network: \(error.localizedDescription)",
            messageType: .error,
            severity: .error
        )
        Analytics.Service.fire(event: event)
    }

    // MARK: API Logic

    private func fetchBinData(_ cardNumber: String) async throws -> Response.Body.Bin.Data {
        let bin = String(cardNumber.prefix(Self.maximumBinLength))
        guard let token = PrimerAPIConfigurationModule.decodedJWTToken else {
            throw PrimerError.invalidClientToken()
        }

        let task = CancellableTask {
            try await self.apiClient.fetchBinData(clientToken: token, bin: bin)
        }
        let superseded = lock.withLock {
            let current = fetchBinDataTask
            fetchBinDataTask = task
            return current
        }
        await superseded?.cancel(with: handled(primerError: .unknown()))

        defer {
            // A newer lookup may already own the field
            lock.withLock { if fetchBinDataTask === task { fetchBinDataTask = nil } }
        }

        return try await task.wait()
    }
}

import Foundation

public struct AIProcessingEnvelope<Payload: Encodable & Sendable>: Encodable, Sendable {
    public let contractVersion: String
    public let feature: String
    public let data: Payload

    public init(contractVersion: String, feature: String, data: Payload) {
        self.contractVersion = contractVersion
        self.feature = feature
        self.data = data
    }

    public func encodedJSONString() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting.insert(.sortedKeys)
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
}

public struct PostProcessingSourceData: Codable, Equatable, Sendable {
    public let transcript: String
    public let contextSummary: String
    public let vocabulary: [String]
    public var corrections: [VocabularyCorrection]? = nil
    /// What an earlier cleanup of this transcript left out. Only a chunk
    /// asked about again has it.
    public var missingItems: [String]? = nil

    public init(
        transcript: String,
        contextSummary: String,
        vocabulary: [String],
        corrections: [VocabularyCorrection]? = nil,
        missingItems: [String]? = nil
    ) {
        self.transcript = transcript
        self.contextSummary = contextSummary
        self.vocabulary = vocabulary
        self.corrections = corrections
        self.missingItems = missingItems
    }
}

/// One explicit mishearing correction from custom vocabulary:
/// `heard -> correct`.
public struct VocabularyCorrection: Codable, Equatable, Sendable {
    public let heard: String
    public let correct: String

    public init(heard: String, correct: String) {
        self.heard = heard
        self.correct = correct
    }
}

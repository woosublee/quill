import Foundation

/// The JSON Schema of a summary reply, the shape `MeetingSummaryStrictDecoder`
/// accepts, for a local model whose engine can hold it to a schema: the Mac's
/// llama-server and the iPhone's LiteRT-LM (#611, #1066). Its key order is
/// fixed, because the engines write keys in schema order, which follows the
/// order the prompt shows. `maxItems` stops a list that repeats itself before
/// it uses up the response room (#1050).
public enum MeetingSummaryResponseSchema {
    /// Any text that isn't empty.
    public static let prose = #"{"type":"string","minLength":1}"#

    /// - Parameter prose: the schema of each generated text. Source quotes
    ///   are never constrained.
    /// - Parameter limitsOverviewQuotes: stops the overview's quotes at the
    ///   two the prompt allows. A small model can otherwise go on in that
    ///   list until the response room runs out (#1068).
    /// - Parameter onlyOverview: keeps every list empty, for a prompt that
    ///   `asksOnlyForOverview`.
    public static func json(
        prose: String = Self.prose, limitsOverviewQuotes: Bool = false, onlyOverview: Bool = false
    ) -> String {
        let quoteLimit = limitsOverviewQuotes ? #""maxItems":2,"# : ""
        let itemLimit = onlyOverview ? 0 : MeetingSummaryDraftContentV2.listItemLimit
        return #"{"type":"object","additionalProperties":false,"required":["overview","keyPoints","decisions","actionItems","openQuestions"],"properties":{"overview":{"type":"object","additionalProperties":false,"required":["text","sourceQuotes"],"properties":{"text":\#(prose),"sourceQuotes":{"type":"array",\#(quoteLimit)"items":{"type":"string"}}}},"keyPoints":{"type":"array","maxItems":\#(itemLimit),"items":{"type":"object","additionalProperties":false,"required":["text","sourceQuote"],"properties":{"text":\#(prose),"sourceQuote":{"type":["string","null"]}}}},"decisions":{"type":"array","maxItems":\#(itemLimit),"items":{"type":"object","additionalProperties":false,"required":["text","sourceQuote"],"properties":{"text":\#(prose),"sourceQuote":{"type":["string","null"]}}}},"actionItems":{"type":"array","maxItems":\#(itemLimit),"items":{"type":"object","additionalProperties":false,"required":["task","owner","dueDate","sourceQuote"],"properties":{"task":\#(prose),"owner":{"type":["string","null"]},"dueDate":{"type":["string","null"]},"sourceQuote":{"type":["string","null"]}}}},"openQuestions":{"type":"array","maxItems":\#(itemLimit),"items":{"type":"object","additionalProperties":false,"required":["text","sourceQuote"],"properties":{"text":\#(prose),"sourceQuote":{"type":["string","null"]}}}}}}"#
    }
}

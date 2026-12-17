import Testing
@testable import NotchAnswerCore

@Suite("AnswerResult decoding")
struct AnswerResultTests {
    @Test func decodesValidJSON() throws {
        let result = try #require(AnswerResult.parse(#"{"answer":"TRUE","confidence":"high"}"#))
        #expect(result == AnswerResult(answer: "TRUE", confidence: .high))
    }

    @Test func toleratesWhitespaceAndFences() throws {
        let raw = """

           ```json
           {
             "answer" :   "b" ,
             "confidence":"Medium"
           }
           ```

        """
        let result = try #require(AnswerResult.parse(raw))
        #expect(result.answer == "B")
        #expect(result.confidence == .medium)
    }

    @Test func toleratesSurroundingProse() throws {
        let result = try #require(AnswerResult.parse(#"Sure! {"answer": "no", "confidence": "low"} Hope that helps."#))
        #expect(result == AnswerResult(answer: "NO", confidence: .low))
    }

    @Test func unknownOrMissingConfidenceBecomesLow() throws {
        #expect(AnswerResult.parse(#"{"answer":"YES","confidence":"certain"}"#)?.confidence == .low)
        #expect(AnswerResult.parse(#"{"answer":"YES"}"#)?.confidence == .low)
    }

    @Test func nonStringAnswersAreAccepted() throws {
        #expect(AnswerResult.parse(#"{"answer":true,"confidence":"high"}"#)?.answer == "TRUE")
        #expect(AnswerResult.parse(#"{"answer":42,"confidence":"high"}"#)?.answer == "42")
    }

    @Test func malformedJSONStillYieldsAnswerField() throws {
        // Truncated by a token limit.
        let result = try #require(AnswerResult.parse(#"{"answer": "FALSE", "confidence": "hi"#))
        #expect(result.answer == "FALSE")
    }

    @Test func bareShortAnswerFallsBack() throws {
        let result = try #require(AnswerResult.parse("  true.  "))
        #expect(result == AnswerResult(answer: "TRUE", confidence: .low))
    }

    @Test func garbageReturnsNil() {
        #expect(AnswerResult.parse("") == nil)
        #expect(AnswerResult.parse("   ") == nil)
        #expect(AnswerResult.parse("{ not json at all }") == nil)
        #expect(AnswerResult.parse("I think the answer depends on many different factors here") == nil)
        #expect(AnswerResult.parse(#"{"answer":"","confidence":"high"}"#) == nil)
    }

    @Test(arguments: [
        ("(c)", "C"), ("d)", "D"), ("a.", "A"), ("Answer: B", "B"), ("B) Paris", "B"),
        ("yes", "YES"), ("False!", "FALSE"), ("\"No\"", "NO"),
        ("Mount   Everest", "Mount Everest"), ("one two three four five", "one two three"),
    ])
    func normalisesBadgeText(input: String, expected: String) {
        #expect(AnswerResult.normalize(input) == expected)
    }
}

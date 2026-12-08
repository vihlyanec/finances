@testable import FinanceApp
import Foundation
import Testing

private func readAnswer(
    _ body: String, mediaType: String = "text/event-stream; charset=utf-8",
    requestID: String = "req_local_example"
) async throws -> String {
    let response = try #require(HTTPURLResponse(
        url: URL(string: "https://example.invalid")!, statusCode: 200, httpVersion: nil,
        headerFields: ["Content-Type": mediaType, "x-request-id": requestID]
    ))
    let bytes = AsyncStream<UInt8> { continuation in
        for byte in body.utf8 {
            continuation.yield(byte)
        }
        continuation.finish()
    }
    return try await ChatGPTResponses.consume(bytes, response: response) { _ in }
}

@Test func chatAcceptsNamedFramesAndIgnoresUnrelatedStreamPayloads() async throws {
    let stream = """
        : comment

        data:

        event: ping
        data: heartbeat

        event: response.progress
        data: {"delta":{"kind":"metadata"},"response":"opaque"}

        event: response.output_text.delta
        data: {"delta":"Черновик"}

        event: response.completed
        data: {"response":{"output":[
        data: {"type":"other","content":{"shape":"different"}},
        data: {"type":"message","content":[{"type":"output_text","text":"Готово"}]}]}}


        """
    let answer = try await readAnswer(stream.replacingOccurrences(of: "\n", with: "\r\n"))
    #expect(answer == "Готово")
}

@Test func chatAcceptsCompletedJSONAndReportsIncompleteAnswers() async throws {
    let body = """
        {"object":"response","status":"completed","output":[
        {"type":"message","content":[{"type":"output_text","text":"Первая часть"}]},
        {"type":"message","content":[{"type":"output_text","text":"Вторая часть"}]}]}
        """
    let answer = try await readAnswer(body, mediaType: "application/json")
    #expect(answer == "Первая часть\n\nВторая часть")

    do {
        _ = try await readAnswer(body.replacingOccurrences(of: "completed", with: "incomplete"),
                                 mediaType: "application/json")
        Issue.record("An incomplete response was treated as successful")
    } catch ChatGPTResponsesError.incomplete {
        // The text in an incomplete response must not be used, for example to import a statement.
    }
}

@Test func chatDoesNotAcceptAnInterruptedStreamAsACompleteAnswer() async throws {
    let partial = "data: {\"type\":\"response.output_text.delta\",\"delta\":\"Часть\"}\n\ndata: [DONE]\n\n"
    do {
        _ = try await readAnswer(partial)
        Issue.record("A stream without response.completed was treated as successful")
    } catch ChatGPTResponsesError.interrupted {
        // A transport terminator alone does not confirm that the response is complete.
    }
}

@Test func chatKeepsStreamedTextWhenTheCompletedEventContainsUnreadableOutput() async throws {
    let delta = "data: {\"type\":\"response.output_text.delta\",\"delta\":\"Готово\"}\n\n"
    let completed = "data: {\"type\":\"response.completed\",\"response\":{\"output\":{\"shape\":\"different\"}}}\n\n"
    let answer = try await readAnswer(delta + completed)
    #expect(answer == "Готово")

    do {
        _ = try await readAnswer(completed)
        Issue.record("A completed event with no readable answer was treated as successful")
    } catch ChatGPTResponsesError.invalidAnswerFormat {
        // A terminal marker and an unreadable payload alone cannot supply answer text.
    }
}

@Test func chatKeepsStructuredUsageLimitErrors() async throws {
    let stream = "event: response.failed\ndata: {\"response\":{\"error\":{\"code\":\"subscription_sharing_usage_limit_exceeded\"}}}\n\n"
    do {
        _ = try await readAnswer(stream)
        Issue.record("A failed response was treated as successful")
    } catch let error as ChatGPTResponsesError {
        #expect(error.isUsageLimit)
        #expect(error.localizedDescription.contains("req_local_example"))
    }
}

@Test func chatDistinguishesInvalidAnswerPayloadFromUnexpectedTransport() async throws {
    do {
        _ = try await readAnswer("data: private test payload\n\n")
        Issue.record("A malformed SSE event was treated as successful")
    } catch ChatGPTResponsesError.invalidAnswerFormat(let requestID) {
        #expect(requestID == "req_local_example")
        let error = ChatGPTResponsesError.invalidAnswerFormat(requestID: requestID)
        #expect(!error.localizedDescription.contains("private test payload"))
    }

    do {
        _ = try await readAnswer("<html>private test payload</html>", mediaType: "text/html",
                                 requestID: "private identifier")
        Issue.record("An HTML page was treated as an answer")
    } catch ChatGPTResponsesError.unexpectedAnswerTransport(let requestID) {
        let error = ChatGPTResponsesError.unexpectedAnswerTransport(requestID: requestID)
        #expect(!error.localizedDescription.contains("private"))
    }
}

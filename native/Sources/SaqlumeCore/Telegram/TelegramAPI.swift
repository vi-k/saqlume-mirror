import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

protocol TelegramTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionTelegramTransport: TelegramTransport, Sendable {
    private let configuration: URLSessionConfiguration

    init(session: URLSession = .shared) {
        configuration = session.configuration
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await BoundedURLSessionRequest(
            configuration: configuration,
            maximumByteCount: TelegramAPI.maximumResponseByteCount
        ).send(request)
    }

    static func validateResponseMetadata(
        _ response: HTTPURLResponse,
        maximumByteCount: Int
    ) throws {
        let declaredLength = response.value(forHTTPHeaderField: "Content-Length")
            .flatMap(Int64.init)
        let expectedLength = max(response.expectedContentLength, declaredLength ?? -1)
        guard expectedLength < 0 || expectedLength <= maximumByteCount else {
            throw TelegramAPIError.responseTooLarge
        }
    }
}

private final class BoundedURLSessionRequest: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private typealias Response = (Data, HTTPURLResponse)

    private let configuration: URLSessionConfiguration
    private let maximumByteCount: Int
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Response, any Error>?
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var response: HTTPURLResponse?
    private var body = Data()
    private var isFinished = false
    private var cancellationRequested = false

    init(configuration: URLSessionConfiguration, maximumByteCount: Int) {
        self.configuration = configuration
        self.maximumByteCount = maximumByteCount
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task: URLSessionDataTask? = lock.withLock {
                    guard !cancellationRequested else {
                        isFinished = true
                        return nil
                    }
                    self.continuation = continuation
                    let session = URLSession(
                        configuration: configuration,
                        delegate: self,
                        delegateQueue: nil
                    )
                    let task = session.dataTask(with: request)
                    self.session = session
                    self.task = task
                    return task
                }
                guard let task else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                guard !Task.isCancelled else {
                    cancel()
                    return
                }
                task.resume()
            }
        } onCancel: {
            self.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let response = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(.failure(TelegramAPIError.httpFailure))
            return
        }
        do {
            try URLSessionTelegramTransport.validateResponseMetadata(
                response,
                maximumByteCount: maximumByteCount
            )
        } catch {
            completionHandler(.cancel)
            finish(.failure(TelegramAPIError.responseTooLarge))
            return
        }
        lock.withLock { self.response = response }
        completionHandler(.allow)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive data: Data
    ) {
        let accepted = lock.withLock { () -> Bool in
            guard !isFinished, data.count <= maximumByteCount - body.count else { return false }
            body.append(data)
            return true
        }
        if !accepted {
            finish(.failure(TelegramAPIError.responseTooLarge))
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: (any Error)?
    ) {
        if let error {
            if lock.withLock({ cancellationRequested }) {
                finish(.failure(CancellationError()))
            } else {
                finish(.failure(error))
            }
            return
        }
        let result: Result<Response, any Error> = lock.withLock {
            guard let response else { return .failure(TelegramAPIError.httpFailure) }
            return .success((body, response))
        }
        finish(result)
    }

    private func cancel() {
        let resources = lock.withLock { () -> (URLSessionDataTask?, URLSession?) in
            cancellationRequested = true
            return (task, session)
        }
        resources.0?.cancel()
        resources.1?.invalidateAndCancel()
        finish(.failure(CancellationError()))
    }

    private func finish(_ result: Result<Response, any Error>) {
        let completion = lock.withLock { () -> (
            CheckedContinuation<Response, any Error>?,
            URLSessionDataTask?,
            URLSession?
        ) in
            guard !isFinished else { return (nil, nil, nil) }
            isFinished = true
            let completion = (continuation, task, session)
            continuation = nil
            task = nil
            session = nil
            return completion
        }
        guard let continuation = completion.0 else { return }
        if case .failure = result {
            completion.1?.cancel()
            completion.2?.invalidateAndCancel()
        } else {
            completion.2?.finishTasksAndInvalidate()
        }
        continuation.resume(with: result)
    }
}

enum TelegramAPIError: Error, Equatable, LocalizedError, Sendable {
    case unsafeConfiguration
    case invalidToken
    case requestTooLarge
    case responseTooLarge
    /// Telegram answered no. Asking again with the same message will not help.
    case httpFailure
    /// No word from Telegram on the request itself: no network, no route to it,
    /// no answer in time, or a server that said it takes nothing now (429, 5xx).
    case unavailable
    case apiFailure
    case malformedResponse

    var errorDescription: String? {
        switch self {
        case .unsafeConfiguration:
            "The Telegram API configuration is unsafe."
        case .invalidToken:
            "The Telegram bot token is invalid."
        case .requestTooLarge:
            "The Telegram API request is too large."
        case .responseTooLarge:
            "The Telegram API response is too large."
        case .httpFailure:
            "The Telegram API request failed."
        case .unavailable:
            "The Telegram API is unavailable."
        case .apiFailure:
            "The Telegram API rejected the request."
        case .malformedResponse:
            "The Telegram API returned an invalid response."
        }
    }
}

protocol TelegramPollingAPI: Sendable {
    func getUpdates(offset: Int64) async throws -> [TelegramUpdate]
    func answerCallbackQuery(id: String) async throws
}

final class TelegramAPI: TelegramPollingAPI, @unchecked Sendable {
    static let productionEndpoint = URL(string: "https://api.telegram.org")!
    static let maximumRequestByteCount = 16_384
    static let maximumResponseByteCount = 1_048_576

    private let token: String
    private let endpoint: URL
    private let transport: any TelegramTransport

    init(
        token: String,
        endpoint: URL = TelegramAPI.productionEndpoint,
        transport: any TelegramTransport = URLSessionTelegramTransport()
    ) throws {
        guard Self.isSafe(endpoint) else { throw TelegramAPIError.unsafeConfiguration }
        guard Self.isValid(token: token) else { throw TelegramAPIError.invalidToken }
        self.token = token
        self.endpoint = endpoint
        self.transport = transport
    }

    func getUpdates(offset: Int64) async throws -> [TelegramUpdate] {
        guard offset >= 0 else { throw TelegramAPIError.malformedResponse }
        let body: [String: Any] = [
            "offset": offset,
            "timeout": 25,
            "allowed_updates": ["message", "callback_query"],
        ]
        let data = try await perform(method: "getUpdates", body: body)
        let envelope: UpdateEnvelope
        do {
            envelope = try JSONDecoder().decode(UpdateEnvelope.self, from: data)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TelegramAPIError.malformedResponse
        }
        guard envelope.ok else { throw TelegramAPIError.apiFailure }
        guard let result = envelope.result, result.count <= 100 else {
            throw TelegramAPIError.malformedResponse
        }
        return result
    }

    func sendMessage(
        chatID: Int64,
        text: String,
        confirmCallbackData: String? = nil,
        cancelCallbackData: String? = nil,
        confirmLabel: String? = nil,
        cancelLabel: String? = nil,
        parseMode: String? = nil
    ) async throws {
        guard !text.isEmpty, text.utf8.count <= 4_096 else {
            throw TelegramAPIError.requestTooLarge
        }
        let callbacks = [confirmCallbackData, cancelCallbackData].compactMap { $0 }
        guard callbacks.isEmpty || callbacks.count == 2,
              callbacks.allSatisfy({ callback in
                  (1...64).contains(callback.utf8.count)
                      && callback.unicodeScalars.allSatisfy {
                          $0.isASCII && (0x21...0x7E).contains($0.value)
                      }
              }) else {
            throw TelegramAPIError.requestTooLarge
        }
        var body: [String: Any] = [
            "chat_id": chatID,
            "text": text,
        ]
        if let parseMode { body["parse_mode"] = parseMode }
        if let confirmCallbackData, let cancelCallbackData {
            body["reply_markup"] = [
                "inline_keyboard": [[
                    // English is what an item written before the buttons carried
                    // their own words was asked in, so it is what it keeps.
                    ["text": confirmLabel ?? "Confirm", "callback_data": confirmCallbackData],
                    ["text": cancelLabel ?? "Cancel", "callback_data": cancelCallbackData],
                ]],
            ]
        }
        let data = try await perform(method: "sendMessage", body: body)
        try validateSuccess(data)
    }

    func answerCallbackQuery(id: String) async throws {
        guard !id.isEmpty, id.utf8.count <= 256 else {
            throw TelegramAPIError.requestTooLarge
        }
        let data = try await perform(method: "answerCallbackQuery", body: [
            "callback_query_id": id,
        ])
        try validateSuccess(data)
    }

    private func perform(method: String, body: [String: Any]) async throws -> Data {
        let requestBody: Data
        do {
            requestBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        } catch {
            throw TelegramAPIError.malformedResponse
        }
        guard requestBody.count <= Self.maximumRequestByteCount else {
            throw TelegramAPIError.requestTooLarge
        }
        let url = endpoint
            .appendingPathComponent("bot\(token)", isDirectory: true)
            .appendingPathComponent(method)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = requestBody
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as TelegramAPIError where error == .responseTooLarge {
            throw error
        } catch {
            // The transport's own error: the request met no HTTP answer at all.
            throw TelegramAPIError.unavailable
        }
        guard data.count <= Self.maximumResponseByteCount else {
            throw TelegramAPIError.responseTooLarge
        }
        guard (200..<300).contains(response.statusCode) else {
            throw response.statusCode == 429 || response.statusCode >= 500
                ? TelegramAPIError.unavailable
                : TelegramAPIError.httpFailure
        }
        return data
    }

    private func validateSuccess(_ data: Data) throws {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object.count <= 8,
              let ok = object["ok"] as? Bool else {
            throw TelegramAPIError.malformedResponse
        }
        guard ok else { throw TelegramAPIError.apiFailure }
    }

    private static func isSafe(_ endpoint: URL) -> Bool {
        guard endpoint.scheme == "https",
              endpoint.host == "api.telegram.org",
              endpoint.port == nil,
              endpoint.user == nil,
              endpoint.password == nil,
              endpoint.query == nil,
              endpoint.fragment == nil else { return false }
        return endpoint.path.isEmpty || endpoint.path == "/"
    }

    private static func isValid(token: String) -> Bool {
        let pieces = token.split(separator: ":", omittingEmptySubsequences: false)
        guard pieces.count == 2,
              (5...20).contains(pieces[0].count),
              pieces[0].unicodeScalars.allSatisfy({ scalar in
                  scalar.isASCII && scalar.value >= 48 && scalar.value <= 57
              }),
              (20...100).contains(pieces[1].count) else { return false }
        return pieces[1].unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (
                CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "-"
            )
        }
    }
}

struct TelegramAPIDeliverySender: TelegramDeliverySending, Sendable {
    private let api: TelegramAPI

    init(api: TelegramAPI) {
        self.api = api
    }

    func send(_ item: TelegramDeliveryItem) async throws {
        try await api.sendMessage(
            chatID: item.chatID,
            text: item.text,
            confirmCallbackData: item.confirmCallbackData,
            cancelCallbackData: item.cancelCallbackData,
            confirmLabel: item.confirmLabel,
            cancelLabel: item.cancelLabel,
            parseMode: item.parseMode
        )
    }
}

private struct UpdateEnvelope: Decodable {
    let ok: Bool
    let result: [TelegramUpdate]?
}

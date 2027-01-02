import Foundation

/// A strong model on a server, used with the student's own API key (Max, 31 Dec). Off until a key is entered.
/// For the App Store this needs a server of our own instead: a key in the app can be read out of it.
public enum CloudModel: String, Codable, CaseIterable, Identifiable, Sendable {
    case claude, mistral

    public var id: String { rawValue }
    public var name: String { self == .claude ? "Claude Sonnet 5.6" : "Mistral 5 Flash" }
    public var company: String { self == .claude ? "Anthropic (USA)" : "Mistral (Frankreich)" }
    /// Where its keys are made.
    public var keyPage: URL { URL(string: self == .claude ? "https://platform.claude.com/settings/keys" : "https://console.mistral.ai/api-keys")! }
    /// About what reading one page of handwriting costs, in dollars: 3000 tokens in, 600 out.
    public var pageCost: Double { (3000 * prices.input + 600 * prices.output) / 1_000_000 }
    var modelID: String { self == .claude ? "claude-sonnet-5-6" : "mistral-5-flash" }
    var url: URL { URL(string: self == .claude ? "https://api.anthropic.com/v1/messages" : "https://api.mistral.ai/v1/chat/completions")! }
    /// US dollars per million tokens, list prices of 31 Dec 2026: in, out, read from the cache, written to it.
    var prices: (input: Double, output: Double, cached: Double, written: Double) {
        self == .claude ? (2, 10, 0.10, 2.5) : (0.21, 0.60, 0.025, 0.21)
    }
}

public struct CloudRequest: Sendable {
    public var url: URL
    public var headers: [String: String]
    public var body: Data
}

/// Sends a request and gives back the answer with its HTTP status. In the app `URLSession`, in tests a script.
public protocol CloudTransport: Sendable {
    func send(_ request: CloudRequest) async throws -> (data: Data, status: Int)
}

public enum CloudProblem: Error, Equatable, Sendable {
    case wrongKey, noCredit, busy, offline, refused, tooMuch, tooLong, other(String)

    /// Said to the student, without the model's name in front.
    public var text: String {
        switch self {
        case .wrongKey: return "Der Schlüssel wird nicht angenommen. Prüf ihn unter „Antworten einstellen“."
        case .noCredit: return "Auf dem Konto des Schlüssels ist kein Guthaben mehr."
        case .busy: return "Der Dienst ist gerade überlastet. Versuch es gleich noch einmal."
        case .offline: return "Keine Verbindung ins Internet."
        case .refused: return "Das Modell wollte diese Frage nicht beantworten."
        case .tooLong: return "Die Antwort wäre zu lang geworden. Frag nach einem Teil davon."
        case .tooMuch: return "Dafür waren zu viele Seiten nötig. Frag nach einem Teil davon."
        case let .other(s): return "Der Dienst meldet: " + s
        }
    }
}

/// What this month's answers cost, counted on the device from the tokens each answer reports.
public struct CloudSpending: Codable, Equatable, Sendable {
    public var month: String
    public var dollars: Double
    public var answers: Int
    /// The part of `dollars` that went into reading handwriting.
    public var reading: Double

    public init(month: String = "", dollars: Double = 0, answers: Int = 0, reading: Double = 0) {
        (self.month, self.dollars, self.answers, self.reading) = (month, dollars, answers, reading)
    }

    static func key(_ d: Date) -> String {
        let c = Schedule.germanCalendar().dateComponents([.year, .month], from: d)
        return "\(c.year ?? 0)-\(c.month ?? 0)"
    }
    public func thisMonth(_ now: Date) -> CloudSpending { month == CloudSpending.key(now) ? self : CloudSpending(month: CloudSpending.key(now)) }
    public mutating func add(_ usd: Double, reading isReading: Bool = false, now: Date) {
        self = thisMonth(now)
        dollars += usd
        if isReading { reading += usd }
    }
    public mutating func countAnswer(now: Date) {
        self = thisMonth(now)
        answers += 1
    }
    /// Handwriting gets at most half of the month's limit: the rest stays for questions.
    public func isReadingUsedUp(limit: Double, now: Date) -> Bool { thisMonth(now).reading >= limit / 2 || isUsedUp(limit: limit, now: now) }
    public func isUsedUp(limit: Double, now: Date) -> Bool { thisMonth(now).dollars >= limit }
}

/// A picture of a page, as JPEG.
public struct PageImage: Sendable { public var jpeg: Data; public init(jpeg: Data) { self.jpeg = jpeg } }

/// One conversation with a model that may use tools. The two services speak different dialects; everything else about
/// them stays in here.
struct CloudConversation {
    struct Call { var id: String; var name: String; var input: JSONValue }
    struct Turn { var text: String; var calls: [Call]; var isCut: Bool }
    struct Result { var call: Call; var text: String; var images: [PageImage] }

    let model: CloudModel
    let key: String
    let transport: any CloudTransport
    let system: String
    let tools: [(name: String, description: String, schema: JSONValue)]
    private var messages: [JSONValue]
    private(set) var dollars = 0.0
    /// Mistral refused pictures: 1 those of its tools, 2 all. Then none go along any more.
    private(set) var lostPictures = 0
    /// Thinking counts too.
    var maxTokens = 16_000
    var effort = "medium"
    /// The question makes no sense without its picture.
    var needsPictures = false

    init(model: CloudModel, key: String, transport: any CloudTransport, system: String, tools: [(name: String, description: String, schema: JSONValue)] = [],
         history: [(isStudent: Bool, text: String)] = [], question: String, images: [PageImage] = []) {
        self.model = model
        self.key = key
        self.transport = transport
        self.system = system
        self.tools = tools
        messages = history.map { ["role": $0.isStudent ? "user" : "assistant", "content": .string($0.text)] }
        messages.append(["role": "user", "content": images.isEmpty ? .string(question) : .array(images.map { Self.picture($0, model) } + [["type": "text", "text": .string(question)]])])
    }

    private static func picture(_ p: PageImage, _ model: CloudModel) -> JSONValue {
        let b64 = p.jpeg.base64EncodedString()
        return model == .claude ? ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": .string(b64)]]
            : ["type": "image_url", "image_url": .string("data:image/jpeg;base64," + b64)]
    }

    /// The model's next turn. Its message is kept as it came.
    mutating func next() async throws -> Turn {
        let json = try await post()
        switch model {
        case .claude:
            let u = json["usage"], p = model.prices
            dollars += (Double(u["input_tokens"].int ?? 0) * p.input + Double(u["output_tokens"].int ?? 0) * p.output
                + Double(u["cache_read_input_tokens"].int ?? 0) * p.cached + Double(u["cache_creation_input_tokens"].int ?? 0) * p.written) / 1_000_000
            let blocks = json["content"].array, stop = json["stop_reason"].string
            if stop == "refusal" { throw CloudProblem.refused }
            messages.append(["role": "assistant", "content": json["content"]])
            let calls = blocks.filter { $0["type"].string == "tool_use" }.map { Call(id: $0["id"].string ?? "", name: $0["name"].string ?? "", input: $0["input"]) }
            return Turn(text: blocks.filter { $0["type"].string == "text" }.compactMap { $0["text"].string }.joined(), calls: stop == "tool_use" ? calls : [], isCut: stop == "max_tokens")
        case .mistral:
            let u = json["usage"], p = model.prices, cached = u["prompt_tokens_details"]["cached_tokens"].int ?? 0
            dollars += (Double((u["prompt_tokens"].int ?? 0) - cached) * p.input + Double(cached) * p.cached + Double(u["completion_tokens"].int ?? 0) * p.output) / 1_000_000
            let choice = json["choices"][0], m = choice["message"]
            messages.append(m)
            let text = m["content"].string ?? m["content"].array.filter { $0["type"].string == "text" }.compactMap { $0["text"].string }.joined()
            let calls = m["tool_calls"].array.map { c -> Call in
                let raw = c["function"]["arguments"]
                return Call(id: c["id"].string ?? "", name: c["function"]["name"].string ?? "", input: raw.string.flatMap { JSONValue.parse(Data($0.utf8)) } ?? raw)
            }
            return Turn(text: text, calls: calls, isCut: choice["finish_reason"].string == "length")
        }
    }

    mutating func answer(_ results: [Result]) {
        switch model {
        case .claude:
            var blocks = results.map { r -> JSONValue in
                ["type": "tool_result", "tool_use_id": .string(r.call.id), "content": .array([["type": "text", "text": .string(r.text)]] + r.images.map { Self.picture($0, model) })]
            }
            // Everything up to here is asked again in the next round. At most four such marks are allowed: the one of the system text stays,
            // the two newest move along.
            if case var .object(last)? = blocks.last {
                last["cache_control"] = ["type": "ephemeral"]
                blocks[blocks.count - 1] = .object(last)
            }
            let marked = messages.indices.filter { messages[$0]["content"].array.contains { $0["cache_control"] != .null } }
            for i in marked.dropLast() {
                guard case var .object(m) = messages[i] else { continue }
                m["content"] = .array(m["content"]!.array.map { b in
                    guard case var .object(o) = b else { return b }
                    o["cache_control"] = nil
                    return .object(o)
                })
                messages[i] = .object(m)
            }
            messages.append(["role": "user", "content": .array(blocks)])
        case .mistral:
            for r in results {
                var r = r
                if lostPictures > 0, !r.images.isEmpty { (r.images, r.text) = ([], Self.withoutPictures(r.text)) }
                messages.append(["role": "tool", "tool_call_id": .string(r.call.id), "name": .string(r.call.name),
                                 "content": r.images.isEmpty ? .string(r.text) : .array([["type": "text", "text": .string(r.text)]] + r.images.map { Self.picture($0, model) })])
            }
        }
    }

    private func request() -> CloudRequest {
        var body: [String: JSONValue] = ["model": .string(model.modelID), "max_tokens": .int(maxTokens)]
        var headers = ["content-type": "application/json"]
        switch model {
        case .claude:
            headers["x-api-key"] = key
            headers["anthropic-version"] = "2023-06-01"
            body["system"] = [["type": "text", "text": .string(system), "cache_control": ["type": "ephemeral"]]]
            body["messages"] = .array(messages)
            body["output_config"] = ["effort": .string(effort)]
            if !tools.isEmpty { body["tools"] = .array(tools.map { ["name": .string($0.name), "description": .string($0.description), "input_schema": $0.schema] }) }
        case .mistral:
            headers["authorization"] = "Bearer " + key
            body["messages"] = .array([["role": "system", "content": .string(system)]] + messages)
            if !tools.isEmpty { body["tools"] = .array(tools.map { ["type": "function", "function": ["name": .string($0.name), "description": .string($0.description), "parameters": $0.schema]] }) }
        }
        return CloudRequest(url: model.url, headers: headers, body: JSONValue.object(body).data)
    }

    private mutating func post() async throws -> JSONValue {
        var tries = 0
        while true {
            tries += 1
            let r: (data: Data, status: Int)
            do { r = try await transport.send(request()) } catch is CancellationError { throw CancellationError() } catch let p as CloudProblem { throw p } catch { throw CloudProblem.offline }
            let json = JSONValue.parse(r.data) ?? .null
            if r.status == 200 { return json }
            let said = json["error"]["message"].string ?? json["message"].string ?? json["detail"].string ?? "Fehler \(r.status)"
            switch r.status {
            case 401, 403: throw CloudProblem.wrongKey
            case 402: throw CloudProblem.noCredit
            case _ where said.lowercased().contains("credit balance"): throw CloudProblem.noCredit
            case 429, 500...599:
                guard tries < 3 else { throw CloudProblem.busy }
                try await Task.sleep(for: .seconds(tries * 2))
            case 400, 422:
                // The service takes no pictures at this place: then the text alone. First without those it asked for, the page on the screen is worth more.
                guard model == .mistral, !needsPictures, let next = lostPictures < 1 && hasPictures(ofTools: true) ? 1 : lostPictures < 2 && hasPictures(ofTools: false) ? 2 : nil else { throw CloudProblem.other(String(said.prefix(200))) }
                lostPictures = next
                dropPictures(ofTools: next == 1)
            default: throw CloudProblem.other(String(said.prefix(200)))
            }
        }
    }

    private static func has(_ m: JSONValue, ofTools: Bool) -> Bool { (m["role"].string == "tool" || !ofTools) && m["content"].array.contains { $0["type"].string == "image_url" } }
    private func hasPictures(ofTools: Bool) -> Bool { messages.contains { Self.has($0, ofTools: ofTools) } }
    private static func withoutPictures(_ text: String) -> String { text.replacing(#/ \(Bild \d+\)/#, with: Prompts.noPicture) }
    private mutating func dropPictures(ofTools: Bool) {
        messages = messages.map { m in
            guard case var .object(o) = m, Self.has(m, ofTools: ofTools) else { return m }
            o["content"] = .string(Self.withoutPictures(m["content"].array.compactMap { $0["text"].string }.joined(separator: "\n")))
            return .object(o)
        }
    }
}

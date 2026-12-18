import Foundation

/// One question typed into a bubble and the answer it got.
public struct HistoryTurn: Codable, Equatable, Sendable {
    public let question: String
    public let answer: String
    public init(question: String, answer: String) { self.question = question; self.answer = answer }
}

/// A bubble that was shown, with any follow-up questions, kept so the user can look back at it.
public struct HistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let date: Date
    /// The app the user was in, e.g. "Safari — 요금제 비교".
    public let source: String
    public let kind: String
    public let title: String
    public let body: String
    public let suggestions: [String]
    public var turns: [HistoryTurn]

    public init(id: UUID = UUID(), date: Date = Date(), source: String, kind: String, title: String,
                body: String, suggestions: [String], turns: [HistoryTurn] = []) {
        self.id = id; self.date = date; self.source = source; self.kind = kind
        self.title = title; self.body = body; self.suggestions = suggestions; self.turns = turns
    }
}

/// Past bubbles, newest first, capped so the file stays small. Stored only on this Mac.
public struct HistoryLog: Codable, Equatable, Sendable {
    public static let limit = 100
    public private(set) var entries: [HistoryEntry] = []

    public init(entries: [HistoryEntry] = []) {
        self.entries = Array(entries.prefix(Self.limit))
    }

    public mutating func add(_ entry: HistoryEntry) {
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
    }

    public mutating func addTurn(_ turn: HistoryTurn, to id: UUID) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].turns.append(turn)
    }

    public mutating func remove(_ id: UUID) { entries.removeAll { $0.id == id } }
    public mutating func removeAll() { entries.removeAll() }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return try e.encode(self)
    }

    public static func decode(_ data: Data) -> HistoryLog {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return (try? d.decode(HistoryLog.self, from: data)) ?? HistoryLog()
    }
}

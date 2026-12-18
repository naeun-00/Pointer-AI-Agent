import Foundation

/// A readable block of text under the cursor (a paragraph, a list item, a text run).
public struct Block: Equatable, Sendable {
    public let id: String
    public let text: String
    public init(id: String, text: String) {
        self.id = id
        self.text = text
    }
}

/// One behavioral signal. Encodes to the JSON shape the server expects (server/src/schema.ts).
public enum Signal: Equatable, Sendable {
    case dwell(text: String, durationMs: Int)
    case repeatedSelection(text: String, count: Int)
    case compare(a: String, b: String, switches: Int)
    case windowCompare(a: WindowRef, b: WindowRef, switches: Int)
    case repeatedEdit(versions: [String], fieldLabel: String?)

    public struct WindowRef: Equatable, Sendable, Encodable {
        public let title: String
        public let excerpt: String?
        public init(title: String, excerpt: String?) {
            self.title = title
            self.excerpt = excerpt
        }
    }

    public var kind: String {
        switch self {
        case .dwell: return "dwell"
        case .repeatedSelection: return "repeated_selection"
        case .compare: return "compare"
        case .windowCompare: return "tab_compare"
        case .repeatedEdit: return "repeated_edit"
        }
    }
}

extension Signal: Encodable {
    private enum K: String, CodingKey {
        case type, text, durationMs, count, a, b, switches, versions, fieldLabel
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        try c.encode(kind, forKey: .type)
        switch self {
        case let .dwell(text, ms):
            try c.encode(text, forKey: .text)
            try c.encode(ms, forKey: .durationMs)
        case let .repeatedSelection(text, count):
            try c.encode(text, forKey: .text)
            try c.encode(count, forKey: .count)
        case let .compare(a, b, switches):
            try c.encode(a, forKey: .a)
            try c.encode(b, forKey: .b)
            try c.encode(switches, forKey: .switches)
        case let .windowCompare(a, b, switches):
            try c.encode(a, forKey: .a)
            try c.encode(b, forKey: .b)
            try c.encode(switches, forKey: .switches)
        case let .repeatedEdit(versions, label):
            try c.encode(versions, forKey: .versions)
            try c.encodeIfPresent(label, forKey: .fieldLabel)
        }
    }
}

/// What the detector returns when a signal is strong enough to ask the model.
public struct Trigger: Equatable, Sendable {
    public let signal: Signal
    /// Recent signals, oldest first, including `signal`.
    public let context: [Signal]
}

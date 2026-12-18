#if canImport(AppKit)
import AppKit
import PointerCore
import SwiftUI

/// Past bubbles, saved as JSON in Application Support on this Mac only. Nothing here is sent anywhere.
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()
    @Published private(set) var log: HistoryLog

    private let url: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PointerAI", isDirectory: true).appendingPathComponent("history.json")
    }()

    private init() {
        log = (try? Data(contentsOf: url)).map(HistoryLog.decode) ?? HistoryLog()
    }

    func add(_ entry: HistoryEntry) { log.add(entry); save() }
    func addTurn(_ turn: HistoryTurn, to id: UUID) { log.addTurn(turn, to: id); save() }
    func remove(_ id: UUID) { log.remove(id); save() }
    func removeAll() { log.removeAll(); save() }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try log.encoded().write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            NSLog("Pointer AI: could not save history: \(error)")
        }
    }
}

/// A window listing earlier answers, newest first.
final class HistoryWindow {
    private var window: NSWindow?

    func open() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 560),
                             styleMask: [.titled, .closable, .resizable],
                             backing: .buffered, defer: false)
            w.title = "지난 답변"
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 340, height: 320)
            w.contentView = NSHostingView(rootView: HistoryView(store: .shared))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

private func hex(_ v: UInt32) -> Color {
    Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
}
private let ink = hex(0x1E2124)
private let ink2 = hex(0x464C53)
private let ink3 = hex(0x6D7882)
private let accent = Color(red: 0.43, green: 0.37, blue: 0.99)
private let kindLabel = ["compare": "비교", "rephrase": "표현", "explain": "설명", "related": "관련 정보"]

struct HistoryView: View {
    @ObservedObject var store: HistoryStore
    @State private var confirmClear = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(store.log.entries.isEmpty ? "아직 기록이 없어요" : "최근 \(store.log.entries.count)개")
                    .font(.system(size: 12)).foregroundColor(ink3)
                Spacer()
                if !store.log.entries.isEmpty {
                    Button("모두 지우기") { confirmClear = true }
                        .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundColor(ink2)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Rectangle().fill(Color.black.opacity(0.08)).frame(height: 1)
            if store.log.entries.isEmpty {
                Spacer()
                Text("말풍선이 뜨면 여기에 차례로 쌓여요.\n기록은 이 Mac에만 저장돼요.")
                    .font(.system(size: 13)).foregroundColor(ink3).multilineTextAlignment(.center)
                    .lineSpacing(5)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(store.log.entries) { e in
                            HistoryCard(entry: e) { store.remove(e.id) }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .frame(minWidth: 340, minHeight: 320)
        .background(hex(0xF6F7F9))
        .confirmationDialog("지난 답변을 모두 지울까요?", isPresented: $confirmClear) {
            Button("모두 지우기", role: .destructive) { store.removeAll() }
            Button("취소", role: .cancel) {}
        }
    }
}

private struct HistoryCard: View {
    let entry: HistoryEntry
    let onDelete: () -> Void
    @State private var hovering = false

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "M월 d일 a h:mm"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(kindLabel[entry.kind] ?? "Pointer")
                    .font(.system(size: 10, weight: .semibold)).foregroundColor(.white)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Capsule().fill(accent))
                Text(entry.title).font(.system(size: 13, weight: .semibold)).foregroundColor(ink)
                Spacer(minLength: 8)
                Button(action: onDelete) {
                    Image(systemName: "trash").font(.system(size: 11)).foregroundColor(ink3)
                }
                .buttonStyle(.plain).opacity(hovering ? 1 : 0)
                .accessibilityLabel("이 기록 지우기")
            }
            Text(entry.body).font(.system(size: 13)).foregroundColor(ink).lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            ForEach(entry.suggestions, id: \.self) { s in
                Text(s).font(.system(size: 13)).foregroundColor(ink).lineSpacing(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.05)))
                    .textSelection(.enabled)
            }
            ForEach(Array(entry.turns.enumerated()), id: \.offset) { _, t in
                VStack(alignment: .leading, spacing: 3) {
                    Text(t.question).font(.system(size: 12, weight: .semibold)).foregroundColor(ink2)
                    Text(t.answer).font(.system(size: 13)).foregroundColor(ink).lineSpacing(5)
                        .textSelection(.enabled)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            }
            Text("\(Self.time.string(from: entry.date)) · \(entry.source)")
                .font(.system(size: 11)).foregroundColor(ink3).lineLimit(1).truncationMode(.middle)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.black.opacity(0.06)))
        .shadow(color: .black.opacity(0.05), radius: 6, y: 2)
        .onHover { hovering = $0 }
    }
}
#endif

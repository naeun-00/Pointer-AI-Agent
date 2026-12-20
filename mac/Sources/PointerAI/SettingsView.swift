#if canImport(AppKit)
import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @State private var server = ""
    @State private var token = ""
    @State private var excluded = ""
    @State private var saved = ""

    var body: some View {
        Form {
            Section {
                TextField("서버 주소", text: $server, prompt: Text("https://pointer.example.com"))
                SecureField("접속 토큰", text: $token)
            }
            Section {
                Text("제외할 앱 (번들 ID, 한 줄에 하나)").font(.caption)
                TextEditor(text: $excluded).font(.system(.body, design: .monospaced)).frame(height: 100)
            }
            HStack {
                Button("저장") {
                    settings.serverURL = server.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    settings.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
                    settings.excludedApps = excluded.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    saved = "저장했어요."
                }
                .keyboardShortcut(.defaultAction)
                Text(saved).foregroundColor(.secondary)
            }
            Text("켜져 있을 때만 커서 주변을 읽어요. 비밀번호 입력칸과 제외한 앱은 읽지 않고, 이메일과 전화번호는 가린 뒤 보내요.")
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 420)
        .onAppear {
            server = settings.serverURL
            token = settings.token
            excluded = settings.excludedApps.joined(separator: "\n")
        }
    }
}
#endif

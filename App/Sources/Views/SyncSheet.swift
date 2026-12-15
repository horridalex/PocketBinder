import SwiftUI

/// 기기 간 동기화 설정. GitHub 토큰 하나로 비공개 Gist에 기록을 맞춥니다.
struct SyncSheet: View {
    @EnvironmentObject private var store: MissionStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var token = ""
    @State private var connecting = false
    @State private var confirmDisconnect = false

    private static let tokenURL = URL(string: "https://github.com/settings/tokens/new?scopes=gist&description=PocketBinder")!

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: statusIcon)
                            .font(.title2)
                            .foregroundStyle(statusColor)
                            .frame(width: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.isSyncEnabled ? "동기화 켜짐" : "동기화 꺼짐").font(.headline)
                            Text(store.syncText).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    if let issue = store.issue {
                        Text(issue).font(.footnote).foregroundStyle(.orange).textSelection(.enabled)
                    }
                    if store.isSyncEnabled {
                        Button {
                            Task { await store.syncNow() }
                        } label: {
                            Label("지금 동기화", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                }

                if store.isSyncEnabled {
                    Section {
                        Button("동기화 끄기", role: .destructive) { confirmDisconnect = true }
                    } footer: {
                        Text("끄면 이 기기에서 토큰을 지웁니다. 기록은 이 기기와 Gist에 그대로 남습니다.")
                    }
                } else {
                    Section {
                        Button {
                            openURL(Self.tokenURL)
                        } label: {
                            Label("GitHub에서 토큰 만들기", systemImage: "safari")
                        }
                        SecureField("ghp_로 시작하는 토큰 붙여 넣기", text: $token)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.body.monospaced())
                        Button {
                            connecting = true
                            Task {
                                let ok = await store.connect(token: token)
                                connecting = false
                                if ok { token = ""; dismiss() }
                            }
                        } label: {
                            HStack {
                                Text("연결").fontWeight(.semibold)
                                if connecting { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(connecting || token.trimmingCharacters(in: .whitespaces).isEmpty)
                    } header: {
                        Text("설정 방법")
                    } footer: {
                        Text("""
                        1. ‘GitHub에서 토큰 만들기’를 눌러 로그인합니다.
                        2. Expiration은 No expiration, 권한은 gist만 체크된 상태로 Generate token을 누릅니다.
                        3. 만든 토큰을 복사해 위에 붙여 넣고 ‘연결’을 누릅니다.
                        4. 다른 기기에서도 같은 토큰을 넣으면 같은 기록을 씁니다.
                        """)
                    }
                }

                Section("어떻게 동작하나요") {
                    Label("체크할 때마다 바로 올립니다.", systemImage: "icloud.and.arrow.up")
                    Label("앱을 열거나 돌아올 때 최신 기록을 받습니다.", systemImage: "icloud.and.arrow.down")
                    Label("켜 두는 동안 10초마다 다른 기기의 변경을 확인합니다.", systemImage: "clock.arrow.2.circlepath")
                    Label("두 기기에서 같은 미션을 바꾸면 나중에 바꾼 쪽을 따릅니다.", systemImage: "arrow.triangle.merge")
                    Label("기록은 내 GitHub 계정의 비공개 Gist에 저장되고, 토큰은 이 기기의 키체인에만 보관합니다.", systemImage: "lock.fill")
                }
                .font(.subheadline)
            }
            .navigationTitle("기기 간 동기화")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("닫기") { dismiss() }
                }
            }
            .alert("알림", isPresented: Binding(get: { store.alert != nil }, set: { if !$0 { store.alert = nil } })) {
                Button("확인", role: .cancel) { store.alert = nil }
            } message: {
                Text(store.alert ?? "")
            }
            .confirmationDialog("동기화를 끌까요?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                Button("동기화 끄기", role: .destructive) { store.disconnect() }
            }
        }
    }

    private var statusIcon: String {
        switch store.sync {
        case .off: return "iphone"
        case .syncing: return "arrow.triangle.2.circlepath"
        case .synced: return "checkmark.circle.fill"
        case .offline: return "wifi.slash"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private var statusColor: Color {
        switch store.sync {
        case .synced: return .pokeGreen
        case .failed, .offline: return .orange
        default: return .secondary
        }
    }
}

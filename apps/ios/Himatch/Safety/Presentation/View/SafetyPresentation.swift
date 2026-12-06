import ComposableArchitecture
import SwiftUI

extension View {
    /// The confirmations and results of safety operations started on `surface`.
    func safetyPresentation(_ store: StoreOf<SafetyFeature>, surface: SafetyFeature.Surface) -> some View {
        modifier(SafetyPresentation(store: store, surface: surface))
    }
}

extension View {
    /// The fixed report reasons; picking one sends the report (Requirement 1.2).
    func reportReasonDialog(isPresented: Binding<Bool>, onSelect: @escaping (SafetyReportReason) -> Void) -> some View {
        confirmationDialog("通報理由を選んでください", isPresented: isPresented, titleVisibility: .visible) {
            ForEach(SafetyReportReason.allCases, id: \.self) { reason in
                Button(reason.title) { onSelect(reason) }
            }
        } message: {
            Text("運営が確認します。通報したことは相手に伝わりません。") // Requirement 1.3
        }
    }
}

private struct SafetyPresentation: ViewModifier {
    let store: StoreOf<SafetyFeature>
    let surface: SafetyFeature.Surface

    private var onSurface: Bool { store.surface == surface }

    func body(content: Content) -> some View {
        content
            .alert(
                "\(store.blockConfirmation?.name ?? "")さんをブロックしますか？",
                isPresented: Binding(get: { onSurface && store.blockConfirmation != nil }, set: { if !$0 { store.send(.blockCancelled) } })
            ) {
                Button("ブロック", role: .destructive) { store.send(.blockConfirmed) }
                Button("キャンセル", role: .cancel) { store.send(.blockCancelled) }
            } message: {
                // The fixed effect, the same for everyone (Requirement 2.2, 2.3).
                Text("友達を解除し、申請とお誘いを取り消します。以後の申請・お誘い・ヒントも止まります。相手に通知はされません。")
            }
            .alert(
                "\(store.unblockConfirmation?.nickname ?? "")さんのブロックを解除しますか？",
                isPresented: Binding(get: { onSurface && store.unblockConfirmation != nil }, set: { if !$0 { store.send(.unblockCancelled) } })
            ) {
                Button("解除") { store.send(.unblockConfirmed) }
                Button("キャンセル", role: .cancel) { store.send(.unblockCancelled) }
            } message: {
                Text("友達関係と以前のお誘いは戻りません。") // Requirement 2.4
            }
            .alert(
                title,
                isPresented: Binding(get: { onSurface && store.notice != nil }, set: { if !$0 { store.send(.noticeDismissed) } })
            ) {
                switch store.notice {
                case let .reported(_, userID, name):
                    // Blocking stays a separate, optional step (Requirement 1.4, 2.1).
                    Button("ブロックする", role: .destructive) {
                        store.send(.noticeDismissed)
                        store.send(.blockTapped(userID: userID, name: name, surface))
                    }
                    Button("閉じる", role: .cancel) { store.send(.noticeDismissed) }
                case .failed(_, retryable: true):
                    Button("もう一度") { store.send(.retryTapped) }
                    Button("閉じる", role: .cancel) { store.send(.noticeDismissed) }
                default:
                    Button("OK", role: .cancel) { store.send(.noticeDismissed) }
                }
            } message: {
                Text(message)
            }
    }

    private var title: String {
        switch store.notice {
        case .reported: "通報を受け付けました"
        case let .blocked(name): "\(name)さんをブロックしました"
        case let .unblocked(name): "\(name)さんのブロックを解除しました"
        case .failed: "完了していません"
        case nil: ""
        }
    }

    private var message: String {
        switch store.notice {
        case let .reported(receipt, _, _): "受付番号 \(receipt)\n運営が確認します。相手には伝わりません。"
        case .blocked: "友達と、申請・お誘いを解除しました。"
        case .unblocked: "友達関係と以前のお誘いは戻りません。"
        case let .failed(text, _): text
        case nil: ""
        }
    }
}

/// People the user blocked, with unblocking (Requirement 2.4). Opened from settings.
struct BlockedPeopleView: View {
    let store: StoreOf<SafetyFeature>

    var body: some View {
        List {
            if let people = store.blocked {
                if people.isEmpty {
                    Text("ブロックしている人はいません").foregroundStyle(.secondary)
                }
                ForEach(people) { person in
                    HStack {
                        IconAvatar(systemImage: person.iconKey, size: 32)
                        Text(person.nickname)
                        Spacer()
                        Button("解除") { store.send(.unblockTapped(person)) }
                            .buttonStyle(.bordered)
                            .disabled(store.isSending)
                            .accessibilityLabel("\(person.nickname)さんのブロックを解除")
                    }
                    .frame(minHeight: HimatchMetrics.minTapTarget)
                }
            } else if store.blockedLoadFailed {
                Button("読み込めませんでした。再読み込み") { store.send(.loadBlocked) }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("ブロックした人")
        .onAppear { store.send(.loadBlocked) }
    }
}

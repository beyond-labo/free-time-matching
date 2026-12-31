import SwiftUI
import UIKit

/// Opens the share sheet for the user's invite code and reports only a completed share.
/// `ShareLink` does not tell whether the user shared or closed the sheet (ios-first-match-flow 3.2).
struct InviteShareButton: View {
    let title: String
    let code: String
    let onShared: () -> Void

    @State private var isPresented = false

    var body: some View {
        Button { isPresented = true } label: {
            Label(title, systemImage: "square.and.arrow.up")
        }
        .sheet(isPresented: $isPresented) {
            ShareSheet(text: InviteLink.shareMessage(code: code)) { completed in
                isPresented = false
                if completed { onShared() }
            }
            .ignoresSafeArea()
            .presentationDetents([.medium, .large])
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let text: String
    let onFinish: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in onFinish(completed) }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

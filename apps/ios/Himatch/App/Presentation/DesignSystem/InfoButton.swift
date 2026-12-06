import SwiftUI

/// The i button that holds explanations too long for the screen itself (product.md「画面の簡潔さ」).
/// The sheet shows a title and a few short lines.
struct InfoButton: View {
    let title: String
    let lines: [String]
    var accessibilityLabel = "説明"
    @State private var isPresented = false

    var body: some View {
        Button { isPresented = true } label: {
            Image(systemName: "info.circle")
                .font(.body)
                .foregroundStyle(HimatchColor.accent)
                .frame(width: HimatchMetrics.minTapTarget, height: HimatchMetrics.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("\(title)の説明を開きます")
        .sheet(isPresented: $isPresented) {
            InfoSheet(title: title, lines: lines)
        }
    }
}

struct InfoSheet: View {
    let title: String
    let lines: [String]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: HimatchSpacing.m) {
                ForEach(lines, id: \.self) { line in
                    Text(line).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(HimatchSpacing.l)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("閉じる") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
    }
}

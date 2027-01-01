import SwiftUI

/// The i button that holds explanations too long for the screen itself (product.md「画面の簡潔さ」).
/// The explanation opens as a small window next to the button, sized to its few short lines, and
/// closes with a tap outside it; it never takes the bottom of the screen.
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
        .popover(isPresented: $isPresented) {
            InfoPopover(title: title, lines: lines)
                // iPhone keeps the popover instead of turning it into a sheet.
                .presentationCompactAdaptation(.popover)
        }
    }
}

struct InfoPopover: View {
    let title: String
    let lines: [String]

    private static let width: CGFloat = 300
    /// Fits above or below a button in the middle of the screen, so the system does not squeeze the window beside it.
    private static let largeTextMaxHeight: CGFloat = 280

    @State private var contentHeight: CGFloat?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var height: CGFloat? {
        contentHeight.map { dynamicTypeSize.isAccessibilitySize ? min($0, Self.largeTextMaxHeight) : $0 }
    }

    /// The window takes the height of its lines. Where the system has less room above or below the
    /// button, the lines scroll instead of being cut off.
    var body: some View {
        ScrollView {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicatorsFlash(onAppear: true)
        // Narrower only where the system has less width; the lines then wrap instead of being cut off.
        .frame(idealWidth: Self.width, maxWidth: Self.width, idealHeight: height, maxHeight: height)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: HimatchSpacing.xs) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: HimatchSpacing.xs) {
                    Circle()
                        .fill(HimatchColor.accent)
                        .frame(width: 5, height: 5)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                        .accessibilityHidden(true)
                    Text(line)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(HimatchSpacing.m)
        .frame(maxWidth: Self.width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

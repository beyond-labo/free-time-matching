import SwiftUI

extension ProfileIconColor {
    /// Fixed in light and dark: each keeps the white symbol on it at a contrast of 3:1 or more.
    var color: Color {
        switch self {
        case .indigo: Color(red: 0.35, green: 0.34, blue: 0.84)
        case .blue: Color(red: 0.04, green: 0.42, blue: 0.90)
        case .teal: Color(red: 0.05, green: 0.53, blue: 0.58)
        case .green: Color(red: 0.16, green: 0.55, blue: 0.29)
        case .orange: Color(red: 0.85, green: 0.40, blue: 0.04)
        case .red: Color(red: 0.83, green: 0.20, blue: 0.18)
        case .pink: Color(red: 0.84, green: 0.22, blue: 0.50)
        case .brown: Color(red: 0.54, green: 0.38, blue: 0.26)
        }
    }
}

/// A person's icon from the key the API returns. The name next to it carries the meaning for VoiceOver.
struct ProfileAvatar: View {
    private struct Loaded {
        let id: UUID
        let image: UIImage
    }

    let iconKey: String?
    var size: CGFloat = 32
    @Environment(\.profileImages) private var images
    @State private var loaded: Loaded?

    private var icon: ProfileIcon? { iconKey.flatMap(ProfileIcon.init(key:)) }

    var body: some View {
        ProfileIconFace(icon: icon, image: uploadedImage, size: size)
            .task(id: iconKey) {
                guard case let .image(id) = icon, loaded?.id != id, let image = await images?.image(id) else { return }
                loaded = Loaded(id: id, image: image)
            }
    }

    private var uploadedImage: UIImage? {
        guard case let .image(id) = icon else { return nil }
        return loaded?.id == id ? loaded?.image : images?.cached(id)
    }
}

extension View {
    /// Marks a chosen icon. The gap keeps the ring visible around an icon of a similar color.
    func iconSelection(_ isSelected: Bool) -> some View {
        padding(4)
            .overlay(Circle().strokeBorder(isSelected ? HimatchColor.accent : .clear, lineWidth: 2.5))
            .overlay(alignment: .bottomTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(.white, HimatchColor.accent)
                        .background(Circle().fill(HimatchColor.elevatedSurface))
                        .accessibilityHidden(true)
                }
            }
    }
}

/// The circle itself. Without a known icon, or until an image arrives, it shows a neutral person.
struct ProfileIconFace: View {
    let icon: ProfileIcon?
    var image: UIImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if case let .template(template, color) = icon {
                symbol(template.rawValue).background(color.color)
            } else {
                symbol("person.fill").background(Color(uiColor: .systemGray))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
    }
}

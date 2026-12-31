import PhotosUI
import SwiftUI

/// Chooses a photo, or a template and its color. Used while signing up and when editing the profile.
/// The system photo picker hands over only the chosen photo, so the app asks for no photo permission.
struct ProfileIconSection: View {
    let choice: ProfileIconChoice
    var allowsPhoto = true
    let onChoose: (ProfileIconChoice) -> Void

    @State private var pickedPhoto: PhotosPickerItem?
    @State private var isPreparing = false
    @State private var photoFailed = false

    private var template: (icon: PresetProfileIcon, color: ProfileIconColor)? {
        guard case let .icon(.template(icon, color)) = choice else { return nil }
        return (icon, color)
    }

    var body: some View {
        Section {
            preview
                .frame(maxWidth: .infinity)
                .overlay { if isPreparing { ProgressView() } }
            if allowsPhoto {
                PhotosPicker(selection: $pickedPhoto, matching: .images) {
                    Label("写真を選ぶ", systemImage: "photo")
                }
                .disabled(isPreparing)
                .onChange(of: pickedPhoto) { _, item in
                    if let item { usePhoto(item) }
                }
            }
            if photoFailed {
                Label("この写真は使えませんでした。別の写真を選んでください。", systemImage: "exclamationmark.circle.fill")
                    .font(HimatchFont.caption)
                    .foregroundStyle(HimatchColor.danger)
            }
            templates
            if let template { colors(template.icon, selected: template.color) }
        } header: {
            Text("アイコン")
        } footer: {
            Text("友達と、友達申請の相手に表示されます。")
        }
    }

    @ViewBuilder private var preview: some View {
        switch choice {
        case let .icon(icon):
            ProfileAvatar(iconKey: icon.key, size: 88)
        case let .newImage(jpeg):
            ProfileIconFace(icon: nil, image: UIImage(data: jpeg), size: 88)
        }
    }

    private var templates: some View {
        grid {
            ForEach(PresetProfileIcon.allCases, id: \.self) { icon in
                let color = template?.color ?? .indigo
                option("\(icon.label)のアイコン", isSelected: template?.icon == icon) {
                    choose(.template(icon, color))
                } label: {
                    ProfileIconFace(icon: .template(icon, color), size: 48)
                }
            }
        }
    }

    private func colors(_ icon: PresetProfileIcon, selected: ProfileIconColor) -> some View {
        grid {
            ForEach(ProfileIconColor.allCases, id: \.self) { color in
                option(color.label, isSelected: color == selected) {
                    choose(.template(icon, color))
                } label: {
                    Circle().fill(color.color).frame(width: 32, height: 32)
                }
            }
        }
    }

    private func grid(@ViewBuilder content: () -> some View) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 60), spacing: HimatchSpacing.xs)], spacing: HimatchSpacing.xs,
            content: content
        )
        .padding(.vertical, HimatchSpacing.xxs)
    }

    private func option(
        _ name: String, isSelected: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> some View
    ) -> some View {
        Button(action: action) {
            label()
                .padding(4)
                .overlay(Circle().strokeBorder(isSelected ? HimatchColor.accent : .clear, lineWidth: 2.5))
                .overlay(alignment: .bottomTrailing) {
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.body)
                            .foregroundStyle(.white, HimatchColor.accent)
                            .accessibilityHidden(true)
                    }
                }
                .frame(minWidth: HimatchMetrics.minTapTarget, minHeight: HimatchMetrics.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func choose(_ icon: ProfileIcon) {
        photoFailed = false
        onChoose(.icon(icon))
    }

    private func usePhoto(_ item: PhotosPickerItem) {
        isPreparing = true
        photoFailed = false
        Task {
            let photo = try? await item.loadTransferable(type: Data.self)
            let jpeg = await Task.detached(priority: .userInitiated) { photo.flatMap(ProfileImageCodec.prepare) }.value
            if let jpeg { onChoose(.newImage(jpeg)) } else { photoFailed = true }
            isPreparing = false
            // Lets the same photo be chosen again after switching to a template.
            pickedPhoto = nil
        }
    }
}

import PhotosUI
import SwiftUI

/// Какая из готовых аватарок выбрана: в профиле хранится уже картинка, а в окне нужно показать, что отмечено
struct ProfileAvatarArt: Hashable {
    static let storageKey = "profile_avatar_art"

    enum Kind: String, CaseIterable { case animals, icons, initials }

    let kind: Kind
    let index: Int

    var id: String { "\(kind.rawValue)-\(index)" }

    static func all(_ kind: Kind) -> [ProfileAvatarArt] {
        let count = switch kind {
        case .animals: AvatarPickerView.animals.count
        case .icons: AvatarPickerView.icons.count
        case .initials: AvatarArt.palettes.count
        }
        return (0..<count).map { ProfileAvatarArt(kind: kind, index: $0) }
    }

    /// Цвета — как в прежнем окне «Аватарка»
    func picture(initial: String) -> AvatarArt {
        switch kind {
        case .animals: AvatarArt(content: .emoji(AvatarPickerView.animals[index]), palette: index)
        case .icons: AvatarArt(content: .symbol(AvatarPickerView.icons[index]), palette: index + 3)
        case .initials: AvatarArt(content: .letter(initial), palette: index)
        }
    }

    /// Для VoiceOver: эмодзи он называет сам, у значков и цветов — номер
    func spoken(initial: String) -> String {
        switch kind {
        case .animals: AvatarPickerView.animals[index]
        case .icons: String(localized: "Иконка \(index + 1)")
        case .initials: String(localized: "Буква \(initial), цвет \(index + 1)")
        }
    }

    /// Аватарка картинкой 512 × 512 — хранится как обычное фото профиля и видна везде, где фото
    @MainActor
    func image(initial: String) -> Data? {
        let renderer = ImageRenderer(content: picture(initial: initial).frame(width: 256, height: 256))
        renderer.scale = 2
        return renderer.uiImage?.pngData()
    }
}

/// «Имя и аватарка»: всё в одном окне, выбранное видно сразу
struct ProfileEditSheet: View {
    let profile: UserProfile

    private enum Source: Hashable {
        case art(ProfileAvatarArt.Kind)
        case photo
    }

    @Environment(\.dismiss) private var dismiss
    @AppStorage(ProfileAvatarArt.storageKey) private var chosen = ""
    @State private var name = ""
    @State private var source = Source.art(.animals)
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var photoFailed = false
    @FocusState private var isTyping: Bool

    /// Первая буква того, что видно в «Профиле»
    private var initial: String { profile.shownName.prefix(1).uppercased() }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 0) {
                    ProfileAvatar(profile: profile, size: 112).padding(.top, 14)
                    nameField.padding(.top, 18)
                    SettingsSegments(options: [
                        (.art(.animals), String(localized: "Животные")), (.art(.icons), String(localized: "Иконки")),
                        (.art(.initials), String(localized: "Инициалы")), (.photo, String(localized: "Фото")),
                    ], selection: $source, isInset: true)
                    .padding(.top, 16)
                    Group {
                        switch source {
                        case .art(let kind): arts(kind)
                        case .photo: photo
                        }
                    }
                    .padding(.top, 18)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
                .frame(maxWidth: PadLayout.columnWidth)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color.brandBackground.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .environment(\.isSettingsSheet, true)
        .onAppear {
            name = profile.hasOwnName ? profile.name : ""
            // Окно открывается там, откуда нынешняя аватарка: у фото — на «Фото», там же «Убрать аватарку»
            if let art = ProfileAvatarArt.Kind.allCases.first(where: { chosen.hasPrefix($0.rawValue) }) {
                source = .art(art)
            } else if profile.avatarData != nil {
                source = .photo
            }
        }
        .onChange(of: name) { _, name in rename(name) }
        .onChange(of: pickedPhoto) { _, item in if let item { load(item) } }
        .lxAlert(String(localized: "Фото не открылось"), isPresented: $photoFailed) {
            Button("Понятно", role: .cancel) {}
        } message: {
            Text("Выберите другое или попробуйте ещё раз, когда появится интернет: фото может лежать в iCloud.")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Имя и аватарка")
                .scaledFont(size: AppDesign.isSketch ? 28 : 24, weight: .semibold, design: AppDesign.isSketch ? .rounded : .serif)
                .foregroundStyle(Color.brandDark)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            BookPillButton(title: String(localized: "Готово")) { dismiss() }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 8)
        .frame(maxWidth: PadLayout.columnWidth)
    }

    // MARK: - Имя

    private var nameField: some View {
        HStack(spacing: 12) {
            Text("Имя").foregroundStyle(Color.brandMuted)
            // Своего имени нет — видно, как читатель назван сейчас
            TextField(String(localized: "Читатель"), text: $name)
                .foregroundStyle(Color.brandDark)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .focused($isTyping)
            if !name.isEmpty {
                Button {
                    Haptics.tap()
                    name = ""
                    isTyping = true
                } label: {
                    Image(systemName: "xmark")
                        .scaledFont(size: 15, weight: .medium)
                        .foregroundStyle(Color.brandMuted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.sheet)
                .padding(.trailing, -12)
                .accessibilityLabel("Стереть имя")
            }
        }
        .scaledFont(size: 16)
        .padding(.horizontal, 16)
        .frame(minHeight: 54)
        .background(Color.brandFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .sketchFrame(AppDesign.isSketch, radius: 18, offset: 2)
        .contentShape(Rectangle())
        .onTapGesture { isTyping = true }
    }

    /// Аватарка с буквой меняется вместе с именем
    private func rename(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespaces)
        let old = initial
        profile.name = text.isEmpty ? UserProfile.unnamed : text
        if initial != old, let art = ProfileAvatarArt.all(.initials).first(where: { $0.id == chosen }) {
            profile.avatarData = art.image(initial: initial)
        }
    }

    // MARK: - Аватарка

    private func arts(_ kind: ProfileAvatarArt.Kind) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 4), spacing: 14) {
            ForEach(ProfileAvatarArt.all(kind), id: \.self) { art in
                let isOn = profile.avatarData != nil && art.id == chosen
                Button {
                    Haptics.tap()
                    guard let data = art.image(initial: initial) else { return }
                    profile.avatarData = data
                    chosen = art.id
                } label: {
                    art.picture(initial: initial)
                        .frame(width: 62, height: 62)
                        .padding(5)
                        .overlay { if isOn { Circle().strokeBorder(SettingsStyle.accent, lineWidth: 2.5) } }
                        .contentShape(Circle())
                }
                .buttonStyle(.sheet)
                .accessibilityLabel(art.spoken(initial: initial))
                .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
            }
        }
    }

    private var photo: some View {
        // Подпись PhotosPicker — Sendable-замыкание: что показать, решаем заранее
        let title = profile.avatarData != nil && chosen.isEmpty ? String(localized: "Выбрать другое фото") : String(localized: "Выбрать фото")
        let accent = SettingsStyle.accent
        return VStack(spacing: 4) {
            PhotosPicker(selection: $pickedPhoto, matching: .images) {
                HStack(spacing: 9) {
                    Image(systemName: "photo")
                    Text(title)
                }
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(accent)
                .frame(maxWidth: .infinity, minHeight: 54)
                .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(accent, lineWidth: 1.5) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if profile.avatarData != nil {
                Button {
                    Haptics.tap()
                    profile.avatarData = nil
                    chosen = ""
                } label: {
                    Text("Убрать аватарку")
                        .scaledFont(size: 16, weight: .medium)
                        .foregroundStyle(Color.brandMuted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.sheet)
            }
        }
    }

    /// Фото уменьшается до размера аватарки: снимок на 12 мегапикселей в профиле ни к чему
    private func load(_ item: PhotosPickerItem) {
        Task {
            defer { pickedPhoto = nil }
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let picture = await Task.detached(priority: .userInitiated, operation: { UIImage.avatar(from: data) }).value else {
                photoFailed = true
                return
            }
            profile.avatarData = picture
            chosen = ""
        }
    }
}

private extension UIImage {
    /// Середина снимка, 512 × 512, JPEG
    nonisolated static func avatar(from data: Data) -> Data? {
        guard let image = ComicBook.thumbnail(data, maxPixel: 1024) else { return nil }
        let side = min(image.width, image.height)
        let square = CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)
        guard let part = image.cropping(to: square) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: min(side, 512), height: min(side, 512))
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { _ in
            UIImage(cgImage: part).draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

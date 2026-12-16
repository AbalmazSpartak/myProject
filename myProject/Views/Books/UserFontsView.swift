import SwiftUI

/// Настройки → Шрифт → Управление шрифтами: добавить свои шрифты из «Файлов», посмотреть и удалить
struct UserFontsView: View {
    /// Общий со вкладкой «Шрифт» список: добавили здесь — шрифт сразу в её меню
    @Binding var families: [UserFontStore.Family]
    @State private var isImporting = false
    @State private var failure: String?

    var body: some View {
        List {
            Section {
                Button { isImporting = true } label: {
                    Label("Добавить шрифт", systemImage: "plus")
                        .foregroundColor(.brandTint)
                }
            } footer: {
                Text("Файлы .ttf, .otf, .ttc, .woff и .woff2 из «Файлов». Шрифты хранятся только на этом устройстве и появляются в списках «Шрифт с засечками» и «Шрифт без засечек».")
            }
            Section(String(localized: "Добавленные")) {
                if families.isEmpty {
                    Text("Своих шрифтов пока нет.")
                        .foregroundColor(.brandMuted)
                } else {
                    ForEach(families) { row($0) }
                        .onDelete { offsets in
                            offsets.map { families[$0] }.forEach(UserFontStore.delete)
                            families = UserFontStore.families()
                        }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.brandBackground.ignoresSafeArea())
        .navigationTitle("Управление шрифтами")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $isImporting, allowedContentTypes: UserFontStore.contentTypes,
                      allowsMultipleSelection: true, onCompletion: add)
        .lxAlert(String(localized: "Шрифт не добавлен"), isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func row(_ family: UserFontStore.Family) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(family.name)
                .font(Font(ReaderFontCatalog.font(family: family.name, serif: true,
                                                  weight: ReaderFontCatalog.regularWeight, size: 19) as CTFont))
                .foregroundColor(.brandDark)
            Text(details(family))
                .scaledFont(size: 13)
                .foregroundColor(.brandMuted)
        }
        .padding(.vertical, 4)
    }

    private func details(_ family: UserFontStore.Family) -> String {
        var parts = [family.styles.joined(separator: ", "),
                     ByteCountFormatter.string(fromByteCount: Int64(family.bytes), countStyle: .file)]
        if family.isMonospaced { parts.append(String(localized: "моноширинный")) }
        if !family.hasCyrillic { parts.append(String(localized: "без русских букв")) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func add(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else { return }
        var failed: [String] = []
        for url in urls {
            do { _ = try UserFontStore.add(url) } catch { failed.append(url.lastPathComponent) }
        }
        families = UserFontStore.families()
        if !failed.isEmpty {
            failure = String(localized: "\(failed.joined(separator: ", ")) — это не файл шрифта или он повреждён.")
        }
    }
}

import SwiftData
import SwiftUI

/// Из чего складывается «Место на iPhone»; у каждой части — свой тон в полосе и свой экран с корзинами
enum StoragePart: Int, CaseIterable, Identifiable {
    case voices, live, recorded, books, copies

    var id: Self { self }

    var title: String {
        switch self {
        case .voices: String(localized: "Голоса")
        case .live: String(localized: "Живой голос")
        case .recorded: String(localized: "Записанные главы")
        case .books: String(localized: "Книги")
        case .copies: String(localized: "Страховочные копии")
        }
    }

    func bytes(_ usage: StorageUsage) -> Int64 {
        switch self {
        case .voices: usage.voicesBytes
        case .live: usage.liveBytes
        case .recorded: usage.recordedBytes
        case .books: usage.booksBytes
        case .copies: usage.copiesBytes
        }
    }
}

/// «Место на iPhone»: сколько занимают голоса, записи и книги; строка открывает подробности
struct StorageView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var books: [Book]
    @State private var part: StoragePart?

    var body: some View {
        let usage = StorageMeter.shared.usage
        SettingsPage(title: String(localized: "Место на iPhone")) {
            total(usage)
            SettingsGroup {
                ForEach(parts(usage)) { row($0, usage) }
            }
            .padding(.top, 14)
            SettingsNote(text: String(localized: "Нажмите на строку, чтобы увидеть, что внутри, и удалить лишнее. Место в книге, закладки и заметки при этом останутся."))
        }
        .onAppear { StorageMeter.shared.refresh(modelContext.container) }
        .navigationDestination(item: $part) { StorageDetailsView(part: $0) }
    }

    /// Страховочные копии — только если они есть: восстанавливаются из файла редко
    private func parts(_ usage: StorageUsage?) -> [StoragePart] {
        StoragePart.allCases.filter { $0 != .copies || (usage?.copiesBytes ?? 0) > 0 }
    }

    private func total(_ usage: StorageUsage?) -> some View {
        BookPanel(radius: SettingsStyle.radius) {
            VStack(alignment: .leading, spacing: 0) {
                Text(usage.map { BookAudioText.size($0.total) } ?? "…")
                    .scaledFont(size: 34, weight: .semibold)
                    .foregroundStyle(Color.brandDark)
                Text("занимают книги, голоса и записи")
                    .scaledFont(size: 14)
                    .foregroundStyle(Color.brandMuted)
                    .padding(.top, 2)
                    .padding(.bottom, 14)
                StorageBar(shares: parts(usage).map { part in (part.rawValue, usage.map(part.bytes) ?? 0) })
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func row(_ part: StoragePart, _ usage: StorageUsage?) -> some View {
        let bytes = usage.map(part.bytes) ?? 0
        let label = HStack(spacing: 13) {
            SettingsSwatch(index: part.rawValue)
            SettingsLabel(title: part.title, detail: usage.map { bytes > 0 ? detail(part, $0) : String(localized: "пока ничего нет") } ?? "…",
                          value: bytes > 0 ? BookAudioText.size(bytes) : nil)
        }
        if bytes > 0 {
            Button {
                Haptics.tap()
                self.part = part
            } label: {
                HStack(spacing: 8) {
                    label
                    SettingsArrow()
                }
                .settingsRowPadding()
            }
            .settingsButton()
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
        } else {
            label
                .settingsRowPadding()
                .accessibilityElement(children: .combine)
        }
    }

    /// «Kokoro и Дмитрий», «Peter Pan, 5 глав», «3 книги, 40 глав»
    private func detail(_ part: StoragePart, _ usage: StorageUsage) -> String {
        switch part {
        case .voices: VoiceDownload.installed.map(\.installedTitle).formatted(.list(type: .and))
        case .live: chapters(usage.live)
        case .recorded: chapters(usage.recorded)
        case .books: BookCounts.books(books.count)
        case .copies: String(localized: "сделаны перед восстановлением")
        }
    }

    private func chapters(_ shares: [StorageUsage.Share]) -> String {
        let count = shares.reduce(0) { $0 + $1.chapters }
        let name = shares.count == 1 ? StorageDetailsView.title(shares[0].id, books) : BookCounts.books(shares.count)
        // Ноль — главу начали записывать и не закончили
        return count > 0 ? "\(name), \(BookCounts.chapters(count))" : name
    }
}

/// Полоса из частей; самая маленькая — не тоньше четырёх точек
private struct StorageBar: View {
    let shares: [(tone: Int, bytes: Int64)]
    @Environment(\.colorScheme) private var colorScheme

    private static let gap: CGFloat = 2
    private static let least: CGFloat = 4

    var body: some View {
        let shares = shares.filter { $0.bytes > 0 }
        GeometryReader { proxy in
            let widths = Self.widths(shares.map(\.bytes), in: proxy.size.width)
            HStack(spacing: Self.gap) {
                ForEach(shares.indices, id: \.self) { index in
                    Rectangle()
                        .fill(SettingsTone.color(shares[index].tone, colorScheme))
                        .frame(width: widths[index])
                }
            }
        }
        .frame(height: 14)
        .background(Color.brandFill)
        .clipShape(Capsule())
        .overlay { if AppDesign.isSketch { Capsule().stroke(NewStyle.outline, lineWidth: 1.5) } }
        .accessibilityHidden(true)
    }

    private static func widths(_ bytes: [Int64], in width: CGFloat) -> [CGFloat] {
        let total = bytes.reduce(0, +)
        guard total > 0 else { return bytes.map { _ in 0 } }
        let free = max(width - gap * CGFloat(bytes.count - 1), 0)
        let exact = bytes.map { free * CGFloat(Double($0) / Double(total)) }
        // Тонким добавляем до наименьшей ширины за счёт остальных
        let added = exact.filter { $0 < least }.reduce(0) { $0 + least - $1 }
        let wide = exact.filter { $0 >= least }.reduce(0, +)
        guard wide > added else { return exact }
        return exact.map { $0 < least ? least : $0 - added * $0 / wide }
    }
}

/// Что внутри одной части и корзина у каждой строки
struct StorageDetailsView: View {
    let part: StoragePart

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var books: [Book]
    @State private var removing: Removal?

    /// Что удаляют — для вопроса «точно?»
    private struct Removal {
        let title: String
        let message: String
        let action: () -> Void
    }

    private var usage: StorageUsage { StorageMeter.shared.usage ?? StorageUsage() }

    var body: some View {
        SettingsPage(title: part.title) {
            switch part {
            case .voices:
                DownloadedVoices()
                SettingsNote(text: String(localized: "Удалённый голос можно скачать снова: «Профиль» → «Озвучка»."))
            case .live:
                SettingsGroup { ForEach(usage.live, content: live) }
                SettingsNote(text: String(localized: "Записи дикторов из интернета, скачанные на iPhone. Удалённую можно слушать онлайн или скачать снова."))
            case .recorded:
                SettingsGroup { ForEach(usage.recorded, content: recorded) }
                SettingsNote(text: String(localized: "Главы, которые iPhone заранее озвучил нейроголосом. Без них книга читается вслух как обычно."))
            case .books:
                library
            case .copies:
                SettingsGroup { ForEach(usage.copies, content: copy) }
                SettingsNote(text: String(localized: "Приложение само сохраняет такую копию перед восстановлением из файла: если вернулось не то, из неё можно восстановить прежнее. Она лежит в «Файлах»: «На iPhone» → «\(AppBrand.name)»."))
            }
        }
        .onChange(of: part.bytes(usage)) { _, bytes in if bytes == 0 { dismiss() } }
        .lxAlert(removing?.title ?? "", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Отмена", role: .cancel) {}
            Button("Удалить", role: .destructive) {
                removing?.action()
                StorageMeter.shared.refresh(modelContext.container)
            }
        } message: {
            Text(removing?.message ?? "")
        }
    }

    /// Название книги; её уже удалили — то, что запомнила статистика, или просто «Удалённая книга»
    static func title(_ id: UUID, _ books: [Book]) -> String {
        if let book = books.first(where: { $0.id == id }) { return book.title }
        return ReadingTime.shared.log.titles[id.uuidString].map { String(localized: "\($0) (удалена)") } ?? String(localized: "Удалённая книга")
    }

    private func row(_ title: String, _ detail: String, isBusy: Bool = false, removal: Removal) -> some View {
        SettingsRow(label: SettingsLabel(title: title, detail: detail)) {
            SettingsTrash(title: String(localized: "Удалить: \(title)"), isEnabled: !isBusy) { removing = removal }
        }
    }

    // MARK: - Записи

    private func live(_ share: StorageUsage.Share) -> some View {
        let size = BookAudioText.size(share.bytes)
        return row(Self.title(share.id, books), share.chapters > 0 ? "\(BookCounts.chapters(share.chapters)), \(size)" : size,
                   removal: Removal(title: String(localized: "Удалить запись диктора?"),
                                    message: String(localized: "Освободится \(size). Книга, закладки и заметки останутся, запись можно скачать снова.")) {
            LiveAudioDownloader.shared.discard(share.id)
        })
    }

    private func recorded(_ share: StorageUsage.Share) -> some View {
        let size = BookAudioText.size(share.bytes)
        let isRecording = AudiobookRecorder.shared.isRecording(share.id)
        let detail = if isRecording {
            String(localized: "идёт запись, \(size)")
        } else if share.chapters > 0 {
            "\(BookCounts.chapters(share.chapters)), \(size)"
        } else {
            String(localized: "глава не дописана, \(size)")
        }
        return row(Self.title(share.id, books), detail, isBusy: isRecording,
                   removal: Removal(title: String(localized: "Удалить записанные главы?"),
                                    message: String(localized: "Освободится \(size). Книга, закладки и заметки останутся, главы можно записать снова.")) {
            AudiobookRecorder.shared.discard(share.id)
        })
    }

    // MARK: - Книги и копии

    @ViewBuilder
    private var library: some View {
        let ids = Set(books.map(\.id))
        let left = usage.books.filter { !ids.contains($0.id) }
        SettingsGroup {
            ForEach(usage.books.filter { ids.contains($0.id) }) { share in
                SettingsRow(label: SettingsLabel(title: Self.title(share.id, books), value: BookAudioText.size(share.bytes))) {}
                    .accessibilityElement(children: .combine)
            }
        }
        SettingsNote(text: String(localized: "Книгу удаляют в «Библиотеке»: нажмите на обложку и подержите, затем выберите «Удалить книгу»."))
        if !left.isEmpty {
            SettingsGroup(title: String(localized: "От удалённых книг"),
                          note: String(localized: "Страницы и картинки остались на iPhone, а самих книг в библиотеке нет.")) {
                ForEach(left) { share in
                    let size = BookAudioText.size(share.bytes)
                    row(Self.title(share.id, books), size,
                        removal: Removal(title: String(localized: "Удалить файлы?"), message: String(localized: "Освободится \(size). Книг в библиотеке это не изменит.")) {
                        ComicStore.delete(book: share.id)
                        BookFigureStore.delete(book: share.id)
                        BookFontStore.delete(book: share.id)
                    })
                }
            }
        }
    }

    private func copy(_ copy: StorageUsage.SafetyCopy) -> some View {
        let size = BookAudioText.size(copy.bytes)
        return row(copy.date.formatted(date: .long, time: .shortened), size,
                   removal: Removal(title: String(localized: "Удалить копию?"),
                                    message: String(localized: "Освободится \(size). Вернуть данные, которые были до восстановления, будет уже нельзя.")) {
            try? FileManager.default.removeItem(at: copy.url)
        })
    }
}

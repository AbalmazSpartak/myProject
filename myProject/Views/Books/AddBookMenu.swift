import SwiftUI

/// Откуда добавить книгу: меню «＋ Добавить книгу» в библиотеке
enum BookSource: String, CaseIterable, Identifiable {
    case file, catalog, text, opds

    var id: Self { self }

    var title: String {
        switch self {
        case .file: String(localized: "Из файла")
        case .catalog: String(localized: "Из каталога Gutenberg")
        case .text: String(localized: "Из вставленного текста")
        case .opds: String(localized: "Каталоги OPDS")
        }
    }

    var icon: String {
        switch self {
        case .file: "folder"
        case .catalog: "books.vertical"
        case .text: "doc.on.clipboard"
        case .opds: "building.columns"
        }
    }

    /// После этого пункта в меню — черта: дальше источники из интернета
    var endsLocalGroup: Bool { self == .text }
}

/// Меню источников вместо одной кнопки: label — вид кнопки или карточки, onPick — выбранный источник
struct AddBookMenu<Label: View>: View {
    let onPick: (BookSource) -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Menu {
            ForEach(BookSource.allCases) { source in
                Button { onPick(source) } label: { SwiftUI.Label(source.title, systemImage: source.icon) }
                if source.endsLocalGroup { Divider() }
            }
        } label: {
            label()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
    }
}

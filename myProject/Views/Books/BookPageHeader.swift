import SwiftUI

/// Верх страницы книги: обложка слева, рядом название, автор, серия и «Уровень ≈ B2 · по силам ›»
struct BookPageHeader: View {
    let book: Book
    let difficulty: BookDifficulty?
    let personal: BookPersonalFit?
    /// Крупный текст: обложка меньше, уровень — под шапкой
    var isLarge = false
    /// Невысокий экран: обложка меньше, чтобы карточка места поместилась целиком
    var isShort = false
    let onLevel: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private var coverWidth: CGFloat {
        if PadLayout.isPad { return 140 }
        return isLarge || isShort ? 84 : 96
    }
    /// Длинное название — от верха обложки, короткое — по её середине
    private var isTall: Bool { book.title.count > 24 || (!book.subtitle.isEmpty && !book.series.isEmpty) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if typeSize.isAccessibilitySize {
                cover
                titles
            } else {
                HStack(alignment: isTall ? .top : .center, spacing: 18) {
                    cover
                    VStack(alignment: .leading, spacing: 0) {
                        titles
                        if !isLarge { level.padding(.top, isTall ? 8 : 11) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if isLarge { level }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var cover: some View {
        if AppDesign.isSketch {
            NewCover(book: book)
                .frame(width: coverWidth)
                .padding(.trailing, 4)
        } else {
            Color.clear
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .frame(width: coverWidth)
                .overlay { BookCover(data: book.coverData, title: book.title) }
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.brandDark.opacity(0.14), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.28), radius: 12, x: 0, y: 8)
        }
    }

    // MARK: - Название

    private var titles: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(book.title)
                .scaledFont(size: Self.titleSize(book.title), weight: .semibold, design: .serif)
                .foregroundStyle(Color.brandDark)
                .lineLimit(6)
                .accessibilityAddTraits(.isHeader)
            if !book.subtitle.isEmpty {
                Text(book.subtitle)
                    .scaledFont(size: 15, design: .serif)
                    .foregroundStyle(Color.brandDark.opacity(0.8))
                    .lineLimit(3)
            }
            if !book.author.isEmpty {
                Text(book.author)
                    .scaledFont(size: 16)
                    .foregroundStyle(Color.brandMuted)
                    .lineLimit(2)
            }
            if let seriesLine {
                Text(seriesLine)
                    .scaledFont(size: 14)
                    .foregroundStyle(Color.brandMuted)
                    .lineLimit(2)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Короткое название — крупно; длинное или с длинным словом — мельче, чтобы слова не рвались.
    /// Русские буквы шире английских
    static func titleSize(_ title: String) -> CGFloat {
        let longest = title.split(whereSeparator: \.isWhitespace).map(\.count).max() ?? 0
        let size: CGFloat = title.count <= 24 && longest <= 12 ? 34 : title.count <= 60 && longest <= 17 ? 25 : 21
        let isCyrillic = title.unicodeScalars.contains { (0x400...0x4FF).contains($0.value) }
        return isCyrillic ? (size * 0.88).rounded() : size
    }

    /// «Хроники Нарнии · книга 2 из 7»
    private var seriesLine: String? {
        let series = book.series
        guard !series.isEmpty else { return nil }
        let number = BookMetadata.numberText(book.seriesIndex)
        if number.isEmpty { return String(localized: "Серия: \(series)") }
        if let total = book.seriesTotal { return String(localized: "\(series) · книга \(number) из \(total)") }
        return String(localized: "\(series) · книга \(number)")
    }

    // MARK: - Уровень

    /// «Уровень ≈ B2 · по силам»; своего уровня читатель не выбрал — без оценки
    @ViewBuilder
    private var level: some View {
        if let difficulty {
            let name = String(localized: "Уровень ") + (difficulty.isApproximate ? "≈ " : "") + difficulty.label
            Button(action: onLevel) {
                HStack(spacing: 5) {
                    Text(personal.map { "\(name) · \($0.verdict.title.lowercased())" } ?? name)
                        .multilineTextAlignment(.leading)
                    Image(systemName: "chevron.right")
                        .scaledFont(size: 11, weight: .bold)
                }
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(AppDesign.isSketch ? Color.brandDark : Color.brandOnSoft)
                .padding(.leading, 13)
                .padding(.trailing, 10)
                .padding(.vertical, 6)
                .frame(minHeight: 34)
                .background(AppDesign.isSketch ? NewStyle.pastels[1] : Color.brandAccent, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                .sketchFrame(AppDesign.isSketch, radius: 17, offset: 2)
                // Нажимать удобнее по 44
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, -5)
            .accessibilityHint("Что значит уровень и как его считали")
        }
    }
}

import SwiftUI

/// «Вы остановились здесь»: глава, сколько до её конца, фраза, лента глав, сколько прочитано и осталось.
/// Пока текст разбирается, неизвестное — серыми полосками той же высоты: карточка не прыгает
struct BookPlaceCard: View {
    let book: Book
    /// nil — текст ещё разбирается
    let outline: BookOutline?
    /// Сколько строк фразы показывать: на невысоком экране меньше
    var phraseLines = 3

    var body: some View {
        let place = outline?.place(at: book.position)
        // Книга одним куском (статья, рассказ): главы называть нечего
        let showsChapter = (outline?.chapters.count ?? 2) > 1
        BookPageCard {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("Вы остановились здесь")
                    Spacer(minLength: 0)
                    date
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Вы остановились здесь")
                    date
                }
            }
            .scaledFont(size: 13)
            .foregroundStyle(Color.brandMuted)
            if showsChapter {
                line(outline.flatMap { outline in place.map { title(outline, $0) } }, sample: "The Flight")
                    .scaledFont(size: 24, weight: .semibold, design: .serif)
                    .foregroundStyle(Color.brandDark)
                    .lineLimit(3)
                    .padding(.top, 6)
                line(outline.flatMap { outline in place.map { subtitle(outline, $0) } }, sample: "Глава 4 из 17, до конца главы")
                    .scaledFont(size: 14)
                    .foregroundStyle(Color.brandMuted)
                    .padding(.top, 2)
            }
            if outline == nil || phrase != nil {
                line(phrase, sample: Self.samplePhrase)
                    .scaledFont(size: 18, design: .serif)
                    .lineSpacing(4)
                    .foregroundStyle(Color.brandDark)
                    .lineLimit(phraseLines)
                    .padding(.top, 9)
            }
            Group {
                if let outline {
                    ChapterStrip(lengths: outline.chapterLengths, place: place)
                } else {
                    BookProgressBar(value: book.progress)
                }
            }
            .padding(.top, 17)
            footer(place)
                .padding(.top, 12)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var date: some View {
        if let date = book.lastOpenedAt { Text(BookTime.date(date)) }
    }

    private static let samplePhrase = "Indeed a million golden arrows were pointing it out to the children, all directed by their friend the sun, who wanted them to be"

    private func line(_ text: String?, sample: String) -> some View {
        Text(text ?? sample)
            .redacted(reason: text == nil ? .placeholder : [])
            .fixedSize(horizontal: false, vertical: true)
    }

    private var phrase: String? { outline?.phrase(at: book.position) }

    /// «The Flight»; у главы с одним номером — «Глава 4 из 60»
    private func title(_ outline: BookOutline, _ place: BookOutline.Place) -> String {
        guard !outline.hasOwnName(place.chapter), let number = outline.numberText(of: place.chapter) else { return outline.name(of: place.chapter) }
        return number
    }

    /// «Глава 4 из 17 · до конца главы 8 мин»
    private func subtitle(_ outline: BookOutline, _ place: BookOutline.Place) -> String {
        let left = BookTime.text(minutes: BookTime.reading(words: place.chapterWordsLeft))
        guard let number = outline.numberText(of: place.chapter) else { return String(localized: "До конца раздела \(left)") }
        return outline.hasOwnName(place.chapter) ? String(localized: "\(number) · до конца главы \(left)") : String(localized: "До конца главы \(left)")
    }

    /// «24% книги» и «осталось ≈ 2 ч 43 мин»; крупный текст — друг под другом
    private func footer(_ place: BookOutline.Place?) -> some View {
        let percent = Text("\(Int((book.progress * 100).rounded()))% книги")
        let left = line(place.map(remaining), sample: "осталось ≈ 2 ч 43 мин")
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                percent
                Spacer(minLength: 0)
                left
            }
            VStack(alignment: .leading, spacing: 2) {
                percent
                left
            }
        }
        .scaledFont(size: 16, weight: .semibold)
        .foregroundStyle(Color.brandDark)
    }

    private func remaining(_ place: BookOutline.Place) -> String {
        let minutes = BookTime.reading(words: place.wordsLeft)
        return minutes < 1 ? String(localized: "дочитана") : String(localized: "осталось ≈ \(BookTime.text(minutes: minutes))")
    }
}

/// Книгу ещё не открывали: первая фраза, сколько в ней глав и сколько её читать и слушать
struct BookBeginningCard: View {
    let outline: BookOutline?
    /// Скорость озвучки из настроек; nil — озвучки у книги нет
    let speed: Double?

    var body: some View {
        BookPageCard {
            Text("Начинается так")
                .scaledFont(size: 13)
                .foregroundStyle(Color.brandMuted)
            if let opening = outline.map({ $0.opening() }) ?? "All children, except one, grow up." {
                Text(opening)
                    .scaledFont(size: 21, design: .serif)
                    .lineSpacing(4)
                    .foregroundStyle(Color.brandDark)
                    .lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
                    .redacted(reason: outline == nil ? .placeholder : [])
                    .padding(.top, 6)
            }
            ChapterStrip(lengths: outline?.chapterLengths ?? [1])
                .padding(.top, 16)
            VStack(spacing: 4) {
                row(String(localized: "Прочитать глазами"), minutes: outline.map { BookTime.reading(words: $0.words) })
                if let speed {
                    row(String(localized: "Прослушать на \(ReaderSpeech.speedTitle(speed))"),
                        minutes: outline.map { BookTime.listening(characters: $0.characters, speed: speed) })
                }
            }
            .padding(.top, 12)
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ title: String, minutes: Double?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .scaledFont(size: 14)
                .foregroundStyle(Color.brandMuted)
            Spacer(minLength: 0)
            Text(verbatim: "≈ \(BookTime.text(minutes: minutes ?? 200))")
                .scaledFont(size: 16, weight: .semibold)
                .foregroundStyle(Color.brandDark)
                .redacted(reason: minutes == nil ? .placeholder : [])
        }
    }
}

/// Комикс или скан «как фото»: глав и времени нет, есть страницы
struct ComicPlaceCard: View {
    let book: Book

    var body: some View {
        BookPageCard {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Страница \(min(book.position + 1, book.paragraphCount)) из \(book.paragraphCount)")
                Spacer(minLength: 0)
                Text(verbatim: "\(Int((book.progress * 100).rounded()))%")
            }
            .scaledFont(size: 16, weight: .semibold)
            .foregroundStyle(Color.brandDark)
            BookProgressBar(value: book.progress)
                .padding(.top, 12)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Книгу добавили ради «Живого голоса», а каталог текст не отдал
struct BookPendingCard: View {
    let isLoading: Bool
    let error: String?
    let onLoad: () -> Void

    var body: some View {
        BookPageCard {
            Text("Текст книги ещё не скачан")
                .scaledFont(size: 16, weight: .semibold)
                .foregroundStyle(Color.brandDark)
            Text("Project Gutenberg не отвечал. Живой голос уже можно слушать.")
                .scaledFont(size: 14)
                .foregroundStyle(Color.brandMuted)
                .padding(.top, 3)
            if let error {
                Text(error)
                    .scaledFont(size: 14)
                    .foregroundStyle(Color.statusLearning)
                    .padding(.top, 8)
            }
            Group {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 52)
                } else {
                    LXButton(title: String(localized: "Загрузить текст"), systemImage: "arrow.down.circle", style: .soft, action: onLoad)
                }
            }
            .padding(.top, 13)
        }
    }
}

/// Сплошная полоса прогресса в стиле ленты глав
struct BookProgressBar: View {
    let value: Double

    var body: some View {
        ChapterStrip(lengths: [1], place: BookOutline.Place(chapter: 0, fraction: value, chapterWordsLeft: 0, wordsLeft: 0), showsMark: false)
    }
}

/// Карточка страницы книги: поля и скругление одни на все
struct BookPageCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        BookPanel {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 15)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

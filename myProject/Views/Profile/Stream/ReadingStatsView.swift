import SwiftUI

/// Профиль → «Статистика»: сколько читали за неделю, месяц и год, глазами и голосом, и какие книги.
/// Без целей и серий: день без чтения — просто тонкая черта
struct ReadingStatsView: View {
    let books: [Book]
    let onOpen: (Book) -> Void

    @AppStorage("reading_stats_span") private var span = ReadingStats.Span.week
    /// День внутри показанного периода
    @State private var date = Date()
    /// Нажали на столбик — показаны его минуты и книги
    @State private var picked: Date?
    @State private var showsAllBooks = false

    /// Сколько книг видно сразу
    private static let shortList = 5

    var body: some View {
        let log = ReadingTime.shared.log
        let stats = ReadingStats(log: log, span: span, containing: date)
        let part = picked.map { ReadingStats.sum(log, from: $0, span: span) }
        VStack(alignment: .leading, spacing: 0) {
            SettingsSegments(options: ReadingStats.Span.allCases.map { ($0, title($0)) }, selection: $span)
                .padding(.top, 16)
            card(stats, part: part, isEmpty: log.isEmpty)
                .padding(.top, 14)
            bookList(part?.books ?? stats.books)
            library
            SettingsNote(text: String(localized: "Минуты идут, пока вы листаете книгу или слушаете. Хранятся только на этом iPhone."))
        }
        .onChange(of: span) { reset(to: Date()) }
    }

    private func reset(to date: Date) {
        self.date = date
        picked = nil
        showsAllBooks = false
    }

    private func title(_ span: ReadingStats.Span) -> String {
        switch span {
        case .week: String(localized: "Неделя")
        case .month: String(localized: "Месяц")
        case .year: String(localized: "Год")
        }
    }

    // MARK: - График

    private func card(_ stats: ReadingStats, part: ReadingStats.Sum?, isEmpty: Bool) -> some View {
        let time = part?.time ?? stats.total
        let minutes = ReadingStats.minutes(time)
        return BookPanel(radius: SettingsStyle.radius) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    step(-1, stats, isEnabled: stats.hasEarlier)
                    Text(picked.map { ReadingDates.day($0, span: span) } ?? ReadingDates.period(stats))
                        .scaledFont(size: 16, weight: .semibold)
                        .foregroundStyle(Color.brandDark)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                    step(1, stats, isEnabled: stats.hasLater)
                }
                .padding(.horizontal, -10)
                .padding(.top, -8)
                if isEmpty {
                    Text("Откройте книгу или включите голос, и здесь появится время чтения.")
                        .scaledFont(size: 16)
                        .foregroundStyle(Color.brandDark)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                } else {
                    Text(ReadingStats.text(minutes.total))
                        .scaledFont(size: 36, weight: .semibold)
                        .foregroundStyle(Color.brandDark)
                        .contentTransition(.numericText())
                        .padding(.top, 2)
                }
                ReadingChart(stats: stats, picked: $picked)
                    .padding(.top, 14)
                if !isEmpty {
                    legend(minutes).padding(.top, 16)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 15)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Стрелка на соседний период: назад — пока там что-то читали, вперёд — до нынешнего
    private func step(_ by: Int, _ stats: ReadingStats, isEnabled: Bool) -> some View {
        Button {
            Haptics.tap()
            reset(to: stats.date(shifted: by))
        } label: {
            Image(systemName: by < 0 ? "chevron.left" : "chevron.right")
                .scaledFont(size: 16, weight: .semibold)
                .foregroundStyle(isEnabled ? SettingsStyle.accent : Color.brandMuted)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel(by < 0 ? String(localized: "Раньше") : String(localized: "Позже"))
    }

    private func legend(_ minutes: (eyes: Int, voice: Int, total: Int)) -> some View {
        let eyes = item(0, String(localized: "Глазами"), minutes.eyes), voice = item(1, String(localized: "Голосом"), minutes.voice)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { eyes; voice }
            VStack(alignment: .leading, spacing: 7) { eyes; voice }
        }
    }

    private func item(_ index: Int, _ title: String, _ minutes: Int) -> some View {
        HStack(spacing: 7) {
            SettingsSwatch(index: index)
            Text(title)
            Text(ReadingStats.text(minutes)).fontWeight(.semibold)
        }
        .scaledFont(size: 14)
        .foregroundStyle(Color.brandDark)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Книги

    private var booksTitle: String {
        if picked != nil { return span == .year ? String(localized: "Книги за этот месяц") : String(localized: "Книги за этот день") }
        return switch span {
        case .week: String(localized: "Книги за неделю")
        case .month: String(localized: "Книги за месяц")
        case .year: String(localized: "Книги за год")
        }
    }

    @ViewBuilder
    private func bookList(_ list: [ReadingStats.Book]) -> some View {
        if !list.isEmpty {
            let shown = showsAllBooks ? list : Array(list.prefix(Self.shortList))
            let longest = max(list.first?.time.total ?? 1, 1)
            SettingsGroup(title: booksTitle) {
                ForEach(shown) { item in
                    bookRow(item, share: item.time.total / longest)
                }
                if list.count > shown.count {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showsAllBooks = true }
                    } label: {
                        SettingsRow(label: SettingsLabel(title: String(localized: "Показать все: \(list.count)"), isAction: true)) {
                            Image(systemName: "chevron.down").scaledFont(size: 13, weight: .semibold).foregroundStyle(SettingsStyle.accent)
                        }
                    }
                    .settingsButton()
                }
            }
        }
    }

    private func bookRow(_ item: ReadingStats.Book, share: Double) -> some View {
        let book = UUID(uuidString: item.id).flatMap { id in books.first { $0.id == id } }
        let title = book?.title ?? item.title
        return Button {
            if let book { onOpen(book) }
        } label: {
            HStack(spacing: 12) {
                SettingsCover(book: book, title: title)
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(title.isEmpty ? String(localized: "Без названия") : title)
                            .scaledFont(size: 16, weight: .medium)
                            .foregroundStyle(Color.brandDark)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text(ReadingStats.text(ReadingStats.minutes(item.time).total))
                            .scaledFont(size: 14)
                            .foregroundStyle(Color.brandMuted)
                            .fixedSize()
                    }
                    BookProgressBar(value: share)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .frame(minHeight: 62)
            .contentShape(Rectangle())
        }
        .settingsButton()
        .disabled(book == nil)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Библиотека

    @ViewBuilder
    private var library: some View {
        if !books.isEmpty {
            let counts = LibraryCounts(books)
            SettingsTitle(text: String(localized: "Вся библиотека"))
            BookPanel(radius: SettingsStyle.radius) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        number(counts.reading, counts.readingText).frame(maxWidth: .infinity, alignment: .leading)
                        line
                        number(counts.finished, counts.finishedText).frame(maxWidth: .infinity, alignment: .leading)
                        line
                        number(counts.untouched, counts.untouchedText).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        number(counts.reading, counts.readingText)
                        number(counts.finished, counts.finishedText)
                        number(counts.untouched, counts.untouchedText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 15)
            }
        }
    }

    private var line: some View {
        Rectangle().fill(Color.brandBorder).frame(width: 1, height: 44).padding(.trailing, 14)
    }

    private func number(_ value: Int, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value, format: .number).scaledFont(size: 26, weight: .semibold).foregroundStyle(Color.brandDark)
            Text(title).scaledFont(size: 14).foregroundStyle(Color.brandMuted).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Маленькая обложка строки; книги уже нет — плашка с первой буквой
struct SettingsCover: View {
    let book: Book?
    let title: String

    var body: some View {
        Group {
            if let book {
                BookCover(data: book.coverData, title: book.title, author: "")
            } else {
                Color.brandFill.overlay {
                    Text(title.prefix(1)).scaledFont(size: 16, weight: .semibold, design: .serif).foregroundStyle(Color.brandMuted)
                }
            }
        }
        .frame(width: 30, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay { if AppDesign.isSketch { RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(NewStyle.outline, lineWidth: 1.2) } }
        .accessibilityHidden(true)
    }
}

/// Сколько книг читаю, дочитано и не начато
struct LibraryCounts {
    let reading: Int
    let finished: Int
    let untouched: Int

    init(_ books: [Book]) {
        finished = books.filter { $0.progress >= 0.98 }.count
        untouched = books.filter { $0.progress <= 0 }.count
        reading = books.count - finished - untouched
    }

    var readingText: String { String(localized: "читаю") }

    var finishedText: String {
        if finished == 1 { return String(localized: "дочитана") }
        return RussianPlural.form(finished, one: String(localized: "дочитана"), few: String(localized: "дочитаны"), many: String(localized: "дочитано"))
    }

    var untouchedText: String {
        if untouched == 1 { return String(localized: "не начата") }
        return RussianPlural.form(untouched, one: String(localized: "не начата"), few: String(localized: "не начаты"), many: String(localized: "не начато"))
    }

    /// «5 книг, 1 дочитана»
    static func summary(_ books: [Book]) -> String {
        guard !books.isEmpty else { return String(localized: "книг пока нет") }
        let counts = LibraryCounts(books)
        let all = BookCounts.books(books.count)
        return counts.finished == 0 ? all : "\(all), \(counts.finished) \(counts.finishedText)"
    }
}

/// Даты статистики словами
enum ReadingDates {
    private static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    private static func text(_ date: Date, _ template: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = .reading
        formatter.locale = AppLanguage.displayLocale
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    /// «21–27 декабря», «Декабрь 2026», «2026»
    static func period(_ stats: ReadingStats) -> String {
        switch stats.span {
        case .week:
            let last = stats.end.addingTimeInterval(-1), calendar = Calendar.reading
            let isRecent = [stats.start, last].contains { calendar.isDate($0, equalTo: Date(), toGranularity: .year) }
            // Неделя на стыке лет: «28 декабря – 3 января». Сам DateIntervalFormatter пишет здесь оба года, и строка не помещается
            guard calendar.isDate(stats.start, equalTo: last, toGranularity: .year) else {
                return "\(text(stats.start, "dMMMM")) – \(text(last, isRecent ? "dMMMM" : "dMMMMyyyy"))"
            }
            let formatter = DateIntervalFormatter()
            formatter.calendar = calendar
            formatter.locale = AppLanguage.displayLocale
            formatter.dateTemplate = isRecent ? "dMMMM" : "dMMMMyyyy"
            return formatter.string(from: stats.start, to: last)
        case .month:
            // Название месяца само по себе: «декабрь», а не «декабря»
            let formatter = DateFormatter()
            formatter.calendar = .reading
            formatter.locale = AppLanguage.displayLocale
            formatter.dateFormat = "LLLL yyyy"
            return capitalized(formatter.string(from: stats.start))
        case .year:
            return String(Calendar.reading.component(.year, from: stats.start))
        }
    }

    /// Нажатый столбик: «Пятница, 26 декабря», у года — «Декабрь»
    static func day(_ date: Date, span: ReadingStats.Span) -> String {
        guard span == .year else { return capitalized(text(date, "EEEEdMMMM")) }
        let formatter = DateFormatter()
        formatter.calendar = .reading
        formatter.locale = AppLanguage.displayLocale
        formatter.dateFormat = "LLLL"
        return capitalized(formatter.string(from: date))
    }

    /// Подпись под столбиком: «Пн», «15», «Д»; у месяца — раз в неделю
    static func label(_ column: ReadingStats.Column, index: Int, span: ReadingStats.Span) -> String {
        switch span {
        case .week: capitalized(column.start.formatted(Date.FormatStyle(locale: AppLanguage.displayLocale, calendar: .reading).weekday(.abbreviated)))
        case .month: index % 7 == 0 ? String(index + 1) : ""
        case .year: column.start.formatted(Date.FormatStyle(locale: AppLanguage.displayLocale, calendar: .reading).month(.narrow))
        }
    }
}

/// Столбики: внизу — глазами, над ним — голосом. Нажатие показывает минуты этого дня, повторное — снова весь период
private struct ReadingChart: View {
    let stats: ReadingStats
    @Binding var picked: Date?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    private static let height: CGFloat = 100
    /// Справа — подписи линий сетки
    private var labelWidth: CGFloat { typeSize >= .xxLarge ? 62 : 46 }
    /// Над верхней линией — место её подписи
    private var topRoom: CGFloat { typeSize >= .xxLarge ? 26 : 20 }

    var body: some View {
        let scale = ReadingStats.scale(highest: stats.highest)
        VStack(spacing: 8) {
            ZStack(alignment: .bottom) {
                ForEach([1, 2], id: \.self) { line in
                    grid(Double(line) * scale.step, scale.top)
                }
                Rectangle().fill(Color.brandBorder).frame(height: 1).padding(.trailing, labelWidth)
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(stats.columns) { bar($0, top: scale.top) }
                }
                .padding(.trailing, labelWidth)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            }
            .frame(height: Self.height + topRoom, alignment: .bottom)
            .contentShape(Rectangle())
            .onTapGesture { pick(at: $0.x) }
            labels.padding(.trailing, labelWidth)
        }
        .accessibilityElement(children: .contain)
    }

    private func grid(_ seconds: Double, _ top: Double) -> some View {
        Rectangle().fill(Color.brandBorder)
            .frame(height: 1)
            .overlay(alignment: .bottomTrailing) {
                Text(ReadingStats.text(Int(seconds / 60)))
                    .scaledFont(size: 12)
                    .foregroundStyle(Color.brandMuted)
                    .fixedSize()
                    .padding(.bottom, 3)
            }
            .offset(y: -seconds / top * Self.height)
            .accessibilityHidden(true)
    }

    private var barWidth: CGFloat {
        let slot = max(width - labelWidth, 0) / CGFloat(max(stats.columns.count, 1))
        return min(stats.span == .week ? 22 : 15, max(slot * 0.62, 2))
    }

    private func bar(_ column: ReadingStats.Column, top: Double) -> some View {
        let corner = min(5, barWidth / 2)
        let shape = UnevenRoundedRectangle(topLeadingRadius: corner, topTrailingRadius: corner, style: .continuous)
        let isDimmed = picked != nil && picked != column.start
        func height(_ seconds: Double) -> CGFloat { max(3, seconds / top * Self.height) }
        return VStack(spacing: 2) {
            if column.time.voice > 0 {
                fill(shape, 1).frame(height: height(column.time.voice))
            }
            if column.time.eyes > 0 {
                Group {
                    if column.time.voice > 0 { fill(Rectangle(), 0) } else { fill(shape, 0) }
                }
                .frame(height: height(column.time.eyes))
            }
            if column.time.total <= 0, !column.isAhead {
                Capsule().fill(Color.brandBorder).frame(height: 3)
            }
        }
        .frame(width: barWidth)
        .opacity(isDimmed ? 0.35 : 1)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ReadingDates.day(column.start, span: stats.span))
        .accessibilityValue(spoken(column))
        .accessibilityAddTraits(.isButton)
        .accessibilityHidden(column.isAhead)
        .accessibilityAction { toggle(column) }
    }

    @ViewBuilder
    private func fill<S: Shape>(_ shape: S, _ index: Int) -> some View {
        shape.fill(SettingsTone.color(index, colorScheme))
            .overlay { if AppDesign.isSketch { shape.stroke(NewStyle.outline, lineWidth: barWidth > 10 ? 1.3 : 0.8) } }
    }

    private func spoken(_ column: ReadingStats.Column) -> String {
        guard column.time.total > 0 else { return String(localized: "не читали") }
        let minutes = ReadingStats.minutes(column.time)
        var parts: [String] = []
        if minutes.eyes > 0 { parts.append(String(localized: "глазами \(ReadingStats.text(minutes.eyes))")) }
        if minutes.voice > 0 { parts.append(String(localized: "голосом \(ReadingStats.text(minutes.voice))")) }
        return parts.joined(separator: ", ")
    }

    private var labels: some View {
        HStack(spacing: 0) {
            ForEach(Array(stats.columns.enumerated()), id: \.element.id) { index, column in
                let isOn = picked.map { $0 == column.start } ?? column.isNow
                Text(ReadingDates.label(column, index: index, span: stats.span))
                    .scaledFont(size: 13, weight: isOn ? .semibold : .regular)
                    .foregroundStyle(isOn ? Color.brandDark : Color.brandMuted)
                    .lineLimit(1)
                    // У месяца столбик уже подписи: она выходит за его края
                    .fixedSize()
                    .frame(maxWidth: .infinity)
                    .frame(width: stats.span == .month ? max(width - labelWidth, 0) / CGFloat(stats.columns.count) : nil)
            }
        }
        .accessibilityHidden(true)
    }

    /// Нажали на график: ближайший столбик, где читали; в месяце они узкие — ищем и рядом
    private func pick(at x: CGFloat) {
        let count = stats.columns.count, plot = width - labelWidth
        guard count > 0, plot > 0 else { return }
        let slot = plot / CGFloat(count)
        let reach = max(slot / 2, 22)
        let near = stats.columns.enumerated().filter { $0.element.time.total > 0 }
            .map { (column: $0.element, distance: abs((CGFloat($0.offset) + 0.5) * slot - x)) }
            .filter { $0.distance <= reach }
            .min { $0.distance < $1.distance }
        guard let near else {
            if picked != nil { withAnimation(.easeOut(duration: 0.2)) { picked = nil } }
            return
        }
        toggle(near.column)
    }

    private func toggle(_ column: ReadingStats.Column) {
        guard column.time.total > 0 else { return }
        Haptics.tap()
        withAnimation(.easeOut(duration: 0.2)) { picked = picked == column.start ? nil : column.start }
    }
}

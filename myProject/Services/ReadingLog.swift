import Foundation

/// Сколько читали: по дням и книгам, отдельно глазами и голосом. Лежит файлом на iPhone, а не в базе:
/// у базы нет новых полей, и переносить её при обновлении не нужно
nonisolated struct ReadingLog: Codable, Equatable, Sendable {
    /// Секунды
    struct Time: Codable, Equatable, Sendable {
        var eyes = 0.0
        var voice = 0.0

        var total: Double { eyes + voice }

        init(eyes: Double = 0, voice: Double = 0) {
            self.eyes = eyes
            self.voice = voice
        }

        // В файле — [глазами, голосом], целые секунды
        init(from decoder: Decoder) throws {
            var list = try decoder.unkeyedContainer()
            eyes = max(try list.decode(Double.self), 0)
            voice = max(try list.decode(Double.self), 0)
        }

        func encode(to encoder: Encoder) throws {
            var list = encoder.unkeyedContainer()
            try list.encode(Int(eyes.rounded()))
            try list.encode(Int(voice.rounded()))
        }

        static func + (a: Time, b: Time) -> Time { Time(eyes: a.eyes + b.eyes, voice: a.voice + b.voice) }
        static func += (a: inout Time, b: Time) { a = a + b }
    }

    /// «2026-12-27» → id книги → время
    private(set) var days: [String: [String: Time]] = [:]
    /// Названия книг: книгу удалили, а её время в статистике осталось
    private(set) var titles: [String: String] = [:]

    var isEmpty: Bool { days.isEmpty }
    /// Первый день, когда читали
    var firstDay: String? { days.keys.min() }

    mutating func add(_ time: Time, book: UUID, title: String, on date: Date, calendar: Calendar = .reading) {
        guard time.total > 0 else { return }
        days[Self.key(date, calendar), default: [:]][book.uuidString, default: Time()] += time
        if !title.isEmpty { titles[book.uuidString] = title }
    }

    /// Время за день по книгам
    func books(on date: Date, calendar: Calendar = .reading) -> [String: Time] {
        days[Self.key(date, calendar)] ?? [:]
    }

    static func key(_ date: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

extension Calendar {
    /// Дни статистики — по григорианскому календарю, неделя начинается как на телефоне
    nonisolated static var reading: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = Calendar.current.firstWeekday
        return calendar
    }
}

/// Счётчик времени чтения: книга на экране и её листают — глазами, голос звучит — голосом (даже если смотрят в текст).
/// Перед каждой переменой и раз в несколько секунд зовут advance: он отдаёт время с прошлого раза
nonisolated struct ReadingMeter: Equatable, Sendable {
    struct Piece: Equatable, Sendable {
        let book: UUID
        let time: ReadingLog.Time
    }

    /// Страницу не трогали столько секунд — книга просто открыта, время глазами не идёт
    static let idle = 180.0
    /// Счётчик молчал дольше — приложение спало: этот промежуток голосом не засчитываем
    static let longestStep = 60.0

    /// Книга на экране
    var openBook: UUID?
    /// Приложение на экране, а не свёрнуто
    var isActive = true
    /// Книга, которую сейчас читает голос
    var voiceBook: UUID?
    private var touchedAt: Date?
    private var countedTo: Date?

    init() {}

    /// Есть что считать — нужны регулярные вызовы advance
    var isRunning: Bool { voiceBook != nil || (openBook != nil && isActive) }

    /// Перелистнули, прокрутили, нажали: читают дальше
    mutating func touch(at now: Date) { touchedAt = now }

    /// Время с прошлого вызова; nil — прибавлять нечего
    mutating func advance(to now: Date) -> Piece? {
        defer { countedTo = now }
        guard let from = countedTo, now > from else { return nil }
        if let voiceBook {
            let step = now.timeIntervalSince(from)
            return step <= Self.longestStep ? Piece(book: voiceBook, time: .init(voice: step)) : nil
        }
        guard isActive, let openBook, let touchedAt else { return nil }
        let step = min(now, touchedAt.addingTimeInterval(Self.idle)).timeIntervalSince(from)
        return step > 0 ? Piece(book: openBook, time: .init(eyes: step)) : nil
    }
}

/// Статистика за неделю, месяц или год: столбики по дням (у года — по месяцам), итог и книги
nonisolated struct ReadingStats: Equatable, Sendable {
    enum Span: String, CaseIterable, Identifiable, Sendable {
        case week, month, year

        var id: Self { self }
        var component: Calendar.Component {
            switch self {
            case .week: .weekOfYear
            case .month: .month
            case .year: .year
            }
        }
    }

    struct Column: Equatable, Identifiable, Sendable {
        /// Начало дня или месяца
        let start: Date
        let time: ReadingLog.Time
        /// Сегодня (или этот месяц)
        let isNow: Bool
        /// Ещё не наступил
        let isAhead: Bool

        var id: Date { start }
    }

    struct Book: Equatable, Identifiable, Sendable {
        /// Как в журнале — UUID строкой
        let id: String
        let title: String
        let time: ReadingLog.Time
    }

    /// Сколько читали и что
    struct Sum: Equatable, Sendable {
        let time: ReadingLog.Time
        /// Сначала те, что читали дольше
        let books: [Book]
    }

    let span: Span
    /// Первый день и день после последнего
    let start: Date
    let end: Date
    let columns: [Column]
    /// Сначала те, что читали дольше
    let books: [Book]
    let total: ReadingLog.Time
    /// Раньше что-то читали — есть куда листать назад
    let hasEarlier: Bool
    /// Показан прошлый период — можно вернуться вперёд
    let hasLater: Bool

    /// Период, в который попадает date
    init(log: ReadingLog, span: Span, containing date: Date, now: Date = Date(), calendar: Calendar = .reading) {
        let interval = calendar.dateInterval(of: span.component, for: date) ?? DateInterval(start: calendar.startOfDay(for: date), duration: 86_400)
        self.span = span
        start = interval.start
        end = interval.end
        var columns: [Column] = []
        var column = interval.start
        while column < interval.end {
            let next = Self.next(column, span, calendar) ?? interval.end
            columns.append(Column(start: column, time: Self.sum(log, column..<next, calendar).time,
                                  isNow: (column..<next).contains(now), isAhead: column > now))
            column = next
        }
        self.columns = columns
        let whole = Self.sum(log, interval.start..<interval.end, calendar)
        total = whole.time
        books = whole.books
        hasEarlier = log.firstDay.map { $0 < ReadingLog.key(interval.start, calendar) } ?? false
        hasLater = interval.end <= now
    }

    /// Начало следующего столбика: завтра, а у года — следующий месяц
    private static func next(_ column: Date, _ span: Span, _ calendar: Calendar) -> Date? {
        calendar.date(byAdding: span == .year ? .month : .day, value: 1, to: column)
    }

    private static func sum(_ log: ReadingLog, _ range: Range<Date>, _ calendar: Calendar) -> Sum {
        var books: [String: ReadingLog.Time] = [:], total = ReadingLog.Time()
        var day = range.lowerBound
        while day < range.upperBound {
            for (book, spent) in log.books(on: day, calendar: calendar) {
                books[book, default: ReadingLog.Time()] += spent
                total += spent
            }
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? range.upperBound
        }
        return Sum(time: total, books: books.map { Book(id: $0.key, title: log.titles[$0.key] ?? "", time: $0.value) }
            .sorted { ($0.time.total, $1.title, $1.id) > ($1.time.total, $0.title, $0.id) })
    }

    /// Один столбик: день, а у года — месяц
    static func sum(_ log: ReadingLog, from column: Date, span: Span, calendar: Calendar = .reading) -> Sum {
        sum(log, column..<(next(column, span, calendar) ?? column), calendar)
    }

    /// Целые минуты, которые сходятся: глазами и голосом вместе — всего. Меньше минуты — одна
    static func minutes(_ time: ReadingLog.Time) -> (eyes: Int, voice: Int, total: Int) {
        guard time.total > 0 else { return (0, 0, 0) }
        let total = max(Int((time.total / 60).rounded()), 1)
        if time.eyes <= 0 { return (0, total, total) }
        if time.voice <= 0 { return (total, 0, total) }
        let voice = min(Int((time.voice / 60).rounded()), total)
        return (total - voice, voice, total)
    }

    /// «1 ч 42 мин»; ничего не читали — «0 мин»
    static func text(_ minutes: Int) -> String {
        minutes == 0 ? String(localized: "\(minutes) мин") : BookTime.text(minutes: Double(minutes))
    }

    /// День в соседнем периоде: −1 — раньше, 1 — позже
    func date(shifted by: Int, calendar: Calendar = .reading) -> Date {
        calendar.date(byAdding: span.component, value: by, to: start) ?? start
    }

    /// Самый высокий столбик, секунды
    var highest: Double { columns.map(\.time.total).max() ?? 0 }

    /// Линии сетки: шаг (вторая линия — вдвое выше) и верх графика, секунды
    static func scale(highest: Double) -> (step: Double, top: Double) {
        let minutes: [Double] = [1, 2, 5, 10, 15, 20, 30, 60, 120, 180, 240, 300, 360, 480, 600, 900, 1200, 1800, 2400, 3000, 6000]
        let step = (minutes.last { $0 * 2 * 60 <= highest } ?? 1) * 60
        return (step, max(highest, step * 2))
    }
}

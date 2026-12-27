import Observation
import SwiftUI
import UIKit

/// Ведёт журнал времени чтения (ReadingLog) для «Профиль → Статистика». Читалка сообщает, что книга на экране и её листают,
/// голоса — что звучат; сколько прибавить, решает ReadingMeter. Всё остаётся на iPhone
@MainActor
@Observable
final class ReadingTime {
    static let shared = ReadingTime()

    private(set) var log: ReadingLog
    @ObservationIgnored private var meter = ReadingMeter()
    @ObservationIgnored private var titles: [UUID: String] = [:]
    /// Кто сейчас говорит: голос читалки, голос быстрого чтения, запись диктора
    @ObservationIgnored private var voices: [ObjectIdentifier: UUID] = [:]
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var savedAt = Date()
    @ObservationIgnored private var needsSaving = false
    @ObservationIgnored private var touchedAt = Date.distantPast

    private init() {
        log = Self.load()
        // Свернули приложение — глазами не читают; голос может играть дальше
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ReadingTime.shared.setActive(false) }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ReadingTime.shared.setActive(true) }
        }
    }

    // MARK: - Что сейчас происходит

    /// Текст книги на экране
    func opened(_ book: UUID, title: String) {
        titles[book] = title
        change { meter, now in
            meter.openBook = book
            meter.touch(at: now)
        }
    }

    func closed(_ book: UUID) {
        guard meter.openBook == book else { return }
        change { meter, _ in meter.openBook = nil }
    }

    /// Перелистнули, прокрутили, нажали на текст. Прокрутка зовёт часто — раза в секунду достаточно
    func touched() {
        let now = Date()
        guard meter.openBook != nil, now.timeIntervalSince(touchedAt) > 1 else { return }
        touchedAt = now
        change { meter, now in meter.touch(at: now) }
    }

    /// Голос зазвучал (book) или замолчал (nil)
    func setVoice(_ speaker: AnyObject, book: UUID?, title: String = "") {
        let id = ObjectIdentifier(speaker)
        guard voices[id] != book else { return }
        if let book, !title.isEmpty { titles[book] = title }
        change { meter, now in
            voices[id] = book
            meter.voiceBook = voices.values.first
            // Голос замолчал, а книга на экране — смотрят в неё с этой минуты
            if book == nil { meter.touch(at: now) }
        }
    }

    private func setActive(_ isActive: Bool) {
        change { meter, now in
            meter.isActive = isActive
            if isActive { meter.touch(at: now) }
        }
        if !isActive { save() }
    }

    // MARK: - Счёт

    /// Сначала досчитать то, что было до перемены
    private func change(_ apply: (inout ReadingMeter, Date) -> Void) {
        let now = Date()
        count(now)
        apply(&meter, now)
        guard meter.isRunning else {
            ticker?.cancel()
            ticker = nil
            save()
            return
        }
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled, let self else { return }
                let now = Date()
                count(now)
                if now.timeIntervalSince(savedAt) > 60 { save() }
            }
        }
    }

    private func count(_ now: Date) {
        guard let piece = meter.advance(to: now) else { return }
        log.add(piece.time, book: piece.book, title: titles[piece.book] ?? "", on: now)
        needsSaving = true
    }

    // MARK: - Файл

    private static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ReadingLog.json")
    }

    private static func load() -> ReadingLog {
        guard let data = try? Data(contentsOf: url) else { return ReadingLog() }
        return (try? JSONDecoder().decode(ReadingLog.self, from: data)) ?? ReadingLog()
    }

    private func save() {
        savedAt = Date()
        guard needsSaving, let data = try? JSONEncoder().encode(log) else { return }
        needsSaving = false
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.url, options: .atomic)
    }

    /// Журнал из резервной копии — вместо нынешнего
    func replace(with new: ReadingLog) {
        log = new
        needsSaving = true
        save()
    }
}

extension View {
    /// Экран с текстом книги: пока isReading, время идёт глазами
    func countsReadingTime(book: UUID, title: String, isReading: Bool = true) -> some View {
        modifier(ReadingTimeCounter(book: book, title: title, isReading: isReading))
    }
}

private struct ReadingTimeCounter: ViewModifier {
    let book: UUID
    let title: String
    let isReading: Bool

    func body(content: Content) -> some View {
        content
            .onAppear { if isReading { ReadingTime.shared.opened(book, title: title) } }
            .onDisappear { ReadingTime.shared.closed(book) }
            .onChange(of: isReading) { _, isReading in
                if isReading { ReadingTime.shared.opened(book, title: title) } else { ReadingTime.shared.closed(book) }
            }
    }
}

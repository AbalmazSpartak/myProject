import SwiftUI

/// Идёт ли добавление книги и сколько страниц скана уже распознано — одно на всё приложение:
/// файл из «Поделиться» открывает ContentView, из «Файлов» — библиотека, а показывают ход и они, и читалка
@Observable
final class BookImportProgress {
    static let shared = BookImportProgress()

    /// Сколько добавлений идёт сейчас (файл из «Поделиться» может прийти, пока добавляется другой)
    private(set) var running = 0
    /// Распознано страниц скана из всех; nil — обычная книга, без распознавания
    private(set) var ocr: (page: Int, total: Int)?
    /// Сколько мест на экране показывают капсулу сами: шапка читалки, нижняя панель вкладок.
    /// Ни одного (страница книги, настройки) — капсула вверху экрана
    var hosts = 0

    var isRunning: Bool { running > 0 }

    /// Распознано, от 0 до 1
    var fraction: Double? { ocr.map { Double($0.page) / Double(max($0.total, 1)) } }

    /// Целые проценты вниз: 100% — только когда распознаны все страницы
    var percent: Int? { fraction.map { Int(($0 * 100).rounded(.down)) } }

    func begin() {
        running += 1
        ocr = nil
    }

    func end() {
        running = max(running - 1, 0)
        if running == 0 { ocr = nil }
    }

    func update(page: Int, total: Int) {
        guard isRunning else { return }
        ocr = (page, total)
    }

    /// Для фоновой работы: безопасно сообщает о ходе на главный поток
    var report: PDFBook.Progress {
        { [self] page, total in Task { @MainActor in update(page: page, total: total) } }
    }
}

/// Капсула хода добавления книги: «Скан 2%» с кольцом, у обычной книги — «Открываю книгу…».
/// Нажатие — подробности (какая страница из скольких)
struct BookImportCapsule: View {
    var progress = BookImportProgress.shared
    /// Цвет текста и кольца: в читалке — цвет её темы
    var color: Color = .brandDark
    @State private var isShowingDetails = false

    var body: some View {
        Button { isShowingDetails = true } label: {
            HStack(spacing: 6) {
                if let fraction = progress.fraction {
                    ring(fraction)
                    Text("Скан \(progress.percent ?? 0)%")
                        .monospacedDigit()
                } else {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(color)
                    Text("Открываю книгу…")
                }
            }
            .scaledFont(size: 14, weight: .semibold)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(color.opacity(0.1)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint("Подробнее")
        .popover(isPresented: $isShowingDetails) {
            details
                .presentationCompactAdaptation(.popover)
        }
    }

    private func ring(_ fraction: Double) -> some View {
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: max(fraction, 0.02))
                .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 15, height: 15)
        .animation(.easeOut(duration: 0.3), value: fraction)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let ocr = progress.ocr {
                ProgressView(value: Double(ocr.page), total: Double(max(ocr.total, 1)))
                    .tint(Color.brandTint)
                Text("Распознаю текст: страница \(min(ocr.page + 1, ocr.total)) из \(ocr.total)")
                    .font(.subheadline.weight(.medium))
                Text("Это скан, поэтому дольше обычного. Можно читать дальше — книга откроется сама, когда будет готова.")
                    .font(.footnote)
                    .foregroundStyle(Color.brandMuted)
            } else {
                Text("Открываю книгу…")
                    .font(.subheadline.weight(.medium))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 260, alignment: .leading)
        .padding(16)
    }

    private var accessibilityText: String {
        guard let ocr = progress.ocr else { return String(localized: "Открываю книгу") }
        return String(localized: "Распознаю скан: \(progress.percent ?? 0)%, страница \(min(ocr.page + 1, ocr.total)) из \(ocr.total)")
    }
}

/// Капсула поверх экрана: на подложке, с тенью; пока книга не добавляется — пусто
struct BookImportFloatingCapsule: View {
    var progress = BookImportProgress.shared

    var body: some View {
        if progress.isRunning {
            BookImportCapsule(progress: progress)
                .glassOr(.thin, in: Capsule()) {
                    $0.background(Capsule().fill(.regularMaterial))
                        .shadow(color: .black.opacity(0.1), radius: 6, y: 2)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
    }
}

extension View {
    /// Это место показывает капсулу само (шапка читалки, нижняя панель) — общая вверху экрана не нужна
    func bookImportHost(_ progress: BookImportProgress = .shared) -> some View {
        onAppear { progress.hosts += 1 }
            .onDisappear { progress.hosts = max(progress.hosts - 1, 0) }
    }

    /// Капсула вверху экрана, когда её не показывают ни читалка, ни нижняя панель (страница книги, настройки):
    /// в строке кнопок «назад», посередине
    func bookImportCapsule(_ progress: BookImportProgress = .shared) -> some View {
        overlay(alignment: .top) {
            if progress.hosts == 0 {
                BookImportFloatingCapsule(progress: progress)
                    .padding(.top, 6)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: progress.isRunning)
    }
}

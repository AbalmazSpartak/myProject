import SwiftUI
import UIKit

/// Буквы для разделов списка «По алфавиту»: A–Z; слова не с латинской буквы — раздел «#»
enum AlphabetIndex {
    static let letters: [String] = (65...90).compactMap { UnicodeScalar($0).map { String(Character($0)) } }
    static let other = "#"

    static func letter(for english: String) -> String {
        guard let first = english.unicodeScalars.first else { return other }
        // Быстрый путь: обычная латинская буква, без обработки строк
        switch first.value {
        case 65...90: return String(Character(first))
        case 97...122: return String(Character(UnicodeScalar(first.value - 32)!))
        default:
            let plain = String(Character(first)).folding(options: .diacriticInsensitive, locale: nil).uppercased()
            return letters.contains(plain) ? plain : other
        }
    }

    /// Раздел с заголовком-буквой; слова идут в порядке списка
    struct Section: Identifiable {
        let letter: String
        var words: [Word]
        var id: String { letter }
    }

    static func sections(for words: [Word]) -> [Section] {
        var result: [Section] = []
        var indexByLetter: [String: Int] = [:]
        for word in words {
            let letter = letter(for: word.english)
            if let index = indexByLetter[letter] {
                result[index].words.append(word)
            } else {
                indexByLetter[letter] = result.count
                result.append(Section(letter: letter, words: [word]))
            }
        }
        return result
    }

}

/// Заголовок раздела списка: буква на плашке, прилипает к верху при прокрутке
struct AlphabetSectionHeader: View {
    let letter: String

    var body: some View {
        Text(letter)
            .scaledFont(size: 15, weight: .semibold, design: .serif)
            .foregroundStyle(Color.brandMuted)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .background(Color.brandBackground)
            .overlay(alignment: .bottom) { LXDivider() }
            .accessibilityAddTraits(.isHeader)
    }
}

/// Колонка букв у правого края: нажал на букву или провёл пальцем — список прыгает к этому разделу.
/// Буквы, на которые нет слов, приглушены. Пока палец на колонке, рядом с ним — пузырь с буквой
struct AlphabetRail: View {
    let available: Set<String>
    /// Вызывается при выборе буквы (и при смене буквы под пальцем)
    let onSelect: (String) -> Void
    /// Палец лёг на колонку / отпустил — пока палец на колонке, она не прячется
    let onDragging: (Bool) -> Void

    @State private var isDragging = false
    @State private var activeLetter: String?
    @State private var fingerY: CGFloat = 0

    private let letters = AlphabetIndex.letters
    private let railWidth: CGFloat = 22
    private let touchWidth: CGFloat = 44

    var body: some View {
        GeometryReader { geo in
            let cell = min(24, geo.size.height / CGFloat(letters.count))
            let total = cell * CGFloat(letters.count)
            let top = (geo.size.height - total) / 2

            ZStack(alignment: .topTrailing) {
                column(cell: cell)
                    .frame(width: railWidth, height: total)
                    .background(Color.brandFill.opacity(0.94), in: Capsule())
                    .padding(.trailing, 4)
                    .offset(y: top)

                if let activeLetter {
                    bubble(activeLetter)
                        .offset(x: -(touchWidth + 8), y: min(max(fingerY - 30, 0), geo.size.height - 60))
                        .transition(.opacity)
                }

                // Зона нажатия шире видимой колонки: заходит на 22 pt влево
                Color.clear
                    .frame(width: touchWidth, height: total)
                    .contentShape(Rectangle())
                    .offset(y: top)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if !isDragging {
                                    isDragging = true
                                    onDragging(true)
                                }
                                fingerY = value.location.y + top
                                let index = min(max(Int(value.location.y / cell), 0), letters.count - 1)
                                select(letters[index])
                            }
                            .onEnded { _ in
                                isDragging = false
                                onDragging(false)
                                withAnimation(.easeOut(duration: 0.15)) { activeLetter = nil }
                            }
                    )
                    .accessibilityHidden(true)
            }
            // Пузырь шире колонки: без жёсткого размера блок растягивался и уезжал за правый край экрана
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topTrailing)
        }
        .frame(width: touchWidth)
    }

    private func column(cell: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(letters, id: \.self) { letter in
                let isOn = available.contains(letter)
                Text(letter)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(
                        letter == activeLetter ? Color.white : (isOn ? Color.brandTint : Color.brandMuted.opacity(0.4))
                    )
                    .frame(width: railWidth, height: cell)
                    .background {
                        if letter == activeLetter {
                            Capsule().fill(Color.brandTint)
                        }
                    }
            }
        }
    }

    private func bubble(_ letter: String) -> some View {
        Text(letter)
            .scaledFont(size: 34, weight: .semibold, design: .serif)
            .foregroundStyle(Color.brandDark)
            .frame(width: 60, height: 60)
            .background(Color.brandFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.brandBorder, lineWidth: 1))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
            .accessibilityHidden(true)
    }

    private func select(_ letter: String) {
        guard available.contains(letter), letter != activeLetter else { return }
        activeLetter = letter
        UISelectionFeedbackGenerator().selectionChanged()
        onSelect(letter)
    }
}

/// Видимость колонки и буквы раздела — отдельно от экрана «Словаря»: их смена перерисовывает только колонку, а не весь список
@Observable
final class AlphabetRailState {
    var isVisible = false
    var isDragging = false
    /// Буквы всего раздела (считаются в фоне); nil — ещё не посчитаны или список уже загружен целиком
    var allLetters: Set<String>?
    @ObservationIgnored var lettersTask: Task<Void, Never>?
    /// Прыжки по колонке: буква, которую ещё надо показать, и идёт ли прыжок (см. DictionaryView.jump)
    @ObservationIgnored var pendingLetter: String?
    @ObservationIgnored var isJumping = false
    @ObservationIgnored private var hideTask: Task<Void, Never>?

    @ObservationIgnored private var lastScroll = ContinuousClock.now

    /// Список сдвинулся: показать колонку; спрячется через 2 с после последнего движения
    func scrolled() {
        lastScroll = .now
        if !isVisible { withAnimation(.easeOut(duration: 0.15)) { isVisible = true } }
        if hideTask == nil { watchForHide() }
    }

    func setDragging(_ dragging: Bool) {
        isDragging = dragging
        lastScroll = .now
        if !dragging, hideTask == nil { watchForHide() }
    }

    /// Одна проверка раз в 0,3 с вместо новой задачи на каждый кадр прокрутки
    private func watchForHide() {
        hideTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                guard let self else { return }
                if !self.isDragging, ContinuousClock.now - self.lastScroll > .seconds(2) {
                    withAnimation(.easeOut(duration: 0.25)) { self.isVisible = false }
                    self.hideTask = nil
                    return
                }
            }
        }
    }
}

/// Колонка поверх списка: в покое её нет совсем, появляется при прокрутке
struct AlphabetRailOverlay: View {
    let state: AlphabetRailState
    /// Буквы загруженной части списка
    let loadedLetters: Set<String>
    /// Список загружен целиком — других букв нет
    let isComplete: Bool
    let onSelect: (String) -> Void

    var body: some View {
        if state.isVisible || state.isDragging {
            AlphabetRail(available: available, onSelect: onSelect, onDragging: { state.setDragging($0) })
                .transition(.opacity)
        }
    }

    /// Пока буквы раздела не посчитаны — все буквы нажимаются (лишний прыжок просто никуда не ведёт)
    private var available: Set<String> {
        if isComplete { return loadedLetters }
        return (state.allLetters ?? Set(AlphabetIndex.letters)).union(loadedLetters)
    }
}

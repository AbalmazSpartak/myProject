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

/// Колонка букв у правого края: нажал на букву — список прыгает к этому разделу, буква подсвечивается и рядом на
/// полсекунды появляется пузырь с ней. Буквы, на которые нет слов, приглушены и не нажимаются.
/// Ведение пальцем по колонке убрано (2026-11-27, решение пользователя): на больших словарях список не успевал за пальцем
struct AlphabetRail: View {
    let available: Set<String>
    let onSelect: (String) -> Void

    /// Нажатая буква: подсветка и пузырь
    @State private var shownLetter: String?
    @State private var hideBubble: Task<Void, Never>?

    private let letters = AlphabetIndex.letters
    private let railWidth: CGFloat = 22
    /// Зона нажатия шире видимой колонки: заходит на 22 pt влево
    private let touchWidth: CGFloat = 44

    var body: some View {
        GeometryReader { geo in
            let cell = min(24, geo.size.height / CGFloat(letters.count))
            let top = (geo.size.height - cell * CGFloat(letters.count)) / 2
            VStack(spacing: 0) {
                ForEach(letters, id: \.self) { letter in
                    letterButton(letter, height: cell)
                }
            }
            .background(alignment: .trailing) {
                Capsule().fill(Color.brandFill.opacity(0.94)).frame(width: railWidth)
            }
            .padding(.trailing, 4)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .trailing)
            // Пузырь — поверх, без влияния на размер колонки (иначе она уезжала за правый край)
            .overlay(alignment: .topTrailing) {
                if let shownLetter, let index = letters.firstIndex(of: shownLetter) {
                    bubble(shownLetter)
                        .offset(x: -(touchWidth + 12), y: top + CGFloat(index) * cell + cell / 2 - 30)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(width: touchWidth + 4)
    }

    private func letterButton(_ letter: String, height: CGFloat) -> some View {
        let isOn = available.contains(letter)
        let isShown = letter == shownLetter
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            show(letter)
            onSelect(letter)
        } label: {
            Text(letter)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(isShown ? Color.white : (isOn ? Color.brandTint : Color.brandMuted.opacity(0.4)))
                .frame(width: railWidth, height: height)
                .background { if isShown { Capsule().fill(Color.brandTint) } }
                .frame(width: touchWidth, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isOn)
        .accessibilityLabel("Буква \(letter)")
    }

    private func show(_ letter: String) {
        shownLetter = letter
        hideBubble?.cancel()
        hideBubble = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { shownLetter = nil }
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
}

/// Видимость колонки и буквы раздела — отдельно от экрана «Словаря»: их смена перерисовывает только колонку, а не весь список
@Observable
final class AlphabetRailState {
    var isVisible = false
    /// Буквы всего раздела (считаются в фоне); nil — ещё не посчитаны или список уже загружен целиком
    var allLetters: Set<String>?
    @ObservationIgnored var lettersTask: Task<Void, Never>?
    /// Прыжки по колонке: буква, которую ещё надо показать, и идёт ли прыжок (см. DictionaryView.jump)
    @ObservationIgnored var pendingLetter: String?
    @ObservationIgnored var isJumping = false
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var lastActivity = ContinuousClock.now

    /// Список сдвинулся или нажали букву: колонка видна и спрячется через 2 с после последнего действия
    func scrolled() {
        lastActivity = .now
        if !isVisible { withAnimation(.easeOut(duration: 0.15)) { isVisible = true } }
        if hideTask == nil { watchForHide() }
    }

    /// Одна проверка раз в 0,3 с вместо новой задачи на каждый кадр прокрутки
    private func watchForHide() {
        hideTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                guard let self else { return }
                if ContinuousClock.now - self.lastActivity > .seconds(2) {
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
        if state.isVisible {
            AlphabetRail(available: available) { letter in
                state.scrolled()
                onSelect(letter)
            }
            .transition(.opacity)
        }
    }

    /// Пока буквы раздела не посчитаны — все буквы нажимаются (лишний прыжок просто никуда не ведёт)
    private var available: Set<String> {
        if isComplete { return loadedLetters }
        return (state.allLetters ?? Set(AlphabetIndex.letters)).union(loadedLetters)
    }
}

import SwiftUI

/// «Главы» на странице книги: сколько читать каждую, где остановились, какие записаны нейроголосом.
/// Нажатие открывает книгу на этой главе; текущая — там, где остановились
struct BookChaptersSheet: View {
    let outline: BookOutline
    /// Где остановились; nil — книгу ещё не открывали
    let place: BookOutline.Place?
    /// Записанные нейроголосом главы
    let recorded: Set<Int>
    let onOpen: (Int) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(outline.chapters.indices, id: \.self) { row($0).id($0) }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 24)
                    .frame(maxWidth: PadLayout.columnWidth)
                    .frame(maxWidth: .infinity)
                }
                .onAppear {
                    // Первые главы видны и так; дальше — открываем на текущей
                    if let place, place.chapter > 5 { proxy.scrollTo(place.chapter, anchor: .center) }
                }
            }
        }
        .background(Color.brandBackground.ignoresSafeArea())
        .presentationDragIndicator(.visible)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Главы")
                    .scaledFont(size: AppDesign.isSketch ? 28 : 24, weight: .semibold, design: AppDesign.isSketch ? .rounded : .serif)
                    .foregroundStyle(Color.brandDark)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 14) {
                    Text("Справа — сколько читать")
                    if !recorded.isEmpty { Label("записана", systemImage: "waveform") }
                }
                .scaledFont(size: 13)
                .foregroundStyle(Color.brandMuted)
            }
            Spacer(minLength: 8)
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(Color.brandMuted)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.brandFill))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.sheet)
            .padding(.top, -6)
            .padding(.trailing, -6)
            .accessibilityLabel("Закрыть")
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 10)
    }

    private func row(_ index: Int) -> some View {
        let isCurrent = place?.chapter == index
        let isRead = place.map { index < $0.chapter } ?? false
        let words = isCurrent ? place?.chapterWordsLeft ?? 0 : outline.words(in: index)
        let time = BookTime.text(minutes: BookTime.reading(words: words))
        let onCurrent = AppDesign.isSketch ? NewStyle.onYellow : Color.brandOnSoft
        return Button {
            onOpen(index)
            dismiss()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Group {
                    if isCurrent {
                        Image(systemName: "bookmark.fill").scaledFont(size: 13)
                    } else {
                        Text(outline.numbering.numbers[index].map(String.init) ?? "")
                    }
                }
                .monospacedDigit()
                .foregroundStyle(isCurrent ? onCurrent : Color.brandMuted)
                .frame(minWidth: 26)
                // Прочитанные главы — тише, чтобы сразу видеть, что впереди
                Text(outline.name(of: index))
                    .scaledFont(size: 16, weight: isCurrent ? .semibold : .regular)
                    .foregroundStyle(isCurrent ? onCurrent : isRead ? Color.brandMuted : Color.brandDark)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                Spacer(minLength: 8)
                if recorded.contains(index) {
                    Image(systemName: "waveform")
                        .scaledFont(size: 13)
                        .foregroundStyle(isCurrent ? onCurrent : Color.brandMuted)
                        .accessibilityLabel("записана")
                }
                Text(isCurrent ? String(localized: "ещё \(time)") : time)
                    .scaledFont(size: 15)
                    .foregroundStyle(isCurrent ? onCurrent : Color.brandMuted)
                    .monospacedDigit()
                    .fixedSize()
            }
            .scaledFont(size: 16)
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(minHeight: 45)
            .background {
                if isCurrent {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AppDesign.isSketch ? NewStyle.yellow : Color.brandAccent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.sheet)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }
}

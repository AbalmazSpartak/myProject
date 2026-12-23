import SwiftUI

extension AmbientKind {
    var title: String {
        switch self {
        case .rain: String(localized: "Дождь")
        case .storm: String(localized: "Гроза")
        case .sea: String(localized: "Море")
        case .wind: String(localized: "Ветер")
        }
    }

    var icon: String {
        switch self {
        case .rain: "cloud.rain"
        case .storm: "cloud.bolt.rain"
        case .sea: "water.waves"
        case .wind: "wind"
        }
    }
}

/// Читалка с фоновыми звуками: панель открывается из меню «Режим чтения»; пока читает голос — фон тише
struct ReaderAmbientHost: ViewModifier {
    @Binding var isShowing: Bool
    let isVoicePlaying: Bool

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isShowing) {
                ReaderAmbientSheet()
                    .presentationDetents([.height(440)])
                    .presentationBackgroundInteraction(.enabled)
                    .presentationDragIndicator(.visible)
                    .appThemedColorScheme()
            }
            .onChange(of: isVoicePlaying, initial: true) { _, playing in
                AmbientPlayer.shared.isVoiceSpeaking = playing
            }
    }
}

/// Панель «Фоновые звуки»: плитки (нажатие включает и выключает, можно несколько сразу), пауза, громкость,
/// «Выключить через 15 / 30 / 60 минут»
struct ReaderAmbientSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable private var player = AmbientPlayer.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(AmbientKind.allCases) { tile($0) }
            }
            playButton
            volumeRow
            timerRow
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.brandBackground.ignoresSafeArea())
    }

    private var header: some View {
        HStack {
            Text("Фоновые звуки")
                .scaledFont(size: 18, weight: .semibold)
                .foregroundStyle(Color.brandDark)
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(Color.brandMuted)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.brandFill))
            }
            .accessibilityLabel("Закрыть")
        }
    }

    private func tile(_ kind: AmbientKind) -> some View {
        let isOn = player.selected.contains(kind)
        return Button { player.toggle(kind) } label: {
            VStack(spacing: 6) {
                Image(systemName: kind.icon)
                    .scaledFont(size: 24, weight: isOn ? .semibold : .regular)
                    .frame(height: 30)
                Text(kind.title)
                    .scaledFont(size: 14, weight: .medium)
            }
            .foregroundStyle(isOn ? Color.brandOnSoft : Color.brandDark)
            .frame(maxWidth: .infinity)
            .frame(height: 78)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(isOn ? Color.brandAccent : Color.brandFill))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(isOn ? Color.brandTint : .clear, lineWidth: 1.5))
            // Выбран, но на паузе — плитка бледнее
            .opacity(isOn && !player.isPlaying ? 0.6 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kind.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var playButton: some View {
        let isEmpty = player.selected.isEmpty
        return Button {
            if player.isPlaying { player.pause() } else { player.play() }
        } label: {
            Label {
                Text(isEmpty ? "Выберите звук" : (player.isPlaying ? "Пауза" : "Включить"))
            } icon: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
            }
            .scaledFont(size: 16, weight: .semibold)
            .foregroundStyle(Color.brandOnButton)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(Capsule().fill(Color.brandButton))
        }
        .buttonStyle(.plain)
        .disabled(isEmpty)
        .opacity(isEmpty ? 0.45 : 1)
    }

    private var volumeRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill")
                .foregroundStyle(Color.brandMuted)
            Slider(value: $player.volume, in: 0.05...1)
                .tint(Color.brandTint)
                .accessibilityLabel("Громкость")
            Image(systemName: "speaker.wave.3.fill")
                .foregroundStyle(Color.brandMuted)
        }
        .scaledFont(size: 15)
    }

    private var timerRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Выключить через")
                    .scaledFont(size: 13)
                    .foregroundStyle(Color.brandMuted)
                Spacer()
                if let end = player.timerEnd, end > .now {
                    Text("Осталось \(Text(timerInterval: Date.now...end, countsDown: true))")
                        .scaledFont(size: 13)
                        .monospacedDigit()
                        .foregroundStyle(Color.brandMuted)
                }
            }
            HStack(spacing: 8) {
                timerChip(nil)
                ForEach(AmbientPlayer.timerOptions, id: \.self) { timerChip($0) }
            }
        }
    }

    private func timerChip(_ minutes: Int?) -> some View {
        let isOn = player.timerMinutes == minutes
        return Button { player.setTimer(minutes: minutes) } label: {
            Group {
                if let minutes {
                    Text("\(minutes) мин")
                } else {
                    Text("Выкл.")
                }
            }
            .scaledFont(size: 14, weight: .medium)
            .foregroundStyle(isOn ? Color.brandOnSoft : Color.brandDark)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(Capsule().fill(isOn ? Color.brandAccent : Color.brandFill))
        }
        .buttonStyle(.plain)
        .disabled(player.selected.isEmpty && minutes != nil)
    }
}

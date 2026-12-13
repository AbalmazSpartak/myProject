import SwiftUI

/// «Для вас» в окне «Уровень книги»: выбор своего уровня и оценка по нему и словарю —
/// сколько слов знакомо, сколько вы учите, сколько новых на страницу
struct BookPersonalSection: View {
    let difficulty: BookDifficulty
    let dictionary: BookWordStatusSnapshot
    @AppStorage(BookPersonalFit.levelKey) private var readerLevel = ""

    private var level: BookDifficulty.Level? { BookDifficulty.Level(name: readerLevel) }

    var body: some View {
        LXCard {
            VStack(alignment: .leading, spacing: 12) {
                levelPicker
                LXDivider()
                if let fit = difficulty.personalFit(level: level, dictionary: dictionary) {
                    result(fit)
                } else {
                    Text(String(localized: "Выберите свой уровень — посчитаем, сколько слов этой книги вам знакомо и сколько новых на страницу. Не уверены — выберите примерно: уровень можно поменять в любой момент")
                         + (AppScope.hasLevelInSettings ? String(localized: ", он есть и в Настройках.") : "."))
                        .scaledFont(size: 15)
                        .foregroundStyle(Color.brandDark)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var levelPicker: some View {
        HStack(spacing: 12) {
            Text("Мой уровень")
                .scaledFont(size: 16)
                .foregroundStyle(Color.brandDark)
            Spacer(minLength: 8)
            Menu {
                Picker("Мой уровень", selection: $readerLevel) {
                    Text("Не знаю").tag("")
                    ForEach(BookDifficulty.Level.allCases, id: \.self) { level in
                        Text(level.title).tag(level.name)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(level?.title ?? String(localized: "Не знаю"))
                    Image(systemName: "chevron.up.chevron.down")
                        .scaledFont(size: 12)
                }
                .scaledFont(size: 16, weight: .semibold)
                .foregroundStyle(Color.brandTint)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
        }
    }

    private func result(_ fit: BookPersonalFit) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(fit.verdict.title)
                .scaledFont(size: 22, weight: .semibold, design: .serif)
                .foregroundStyle(Color.brandDark)
            Text(fit.verdict.detail)
                .scaledFont(size: 15)
                .foregroundStyle(Color.brandDark)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                fact(String(localized: "Знакомо ≈ \(percent(fit.known))% слов текста"))
                if fit.learning >= 0.005 {
                    fact(String(localized: "Ещё \(percent(fit.learning))% — слова, которые вы учите"))
                }
                fact(fit.newWordsPerPage < 1 ? String(localized: "Новых слов почти нет") : String(localized: "≈ \(fit.newWordsPerPage) новых слов на страницу"))
            }
            .padding(.top, 4)
            Text("Знакомыми считаются слова до вашего уровня и выученные слова из словаря. Учите слова — и оценка растёт.")
                .scaledFont(size: 13)
                .foregroundStyle(Color.brandMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
    }

    private func fact(_ text: String) -> some View {
        Text("• " + text)
            .scaledFont(size: 15)
            .foregroundStyle(Color.brandDark)
    }

    /// Вниз, чтобы «почти всё» не превращалось в «100%»
    private func percent(_ share: Double) -> Int {
        max(Int(share * 100), share > 0 ? 1 : 0)
    }
}

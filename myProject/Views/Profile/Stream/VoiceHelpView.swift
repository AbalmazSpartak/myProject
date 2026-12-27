import SwiftUI

/// Справка «Озвучка» в Stream: какие бывают голоса, где их менять, что делать, если голос не успевает
struct VoiceHelpView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HelpCard(title: String(localized: "Коротко"), icon: "lightbulb.fill", color: .yellow) {
                    HelpParagraph(String(localized: "Книги вслух читает нейроголос: он звучит живее голоса iPhone и работает без интернета. Скачать его нужно один раз. Пока голоса нет, книгу читает голос iPhone."))
                }

                HelpCard(title: String(localized: "Какие бывают голоса"), icon: "waveform", color: .mint) {
                    if KokoroML.isSupported {
                        HelpBullet(String(localized: "Kokoro — для английских книг: \(NeuralVoice.voices.count) голосов одной загрузкой, \(BookAudioText.size(VoiceDownload.kokoro.bytes)). Звучит лучше всех и читает без пауз."))
                        HelpBullet(String(localized: "Лёгкая версия Kokoro занимает меньше места, \(BookAudioText.size(VoiceDownload.kokoroLight.bytes)), но звук проще, а на старых iPhone бывают паузы."))
                    } else {
                        HelpBullet(String(localized: "Kokoro — для английских книг: \(NeuralVoice.cpuVoiceCount) голосов одной загрузкой, \(BookAudioText.size(VoiceDownload.kokoroLight.bytes))."))
                    }
                    HelpBullet(String(localized: "Piper — небольшие голоса для девяти языков: английского, русского, польского, немецкого, испанского, украинского, португальского, нидерландского и чешского. На один язык хранится один такой голос: новый заменит прежний."))
                    HelpBullet(String(localized: "Живой голос — запись диктора LibriVox. Она есть не у всех книг, включить её можно на странице книги или в плеере."))
                }

                HelpCard(title: String(localized: "Как пользоваться"), icon: "hand.tap.fill", color: Color.brandTint) {
                    HelpBullet(String(localized: "Круглая кнопка рядом с голосом — послушать его. Книгу при этом читает прежний голос."))
                    HelpBullet(String(localized: "«Сменить» — выбрать другой голос. То же окно открывает кнопка справа вверху в плеере. У каждого языка голос свой."))
                    HelpBullet(String(localized: "Скорость одна для всех книг: её видно и в «Озвучке», и в плеере, и в читалке. Только у живого голоса скорость своя."))
                    HelpBullet(String(localized: "Корзина у скачанного голоса освобождает место. Сколько занимает всё вместе — «Профиль» → «Место на iPhone»."))
                }

                HelpCard(title: String(localized: "Если голос запинается"), icon: "wrench.adjustable.fill", color: .purple) {
                    HelpBullet(String(localized: "Kokoro готовится к чтению около полминуты. «Готовить голос заранее» в «Озвучке» делает это сразу при запуске приложения."))
                    HelpBullet(String(localized: "iPhone не успевает готовить речь — приложение само перейдёт на другой голос. Вернуть Kokoro — «Проверить Kokoro снова» в «Озвучке»."))
                    HelpBullet(String(localized: "Нейроголос разряжает батарею чуть быстрее, чем голос iPhone."))
                }
            }
            .padding(20)
        }
        .background(Color.brandBackground.ignoresSafeArea())
        .navigationTitle("Озвучка")
        .navigationBarTitleDisplayMode(.inline)
    }
}

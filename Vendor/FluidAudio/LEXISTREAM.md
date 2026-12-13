# FluidAudio в LexiStream

Копия FluidAudio **0.18.5** (коммит `84f3724`, https://github.com/FluidInference/FluidAudio, лицензия Apache 2.0 — `LICENSE`).
Подключена в `myProject.xcodeproj` как локальный пакет вместо пакета с GitHub, чтобы Kokoro на нейроядре работал
без видеоядра — и потому читал книги при заблокированном экране (с 2026-11-29; до 2026-12-03 — копия 0.17.7).

Из оригинала убраны консольная утилита (`FluidAudioCLI`), тесты и примеры; `Package.swift` переписан под это
(без `Package@swift-6.2.swift`: признаки `TTS` и `Diarizer` включены всегда). Наши правки в коде помечены `LexiStream:`.

## Без видеоядра

С 0.18 в FluidAudio есть штатная настройка, на чём считать каждый шаг Kokoro. Приложение создаёт Kokoro так:
`KokoroAneManager(computeUnits: .aneTailCpu, version: .v3)` (`KokoroML.computeUnits`) — Noise и Tail на процессоре,
быстрый вокодер (SourceGenerator с декодерами) выключен и не скачивается, остальное — нейроядро. На iOS 26 и старше
по умолчанию FluidAudio ставит Noise и Tail на видеоядро, которого при заблокированном экране нет («Error in building plan»).

## Что изменено в коде библиотеки

| Файл | Что |
|---|---|
| `Sources/FluidAudio/TTS/KokoroAne/V3/KokoroAneGPUPolicy.swift` | новый: каким путём шла последняя фраза — для журнала замеров приложения (`lastPath`); переключатель `skipsSmallAlbertBucket` (по умолчанию включён) |
| `Sources/FluidAudio/TTS/KokoroAne/V3/KokoroAneV3NativeTail.swift` | новый: последний шаг (conv_post + обратное STFT) на vDSP/vForce вместо Core ML; веса — из `KokoroTail_v2.mlmodelc` |
| `Sources/FluidAudio/TTS/KokoroAne/V3/KokoroAneV3Pipeline.swift` | Tail не на видеоядре — считает `KokoroAneV3NativeTail` (Core ML Tail — запасной); фраза считается на потоке со стеком 128 МБ; `lastPath`; короткие фразы (до 32 звуков) — через корзину Albert 64, а не 32 |
| `Sources/FluidAudio/TTS/KokoroAne/Pipeline/KokoroAneModelStore.swift` | время `NativeTail` — в общем времени Tail |

## Почему так

- Tail (обратное STFT) на процессоре в Core ML падает в libBNNS — это знают и авторы (#667, #889 — падение через ~54 мин
  на iOS 27.0). Свой Tail: ни Core ML, ни BNNS, только vDSP; совпадает с моделью Core ML до 7·10⁻⁷ (проверено на Mac).
- Core ML на процессоре (без видеоядра так идут PostAlbert и Noise) кладёт на стек большие буферы: у потоков Swift
  Concurrency стек 512 КБ — падение в `___chkstk_darwin` (libBNNS, iPhone 12, 0.17.7). На своём потоке со стеком 128 МБ не падает.
- В 0.18.5 авторы сами перевели Alignment на обычный код (#1172) и PostAlbert на процессор (#1155, #1200) — это вылеты
  примерно на каждом 20-м английском предложении (48 токенов); наши правки этого больше не касаются.
- Замер на iPhone 12 с 0.17.7: без видеоядра фраза 7 с звука — 0,93 с (с видеоядром 1,09 с), 3,4 с — 0,42 с (1,26 с);
  свободной памяти ~1540 МБ вместо ~1040 МБ; при заблокированном экране — ×0,12 от длительности речи.
- Корзина Albert 32 на iPhone 12 медленная: ~53 мс против 3 мс у корзины 64 (Albert целиком — 11 мс), а короткие фразы — большинство
  кусков многоголосой записи. Через корзину 64 кусок готовится на 20% быстрее (0,26 → 0,21 с). Проверено 2026-12-13 на телефоне
  на 7 фразах: длительности звуков те же (у одной фразы один звук на кадр короче), звук отличается от эталона (Albert целиком,
  без дополнения) так же мало, как у корзины 32 — это округление на нейроядре, а не другое произношение.
- Файлы модели у 0.18.5 те же, что у 0.17.7 (ревизии `6c0750dd…` и `006395f6…` на Hugging Face) — заново не скачиваются.
  Новые части модели от 2026-11-29 («весь генератор на нейроядре») 0.18.5 ещё не использует.

## Обновление FluidAudio

Скопировать новую версию (`Sources/FluidAudio`, `Sources/FastClusterWrapper`, `Sources/MachTaskSelfWrapper`,
`Sources/LuxTtsG2pResources`, `LICENSE`, `ThirdPartyLicenses`), снять с файлов «только чтение» (`chmod -R u+w`),
перенести правки из таблицы, сверить `Package.swift` с оригиналом (цели, ресурсы, адрес и checksum `NemoTextProcessing`).
Проверить, не изменились ли в оригинале `KokoroAneComputeUnits.aneTailCpu` и ревизии модели в `KokoroAneV3Assets`,
и остались ли корзины Albert 32 и 64 (в новой модели корзина 32 может стать быстрой — тогда правку можно убрать).
Проверить на телефоне: замер — запуск приложения с `-debug_kokoro_bench YES`, затем чтение книги с заблокированным
экраном (журнал — Application Support/debug.log: «без видеоядра» в строках Kokoro).

# FluidAudio в LexiStream

Копия FluidAudio **0.17.7** (коммит `503b4bd`, https://github.com/FluidInference/FluidAudio, лицензия Apache 2.0 — `LICENSE`).
Подключена в `myProject.xcodeproj` как локальный пакет вместо пакета с GitHub, чтобы Kokoro на нейроядре работал
без видеоядра — и потому читал книги при заблокированном экране (с 2026-11-29).

Из оригинала убраны консольная утилита (`FluidAudioCLI`), тесты и примеры; `Package.swift` переписан под это.
Наши правки в коде помечены `LexiStream:`.

## Что изменено

| Файл | Что |
|---|---|
| `Sources/FluidAudio/TTS/KokoroAne/V3/KokoroAneGPUPolicy.swift` | новый: можно ли видеоядро, загружать ли его модели, каким путём шла фраза |
| `Sources/FluidAudio/TTS/KokoroAne/V3/KokoroAneV3NativeTail.swift` | новый: последний шаг (conv_post + обратное STFT) на vDSP/vForce вместо Core ML на видеоядре; веса — из `KokoroTail_v2.mlmodelc` |
| `Sources/FluidAudio/TTS/KokoroAne/V3/KokoroAneV3Pipeline.swift` | путь без видеоядра: Noise — Core ML на процессоре, Tail — свой; без моделей видеоядра не грузятся быстрый вокодер и декодеры; фраза считается на потоке со стеком 128 МБ |
| `Sources/FluidAudio/TTS/KokoroAne/Pipeline/KokoroAneModelStore.swift` | время этапов `Noise_cpu` и `NativeTail` — в общих замерах |

## Почему так

- При заблокированном экране iOS не даёт приложению видеоядро («Error in building plan»), а Kokoro v3 считал на нём
  быстрый вокодер, Noise и Tail.
- Core ML на процессоре падал в libBNNS (`___chkstk_darwin`) — это переполнение стека: потоки Swift Concurrency
  имеют стек 512 КБ. На своём потоке со стеком 128 МБ не падает.
- Свой Tail совпадает с моделью Core ML до 7·10⁻⁷ (проверено на Mac).
- Замер на iPhone 12: без видеоядра фраза 7 с звука — 0,93 с (с видеоядром 1,09 с), 3,4 с — 0,42 с (1,26 с);
  свободной памяти ~1540 МБ вместо ~1040 МБ; при заблокированном экране — ×0,12 от длительности речи.

## Обновление FluidAudio

Скопировать новую версию (`Sources/FluidAudio`, `Sources/FastClusterWrapper`, `Sources/MachTaskSelfWrapper`, `LICENSE`,
`ThirdPartyLicenses`), снять с файлов «только чтение» (`chmod -R u+w`), перенести правки из таблицы,
сверить `Package.swift` с оригиналом. Проверить на телефоне: замер — запуск приложения с `-debug_kokoro_bench YES`,
затем чтение книги с заблокированным экраном (журнал — Application Support/debug.log).

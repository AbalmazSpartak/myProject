# sherpa-onnx — свой пакет только для iOS

Голоса Piper. Версии: sherpa-onnx **1.13.8**, onnxruntime **1.28.2** — готовые библиотеки авторов, без изменений.

## Зачем не официальный пакет
Официальный `k2-fsa/sherpa-onnx` скачивает библиотеки и для macOS, и для visionOS. В архивах onnxruntime 1.28.2 для macOS
лежат битые ссылки (`Versions/A/Resources/Resources`), и Xcode 27.3 их не распаковывает: «symlink 'Resources' points to
a nonexistent target». Проект собирался, только пока в DerivedData лежали старые распакованные пакеты.
Здесь — только архивы для iOS (iPhone, iPad, симулятор). Приложение для Mac или visionOS с этим пакетом не соберётся.

## Что внутри
- `Package.swift` — ссылки на два архива и их контрольные суммы (скопированы из официальных `Package.swift`).
- `Sources/SherpaOnnx/SherpaOnnx.swift` — файл `swift-api-examples/SherpaOnnx.swift` из sherpa-onnx, без правок.
- `LICENSE` — лицензия sherpa-onnx (Apache 2.0).

## Как обновить
1. Взять `Package.swift` нужной версии sherpa-onnx: ссылка и `checksum` у `SherpaOnnxIOS`, версия `onnxruntime-libs`.
2. Из `Package.swift` этой версии `csukuangfj/onnxruntime-libs` — ссылка и `checksum` у `OnnxruntimeIOS`.
3. Заменить `SherpaOnnx.swift` файлом той же версии — он должен совпадать с библиотекой.
4. Собрать с нуля (новая папка в `-derivedDataPath`) и проверить голос Piper.

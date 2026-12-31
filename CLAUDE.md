# Swift & SwiftUI Project Rules

## Tech Stack
- Language: Swift 6 (language mode 6, strict concurrency; default actor isolation — MainActor)
- Framework: SwiftUI + SwiftData (no Composable Architecture)
- Target: iOS 18.0+, iPhone and iPad, plus the `WordWidget` widget extension (iOS 18 needed for Translation in text scan). Mac/visionOS appear in the target's supported platforms but are not tested.
- Packages: FluidAudio (Kokoro neural voice on Neural Engine) — our own copy in `Vendor/FluidAudio` (local package, patched so Kokoro runs without the GPU and reads with the screen locked; what changed and how to update — `Vendor/FluidAudio/LEXISTREAM.md`), sherpa-onnx (Piper voices) — our own iOS-only package in `Vendor/SherpaOnnx` (the official one also downloads macOS archives that Xcode 27.3 refuses to unpack; how to update — `Vendor/SherpaOnnx/LEXISTREAM.md`).

## Branches: LexiStream and Stream are in development
- **LexiStream** (bundle id `com.personalteam.lexistream`, new design, full app: reader, book voice, learning) lives in branch `lexistream-dev`.
- **Stream** (bundle id `com.personalteam.stream`, reader with book voice — voice added 2026-12-16, same as LexiStream; no learning, account or AI hints) lives in branch `stream`, made from `lexistream-dev` on 2026-12-13. It is a separate app with its own data, installed on the iPhone next to LexiStream.
  - Same code. The branches differ only in `Shared/AppBrand.swift` (name, URL scheme, app group id), the app group in both `*.entitlements`, the URL scheme in `myProject/Info.plist` and `myProject/Info-Reader.plist`, `myProject/PrivacyInfo.xcprivacy` (Stream declares only what the assistant sends to the reader's own AI service), the iOS permission texts (camera, microphone, speech recognition: Stream has no learning, so they say something else), the app icon (Stream — boat, sources in `design/stream-icon/`), the app version (Stream 0.4), and project settings (bundle ids, display name, the `READER_APP` compilation condition, both configs use `Info.plist` with background audio, like LexiStream — `Info-Reader.plist` is a spare copy without it, used by neither app; LexiStream excludes `Localizable.xcstrings` via `EXCLUDED_SOURCE_FILE_NAMES`, so only Stream has the English UI). `AppScope` hides the features when `READER_APP` is set.
  - **Now we work on Stream (user's decision 2026-12-23, until they say otherwise):** every change, shared reader and book code too, goes to `stream` (not through `lexistream-dev`), in the order given in «Stream: завершение задачи и установка на iPhone» below. Don't commit to `lexistream-dev` and don't merge it into `stream` unless the user asks. Never merge `stream` into `lexistream-dev`: that would turn LexiStream into Stream.
  - The usual rule, paused for now: shared work (reader, books) goes to `lexistream-dev`, then `git merge lexistream-dev` into `stream`; Stream-only changes go to `stream` only.
  - `./scripts/run_tests.sh` checks that the URL scheme and app group in the plists and entitlements match `AppBrand`.
  - Branch `stream` is checked out in its own folder `../test-git-stream` (a git worktree of this repo), and Stream is installed on the iPhone only from there; the main folder `test-git` stays on `lexistream-dev`, because other sessions share it. Build there with `-derivedDataPath build/DerivedData` (gitignored), so its build doesn't mix with LexiStream's in `~/Library/Developer/Xcode/DerivedData`.
- **WordLearner** (original app) lives in `main`, which is **frozen**: don't commit or cherry-pick anything to `main` unless the user asks.
- Same project and scheme (`myProject`) everywhere; the branch decides which app gets built. Other branches only for temporary experiments.

## Stream: завершение задачи и установка на iPhone
Когда задача, меняющая приложение, закончена, выполни по порядку:
1. Закоммить только свои правки. Чужие незакоммиченные файлы не трогай.
2. Влей в свою ветку свежий `stream`, затем собери приложение и запусти `./scripts/run_tests.sh`.
3. Если всё прошло, влей свою ветку в `stream` и отправь `stream` на GitHub обычным push, без force.
4. Поставь Stream на iPhone командой `/install` из папки `test-git-stream`, ветка `stream`.
5. Напиши пользователю, какой коммит установлен и что проверить на телефоне.

Подробные шаги — в навыке `/finish` (`.claude/skills/finish/SKILL.md`), установка — в `/install` (`.claude/skills/install/SKILL.md`).
- Навыка нет в списке (чат открыт выше папки кода) — прочитай его файл `SKILL.md` и выполни по шагам. Hook тогда тоже не работает, поэтому `check_stream_install.py` запусти явно.
- Без отправки на GitHub задача не закончена: после push хеши `stream` и `origin/stream` должны совпасть, только потом установка.
- Очередь между чатами: слияние в `stream`, push, сборка в `test-git-stream` и установка — только со взятой очередью (`python3 scripts/stream_lock.py take "<чат>"`, снять — `release <ключ>`). Чужую не снимай, даже если она похожа на забытую: скажи, кто держит и как давно, и спроси. Не держи её, пока ждёшь пользователя.

Запреты:
- Не ставь Stream на iPhone из другой ветки: это заменит версию с работой других чатов. Исключение: пользователь сам попросил поставить пробную версию из конкретной ветки.
- Если сборка или тесты не прошли либо есть конфликт, который нельзя уверенно разобрать, не вливай и не ставь. Объясни, что случилось.
- Если в `test-git-stream` есть чужие незакоммиченные правки, не ставь: они попадут в сборку. Сначала спроси пользователя.
- Если iPhone заблокирован или недоступен, попроси разблокировать его и жди не больше 2 минут. Потом скажи, что осталась только установка, и дай команду `/Users/spartak/Documents/myProject/test-git-stream/scripts/deliver_stream.sh` (сама пересоберёт, если `stream` ушёл вперёд). Не пиши, что приложение обновлено, пока установка не прошла.

Правило не касается LexiStream и задач, которые не меняют приложение (макеты, тексты, документация).

Автоматическая проверка: hook `.claude/hooks/stream-install-guard.sh` (`.claude/settings.json`, логика — `scripts/check_stream_install.py`, тест — `scripts/test_stream_install.py`) останавливает `xcrun devicectl device install app`, если Stream собран не из ветки `stream` или в той копии есть незакоммиченные правки.
- Путь к `.app` пиши в команде явно и полностью: с переменной, `~`, `*` или относительным путём команда блокируется для любого приложения, потому что приложение нельзя определить.
- Пробная версия: `STREAM_TRIAL_BRANCH=<ветка> xcrun devicectl device install app …`, где `<ветка>` — та, из которой собрано приложение. Только если пользователь сам попросил поставить из этой ветки (для `stream` с чужими правками — если он разрешил после вопроса). Сам этот признак не добавляй.
- `deliver_stream.sh` ставит сам, hook его не видит: ту же проверку он запускает внутри, пробные версии не ставит.
- Hook работает только в сессии Claude Code, открытой в папке самой копии. Если сессия открыта в другой папке (например, на уровень выше), он не загружается, поэтому перед установкой запускай проверку сам: `python3 scripts/check_stream_install.py /полный/путь/myProject.app` (это шаг `/install`).

## Build and Test Commands
- Build (simulator): xcodebuild -project myProject.xcodeproj -scheme myProject -destination 'generic/platform=iOS Simulator' -configuration Debug build
- Build (iPhone): xcodebuild -project myProject.xcodeproj -scheme myProject -destination 'generic/platform=iOS' -configuration Debug -allowProvisioningUpdates build
  - Build with `-scheme`, not `-target`: since the FluidAudio package (Kokoro on Neural Engine) was added, `-target` fails with «failed creating index directory '-I/Users/…': Read-only file system» (and leaves junk in `myProject.xcodeproj/-Xcc/`, gitignored).
  - The app lands in DerivedData (`~/Library/Developer/Xcode/DerivedData/myProject-*/Build/Products/Debug-iphoneos/myProject.app`); install on the iPhone with `xcrun devicectl device install app --device <id> <full path>` (Stream — only by the rule above), on a simulator with `xcrun simctl install <device> <path>`.
  - The scheme is shared (`myProject.xcodeproj/xcshareddata/xcschemes/myProject.xcscheme`) since 2026-10-03; before that the auto-generated scheme once reported BUILD SUCCEEDED without compiling. If any build shows no `SwiftCompile` steps after source changes, don't trust it.
- Install on the iPhone: the `/install` skill (`.claude/skills/install/`) builds through `scripts/checked_build.sh` (own log per run, real exit code, `BUILD SUCCEEDED` and `SwiftCompile` checks, stops below 8 GB of free disk), checks the phone lock state, then installs. Stream — only from `test-git-stream`, see the rule above.
- Test: `./scripts/run_tests.sh` — word list checks plus logic tests (`scripts/logic-tests/main.swift`, compiled with `swiftc` on the Mac, no phone needed). There is no Xcode test target; UI is checked on the simulator/iPhone.
- UI check (Stream, simulator): `./scripts/ui-check/run.sh <classic|sketch|glass>` walks 29 screens in light and dark and saves screenshots plus the list of controls; `./scripts/ui-check/compare.sh build/ui-check/classic build/ui-check/glass` fails if a control is missing. Build for the simulator first (`-derivedDataPath build/DerivedData`). Details — `scripts/ui-check/README.md`.

## Glass design («Стекло», Stream)
- Third `AppDesign` option next to «Классический» and «Скетч», rolled out screen by screen (mockup and spec — `design/stream-glass/`). Where a screen has no glass yet, it looks exactly like «Классический».
- Only the look changes: same buttons, menus, gestures and order. Behaviour changes (hiding the clock, auto-hiding panels, removing the duplicate «Подписки») only with the user's yes. Feature list to keep — `design/stream-glass/FEATURES.md`.
- Glass surfaces: `.glassSurface(.thin / .regular / .thick, in: shape, tint:)` (`Views/Core/GlassSurface.swift`); in the reader pass the page colour as `tint`. On iOS 26+ it is Apple's Liquid Glass (`glassEffect`, tinted with the page colour; user's decision 2026-12-23: «как у Apple»), on iOS 18–25 a material plus tone layer.
- Transparency slider (Profile → «Оформление», only in «Стекло»): `GlassDensity` (`glass_density`, 0 clear … 1 dense, 0.5 = the standard look). `GlassSurface` reads it itself, so new glass needs nothing extra. The clear end keeps some tint on purpose, for legibility. The iOS 26+ reader menu is a system sheet and ignores the slider; Reduce Transparency and Increase Contrast override it.
- After each stage: build, `./scripts/run_tests.sh`, the UI check (glass vs classic, and classic vs the baseline from before the stage), then `stream` and the iPhone by the rule above.

## Reader menu and selection card (Stream)
- Decisions and pictures — `design/stream-reader-menu/` (variant A, 2026-12-29). Every function has one place: no duplicates between the header, the four bottom buttons (Содержание, Слушать, Режим, Вид) and «Ещё».
- «Содержание» — `ReaderContentsSheet`, «Вид» — `ReaderLookSheet` (also opened from the profile), selected text — `ReaderSelectionCard` (`ReaderSelectionCardHost` places it).
- A new reading setting is a row in one of the tabs of «Вид»; the page changes at once through its `changeKey`.

## Profile and settings (Stream)
- Screens — `myProject/Views/Profile/Stream` (rows and groups — `SettingsKit.swift`), decisions and mock-up — `design/stream-profile/`. The other files in `Views/Profile` are LexiStream's screens.
- One list of settings: a new setting is a row in `SettingsList` (or on one of its inner screens) that shows its current value.
- A new `UserDefaults` setting also goes into the backup: `settingsKeys` / `lookKeys` / `readingKeys` in `Services/Backup.swift`.
- Read-aloud speed is one for the whole app: `BookSpeed.key`, changed only in the player (user's decision 2026-12-28: not in settings or the reader's menus). LibriVox recordings keep their own.
- Reading time lives in a JSON file (`ReadingLog`), not in SwiftData, so statistics don't need a schema version. It never leaves the phone (except in a backup file the user saves).

## Assistant (Stream)
- Chat about the book with the reader's own AI service: Claude, DeepSeek or any OpenAI-format address. No server of ours: iPhone → service. Decisions, mock-ups and stages — `design/stream-assistant/`.
- Engine — `myProject/Services/Assistant` (Foundation only, covered by `./scripts/run_tests.sh`), app side — `Services/AssistantCenter.swift`, screens — `Views/Profile/Stream/Assistant`.
- No spoilers (user's decision 2026-12-31): before every question the place where the reader stopped is checked. Characters and events are searched only up to it (`AssistantBook.stopped`). A new book tool must keep that limit.
- The key lives only in the Keychain (`AssistantKeys`): never in the backup, logs, tests or chat. Nothing is sent before the consent alert.
- Notes and bookmarks are only proposed: a card with «Добавить», the assistant never writes to the book itself.
- Conversation history is append-only (Claude checks it); a failed or stopped question is rolled back whole.
- Checking without spending money: DEBUG launch argument `-assistant_debug_base http://localhost:<port>` sends Claude and DeepSeek requests to a local test server. Real questions with a real key — only by the user.

## Servers
- `server/account` (login and account), `server/ai` (AI hints and book word translation, with quotas and a monthly budget), `server/word-race` — Cloudflare Workers deployed with `wrangler`.
- `server/stream-site` — public pages of the Stream app for App Store: `/privacy` (privacy policy, RU + EN) and `/` (support; redirects to `/privacy` until a contact email is set in `CONTACT`). https://stream-site.abalmazspartak.workers.dev — no keys, no storage. If Stream starts sending anything new (a server call, analytics), update the policy and `myProject/PrivacyInfo.xcprivacy` in `stream`.
- Local secrets live in `server/**/.dev.vars` (gitignored); never commit keys.

## English UI (Stream only)
- `myProject/Localizable.xcstrings`: source language Russian (the Russian text in code is the key), English translations. LexiStream doesn't build it, so it stays Russian-only.
- Text shown via `String` (button titles, alerts, helper params) must be `String(localized: "…")`, or iOS won't translate it.
- After adding UI text: build Stream, `python3 scripts/l10n_strings.py sync`, then `missing` → translate → `import file.tsv`. `./scripts/run_tests.sh` fails if a string has no English translation.
- Russian values are written into the catalog too (`sync`/`import` do it): without a Russian table iOS falls back to English on Russian phones.
- iOS permission texts (camera, microphone, speech recognition, local network): Russian is in the project settings (`INFOPLIST_KEY_…UsageDescription`) and `Info.plist`, both languages are in `myProject/InfoPlist.xcstrings`. Change them together; `./scripts/run_tests.sh` compares them. In Stream only a website in the built-in browser can ask for the camera or microphone.
- In-app switch (Profile → «Язык», `AppLanguage`) writes the app's `AppleLanguages`, like iOS per-app language; takes effect after a restart.
- Translating words from books: `TranslationTarget` — LexiStream always Russian; Stream uses the phone language (English phone → only «Толкование»).

## Database schema (SwiftData)
- The schema is versioned: `Shared/AppSchema.swift` (`SchemaV1`, version 1.0.0 since 2026-12-13) and `AppSchemaMigrationPlan`; the app and the widget open the store via `AppGroup.container(url:)`.
- Changing stored fields of any `@Model` in `Shared/` needs a new schema version and a migration stage, otherwise an update can fail to open people's databases (books, bookmarks, words). `./scripts/run_tests.sh` compares the fields with `scripts/schema.lock.json` and fails until you add `SchemaV<N+1>`, a stage, and run `python3 scripts/check_schema.py --update`.

## Word List (master database)
- `myProject/Resources/words.csv` is the single source of truth for built-in words. Edit it, never regenerate it from an external spreadsheet export without merging.
- Columns: `Word,PoS,IPA,Translation,Example,Level,Topic,Tags`. IPA without brackets, translation variants separated by commas, target word in the example marked `<b>…</b>`, one meaning per row.
- After any change run: `python3 scripts/validate_words.py` (exit code 1 = errors). New level files: `python3 scripts/validate_words.py path/to/file.csv`.
- Then regenerate the lookup list for checking new words against the base: `python3 scripts/export_word_list.py` (writes `existing_words.txt`).
- Both steps run automatically after any Claude edit of `words.csv` (hook `.claude/hooks/words-check.sh`); read its output and fix reported errors.

## Code Style Guide
- Use modern Swift concurrency (async/await), avoid completion handlers.
- Keep SwiftUI views small and decomposed.
- Use explicit types only when type inference fails.

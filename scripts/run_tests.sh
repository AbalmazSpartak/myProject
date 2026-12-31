#!/bin/bash
# Все автоматические проверки без телефона: слова (скрипты) и логика приложения (Swift на компьютере).
# Запуск из корня репозитория: ./scripts/run_tests.sh
set -u
cd "$(dirname "$0")/.."
status=0

echo "== Слова: структура и ошибки =="
python3 scripts/validate_words.py || status=1

echo; echo "== Слова: темы и теги =="
python3 scripts/check_words_topics.py || status=1

echo; echo "== Словарь «Интерфейс приложений» =="
python3 scripts/check_interface_words.py || status=1

echo; echo "== Схема базы (версии SwiftData) =="
python3 scripts/check_schema.py || status=1

echo; echo "== Английский интерфейс Stream (Localizable.xcstrings) =="
python3 scripts/l10n_strings.py check || status=1

echo; echo "== Info.plist и AppBrand (LexiStream / Stream) =="
python3 scripts/check_reader_plist.py || status=1

echo; echo "== Защита установки Stream на iPhone =="
python3 scripts/test_stream_install.py || status=1

echo; echo "== Очередь и сборка Stream =="
python3 scripts/test_stream_queue.py || status=1

echo; echo "== Логика приложения (Swift) =="
BIN="$(mktemp -d)/logic-tests"
swiftc -swift-version 6 -default-isolation MainActor -enable-upcoming-feature NonisolatedNonsendingByDefault -o "$BIN" \
  Shared/BookParser.swift Shared/BookFormats.swift Shared/MOBIBook.swift Shared/ComicStore.swift Shared/BookFigures.swift Shared/BookFonts.swift Shared/ZipArchive.swift Shared/Book.swift Shared/Word.swift Shared/Category.swift Shared/WordList.swift \
  Shared/CommunityTopic.swift Shared/TopicBlock.swift Shared/TopicComment.swift Shared/UserProfile.swift Shared/StudyScope.swift \
  Shared/FSRSCalculator.swift Shared/StudyLimits.swift Shared/DailyStreak.swift Shared/DailyStudy.swift Shared/AppGroup.swift Shared/AppBrand.swift Shared/AppSchema.swift Shared/AppSchemaV1.swift Shared/AppSchemaV2.swift Shared/BookMetadata.swift \
  myProject/Services/AppMode.swift myProject/Services/GlassDensity.swift myProject/Services/TranscriptionLookup.swift myProject/Services/PDFBook.swift myProject/Services/PDFFigures.swift myProject/Services/PDFContents.swift myProject/Services/PDFNotes.swift myProject/Services/PDFDropCap.swift myProject/Services/AmbientSynth.swift myProject/Services/PDFPages.swift myProject/Services/ComicBook.swift myProject/Services/OPDS.swift myProject/Services/WebFeed.swift myProject/Services/LibraryOrder.swift myProject/Services/BookLabels.swift \
  myProject/Services/ParallelText.swift myProject/Services/ChapterNumbering.swift myProject/Services/ChapterTitleCase.swift myProject/Services/BookOutline.swift myProject/Services/PlayerClock.swift myProject/Services/RecordingChapters.swift myProject/Services/AudioPlaceMatch.swift myProject/Services/LiveAlignment.swift \
  myProject/Services/RussianPlural.swift myProject/Services/PageSegments.swift myProject/Views/Books/PhonicsPalette.swift myProject/Models/BookMarks.swift myProject/Models/BookWordOrder.swift myProject/Services/BookWordStatus.swift myProject/Services/BookDifficulty.swift myProject/Services/BookPersonalFit.swift myProject/Services/BookPhrases.swift myProject/Services/BookDuplicates.swift myProject/Services/WordStretch.swift \
  myProject/Services/TextWordExtractor.swift myProject/Services/ColloquialForms.swift myProject/Services/ReadingRules.swift \
  myProject/Services/ReadingNotes.swift myProject/Services/PronunciationDictionary.swift myProject/Services/DialogueSpans.swift myProject/Services/BookLanguage.swift myProject/Services/BookExample.swift myProject/Services/SentenceStep.swift myProject/Services/WordExport.swift myProject/Services/CatalogCache.swift myProject/Services/OpenLibrary.swift myProject/Views/Books/BookEditDraft.swift myProject/Services/AudiobookDraft.swift myProject/Services/SpeechCut.swift myProject/Services/ReadingLog.swift myProject/Services/BookSpeed.swift myProject/Services/BackupArchive.swift \
  myProject/Services/Assistant/*.swift \
  scripts/logic-tests/main.swift 2>&1 | grep -E "error" | head -20
# Словарь произношения ищется рядом с программой (Bundle.main) — как в приложении
cp myProject/Resources/cmudict.txt "$(dirname "$BIN")/"
if [ -x "$BIN" ]; then "$BIN" || status=1; else echo "Не удалось собрать тесты логики"; status=1; fi

echo; [ $status -eq 0 ] && echo "ИТОГ: всё в порядке" || echo "ИТОГ: есть ошибки (см. выше)"
exit $status

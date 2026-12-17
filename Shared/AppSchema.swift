import SwiftData

/// Схема базы по версиям. У людей база остаётся от прошлых версий приложения: поменяли хранимые поля модели —
/// нужна новая версия схемы, иначе обновление может не открыть базу (книги, закладки, слова станут недоступны).
///
/// Как менять модель:
/// - добавить необязательное поле или поле со значением по умолчанию — хватает лёгкого переноса: новая
///   SchemaV<N+1> со снимком моделей и шаг `.lightweight(fromVersion:toVersion:)`;
/// - переименовать, поменять тип, разбить поле — шаг `.custom` с переносом данных;
/// - после правки — `python3 scripts/check_schema.py --update` (проверка в run_tests.sh сверяет поля со снимком).
///
/// Версии:
/// - 1 (2026-12-13) — база как была до записи версий. Снимок её моделей — AppSchemaV1.swift (не менять);
/// - 2 (2026-12-17) — у книги группа (`groupName`) и теги (`tags`); у старых книг они пустые.
///
/// Верхние классы (Word, Book…) — всегда последняя версия. Новая версия: классы прошлой копируются
/// в её снимок (AppSchemaV<N>.swift, внутри enum SchemaV<N>), потом правится верхний класс
nonisolated enum SchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [SchemaV1.Word.self, SchemaV1.Category.self, SchemaV1.UserProfile.self, SchemaV1.WordList.self,
         SchemaV1.CommunityTopic.self, SchemaV1.TopicAudioClip.self, SchemaV1.TopicComment.self, SchemaV1.Book.self]
    }
}

nonisolated enum SchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [Word.self, Category.self, UserProfile.self, WordList.self,
         CommunityTopic.self, TopicAudioClip.self, TopicComment.self, Book.self]
    }
}

/// Шаги переноса базы между версиями схемы
nonisolated enum AppSchemaMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self] }
    static var stages: [MigrationStage] { [v1toV2] }

    /// Группа и теги книг — новые поля со значением по умолчанию, данные переносить не нужно
    static let v1toV2 = MigrationStage.lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self)
}

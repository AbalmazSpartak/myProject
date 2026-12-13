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
/// Версия 1 (2026-12-13) — база как была до записи версий; сами модели не менялись.
/// Когда появится версия 2, классы версии 1 копируются сюда внутрь SchemaV1 (как они были), а верхние
/// классы (Word, Book…) становятся версией 2
nonisolated enum SchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [Word.self, Category.self, UserProfile.self, WordList.self,
         CommunityTopic.self, TopicAudioClip.self, TopicComment.self, Book.self]
    }
}

/// Шаги переноса базы между версиями схемы. Пока версия одна — шагов нет
nonisolated enum AppSchemaMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

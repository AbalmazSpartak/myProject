import Foundation
import SwiftData

/// Снимок моделей версии 2 схемы базы (2026-12-17 … 2026-12-18) — какими они были, до подзаголовка, серии, издания
/// и описания книг. По нему SwiftData узнаёт базу версии 2 и переносит её в версию 3. НЕ МЕНЯТЬ: правки модели — только в новой версии.
/// Методы и вычисляемые свойства не нужны, только хранимые поля (имена, типы, @Attribute и @Relationship — как были).
/// check_schema.py этот файл не читает: снимок в scripts/schema.lock.json — всегда последней версии
extension SchemaV2 {
    @Model
    final class Book {
        var id: UUID = UUID()
        var title: String = ""
        var author: String = ""
        var addedAt: Date = Date()
        var lastOpenedAt: Date?
        var gutenbergID: Int?
        @Attribute(.externalStorage) var coverData: Data?
        @Attribute(.externalStorage) var chaptersData: Data = Data()
        var paragraphCount: Int = 0
        var position: Int = 0
        var furthest: Int = 0
        @Attribute(.externalStorage) var translationData: Data?
        @Attribute(.externalStorage) var alignmentData: Data?
        var bookmarksData: Data?
        var notesData: Data?
        @Attribute(.externalStorage) var inkData: Data?
        var hasInk: Bool = false
        var isTextPending: Bool = false
        var format: String = ""
        var groupName: String = ""
        var tags: [String] = []

        init() {}
    }

    @Model
    final class Category {
        var id: UUID = UUID()
        var name: String = ""
        @Relationship(deleteRule: .cascade, inverse: \Word.category)
        var words: [Word] = []

        init() {}
    }

    @Model
    final class CommunityTopic {
        var id: UUID = UUID()
        var section: String = ""
        var title: String = ""
        var text: String = ""
        var words: [TopicWord] = []
        var createdAt: Date = Date()
        var blocksData = Data()
        var savedAt: Date?
        var isMine = true
        var rating = 0
        var reactions: [String] = []
        @Relationship(deleteRule: .cascade, inverse: \TopicAudioClip.topic)
        var audioClips: [TopicAudioClip] = []
        @Relationship(deleteRule: .cascade, inverse: \TopicComment.topic)
        var comments: [TopicComment] = []

        init() {}
    }

    @Model
    final class TopicAudioClip {
        var id: UUID = UUID()
        @Attribute(.externalStorage) var data: Data = Data()
        var fileExtension: String = ""
        var topic: CommunityTopic?

        init() {}
    }

    @Model
    final class TopicComment {
        var id: UUID = UUID()
        var text: String = ""
        var authorName: String = ""
        var createdAt: Date = Date()
        var editedAt: Date?
        var parentID: UUID?
        var isMine = true
        var isLikedByMe = false
        var othersLikeCount = 0
        var topic: CommunityTopic?

        init() {}
    }

    @Model
    final class UserProfile {
        var id: UUID = UUID()
        var name: String = "Студент"
        var flashcardsEnRuCorrect: Int = 0
        var flashcardsEnRuTotal: Int = 0
        var flashcardsRuEnCorrect: Int = 0
        var flashcardsRuEnTotal: Int = 0
        var quizEnRuCorrect: Int = 0
        var quizEnRuTotal: Int = 0
        var quizRuEnCorrect: Int = 0
        var quizRuEnTotal: Int = 0
        var tetrisHighScore: Int = 0
        @Attribute(.externalStorage) var avatarData: Data?

        init() {}
    }

    @Model
    class Word {
        var english: String = ""
        var russian: String = ""
        var transcription: String = ""
        var example: String = ""
        var category: Category?
        var isMistake: Bool = false
        var cefrLevel: String = "A1"
        var partOfSpeech: String = ""
        var tags: String = ""
        var isCustom: Bool = false
        var lists: [WordList] = []
        var bookExample: String = ""
        var bookExampleSource: String = ""
        var state: FSRSState = FSRSState.new
        var difficulty: Double = 0.0
        var stability: Double = 0.0
        var dueDate: Date = Date()
        var reps: Int = 0
        var lapses: Int = 0
        var lastReview: Date? = nil
        @Attribute(.externalStorage) var imageData: Data? = nil
        var isImageHidden: Bool = false
        var imageNotFound: Bool = false
        var imageVariant: Int = 0

        init() {}
    }

    @Model
    final class WordList {
        var id: UUID = UUID()
        var name: String = ""
        var createdAt: Date = Date()
        @Relationship(deleteRule: .nullify, inverse: \Word.lists)
        var words: [Word] = []
        var frequencies: [String: Int] = [:]
        @Attribute(.externalStorage) var photosData: Data? = nil

        init() {}
    }
}

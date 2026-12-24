import Foundation

nonisolated struct WordDTO: Sendable {
    let english: String
    let partOfSpeech: String
    let transcription: String
    let russian: String
    let example: String
    let cefrLevel: String
    let categoryName: String
    let tags: String
}

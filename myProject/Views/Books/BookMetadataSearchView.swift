import SwiftUI

/// «Найдено в Open Library»: выбрать подходящее издание — его сведения и обложка лягут в поля окна «Изменить книгу»
struct BookMetadataSearchView: View {
    let candidates: [OpenLibrary.Candidate]
    let onChoose: (OpenLibrary.Candidate) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(candidates) { candidate in
                Button {
                    onChoose(candidate)
                    dismiss()
                } label: { row(candidate) }
                .buttonStyle(.plain)
                .listRowBackground(Color.brandBackground)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.brandBackground.ignoresSafeArea())
            .navigationTitle("Найдено в Open Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Text("Выберите издание: его сведения лягут в поля без замка. Сохранить их можно будет кнопкой «Сохранить».")
                    .scaledFont(size: 12)
                    .foregroundStyle(Color.brandMuted)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(Color.brandBackground)
            }
        }
    }

    private func row(_ candidate: OpenLibrary.Candidate) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RemoteCover(url: candidate.thumbnailURL)
                .frame(width: 48, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(candidate.title)
                    .scaledFont(size: 16, weight: .semibold)
                    .foregroundStyle(Color.brandDark)
                    .lineLimit(2)
                if !candidate.subtitle.isEmpty {
                    Text(candidate.subtitle)
                        .scaledFont(size: 14)
                        .foregroundStyle(Color.brandDark)
                        .lineLimit(2)
                }
                if !candidate.author.isEmpty {
                    Text(candidate.author)
                        .scaledFont(size: 14)
                        .foregroundStyle(Color.brandMuted)
                }
                let details = [candidate.year, candidate.publisher].filter { !$0.isEmpty }.joined(separator: " · ")
                if !details.isEmpty {
                    Text(details)
                        .scaledFont(size: 13)
                        .foregroundStyle(Color.brandMuted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

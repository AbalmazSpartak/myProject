import SwiftUI

/// Ленточка закладки в углу страницы
struct BookmarkRibbon: View {
    var body: some View {
        Image(systemName: "bookmark.fill")
            .font(.system(size: 22))
            .foregroundStyle(Color.brandTint)
            .offset(y: -4)
            .accessibilityLabel("Закладка")
    }
}

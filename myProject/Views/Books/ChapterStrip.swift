import SwiftUI

/// Лента глав: ширина куска — длина главы, закрашено прочитанное, метка — где остановились.
/// Больше 40 глав — сплошная полоса
struct ChapterStrip: View {
    /// Длина каждой главы, в знаках
    let lengths: [Int]
    /// Где остановились: глава и прочитанная доля; nil — книгу ещё не открывали
    var place: BookOutline.Place?
    /// Метка места; у комикса и пока текст разбирается — просто полоса
    var showsMark = true

    private static let height: CGFloat = 9
    /// На столько метка выступает над полосой и под ней
    private static let overhang: CGFloat = 5

    var body: some View {
        Canvas { context, size in draw(in: &context, width: size.width) }
            .frame(height: Self.height + Self.overhang * 2)
            .padding(.vertical, -Self.overhang)
            .accessibilityHidden(true)
    }

    private func draw(in context: inout GraphicsContext, width: CGFloat) {
        let segments = ChapterStripLayout.segments(lengths: lengths, width: width)
        guard !segments.isEmpty else { return }
        let isSketch = AppDesign.isSketch
        let read = isSketch ? NewStyle.yellow : Color.brandTint
        let track = isSketch ? Color.cardBackground : Color.brandDark.opacity(0.22)
        let mark = place.flatMap { place in
            segments.indices.contains(place.chapter) ? segments[place.chapter].start + segments[place.chapter].width * min(max(place.fraction, 0), 1) : nil
        }
        // Сплошная полоса — один кусок
        let pieces = ChapterStripLayout.isSolid(lengths.count) ? [(start: 0.0, width: Double(width))] : segments.filter { $0.width > 0 }
        for (index, piece) in pieces.enumerated() {
            let rect = CGRect(x: piece.start, y: Self.overhang, width: piece.width, height: Self.height)
            let shape = Self.shape(rect, isFirst: index == 0, isLast: index == pieces.count - 1)
            context.fill(shape, with: .color(track))
            if let mark, mark > piece.start {
                context.drawLayer { layer in
                    layer.clip(to: shape)
                    layer.fill(Path(CGRect(x: rect.minX, y: rect.minY, width: min(mark - rect.minX, rect.width), height: rect.height)),
                               with: .color(read))
                }
            }
            if isSketch { context.stroke(shape, with: .color(NewStyle.outline), lineWidth: 1.2) }
        }
        guard showsMark, let mark else { return }
        let line = CGRect(x: min(max(mark - 1.5, 0), width - 3), y: 0, width: 3, height: Self.height + Self.overhang * 2)
        // Просвет вокруг метки — цветом карточки
        context.fill(Path(roundedRect: line.insetBy(dx: -2, dy: 0), cornerRadius: 3), with: .color(.cardBackground))
        context.fill(Path(roundedRect: line, cornerRadius: 1.5), with: .color(.brandDark))
    }

    /// Края ленты скруглены, стыки глав — почти прямые
    private static func shape(_ rect: CGRect, isFirst: Bool, isLast: Bool) -> Path {
        let outer = min(rect.height / 2, rect.width / 2), inner = min(2, rect.width / 2)
        return Path(roundedRect: rect, cornerRadii: RectangleCornerRadii(topLeading: isFirst ? outer : inner, bottomLeading: isFirst ? outer : inner,
                                                                         bottomTrailing: isLast ? outer : inner, topTrailing: isLast ? outer : inner))
    }
}

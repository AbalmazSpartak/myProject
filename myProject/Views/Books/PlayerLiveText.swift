import SwiftUI
import UIKit

/// Чем набран живой текст плеера: шрифт книги чуть крупнее обычного и цвета приложения
struct PlayerTextLook: Equatable {
    let font: UIFont
    let text: UIColor
    /// Соседние абзацы — тише
    let muted: UIColor
    /// Подложка читаемого слова
    let marker: UIColor
    /// Черта слева от повторяемой фразы
    let bar: UIColor

    /// Поля текста — как у остального плеера
    static let margin: CGFloat = 20

    static func current(book: UUID) -> PlayerTextLook {
        let style = ReaderStyle.current(book: book)
        let size = min(max((style.fontSize * 1.2).rounded(), 19), 32)
        // «Скетч»: слово под жёлтым маркером; ночью маркер полупрозрачный — светлые буквы на нём читаются
        let yellow = UIColor(NewStyle.yellow)
        let marker = AppDesign.isSketch
            ? UIColor { yellow.resolvedColor(with: $0).withAlphaComponent($0.userInterfaceStyle == .dark ? 0.36 : 0.75) }
            : UIColor(Color.brandAccent)
        return PlayerTextLook(font: style.typeface.uiFont(size: size), text: UIColor(Color.brandDark), muted: UIColor(Color.brandMuted),
                              marker: marker, bar: UIColor(AppDesign.isSketch ? Color.brandDark : Color.brandTint))
    }

    var lineHeight: CGFloat { (font.pointSize * 1.4).rounded() }
}

/// Живой текст плеера: читаемый абзац яркий, слово — на подложке, строки идут за голосом. Пролистали пальцем — через
/// несколько секунд текст вернётся к голосу. Нажатие на фразу — слушать с неё
struct PlayerLiveText: UIViewRepresentable {
    /// Книга, глава и версия текста: сменились — текст собирается заново
    let chapter: String
    let paragraphs: [String]
    let look: PlayerTextLook
    /// Где голос: абзац и символ
    let spot: PlayerSpot
    /// Слово или фраза на подложке, символы абзаца spot
    var marked: NSRange?
    /// Повторяемая фраза того же абзаца — черта слева
    var repeated: NSRange?
    /// Голос читает: после прокрутки пальцем текст сам возвращается к нему
    let isPlaying: Bool
    /// Двигают ползунок: текст идёт сразу, без анимации
    var isScrubbing = false
    /// Меняется, когда место выбрал человек (фраза, ползунок, «Вернуться»): текст сразу идёт туда
    let step: Int
    /// Сколько точек внизу текст плавно исчезает
    let fade: CGFloat
    let onTap: (PlayerSpot) -> Void

    func makeUIView(context: Context) -> PlayerTextView { PlayerTextView() }

    func updateUIView(_ view: PlayerTextView, context: Context) {
        view.onTap = onTap
        view.show(self)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PlayerTextView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 300, height: proposal.height ?? 200)
    }
}

/// Сам текст: UITextView с TextKit 1 — нужны точные прямоугольники слов и символ под пальцем
final class PlayerTextView: UIView, UITextViewDelegate {
    var onTap: ((PlayerSpot) -> Void)?

    private let text = UITextView(usingTextLayoutManager: false)
    /// Под буквами: подложка слова и черта повтора
    private let marker = CAShapeLayer()
    private let bar = CAShapeLayer()
    private let fading = CAGradientLayer()

    private var shown: PlayerLiveText?
    private var lengths: [Int] = []
    /// Абзацы главы, которые сейчас в тексте, и где начинается каждый
    private var part = 0..<0
    private var starts: [Int] = []
    private var bright: Int?
    /// Листают пальцем (или только что листали) — текст за голосом не идёт
    private var isHeld = false
    private var returning: Task<Void, Never>?
    /// До этого времени текст едет сам: новое слово не перезапускает движение
    private var movingUntil = Date.distantPast
    private var laidOutWidth: CGFloat = 0

    /// Через сколько секунд после прокрутки пальцем текст возвращается к голосу
    private static let returnDelay: Duration = .seconds(4)
    private static let topInset: CGFloat = 12

    override init(frame: CGRect) {
        super.init(frame: frame)
        text.isEditable = false
        text.isSelectable = false
        text.backgroundColor = .clear
        text.showsVerticalScrollIndicator = false
        text.alwaysBounceVertical = true
        text.scrollsToTop = false
        text.contentInsetAdjustmentBehavior = .never
        text.textContainer.lineFragmentPadding = 0
        // Раскладка по порядку: иначе место далёкого абзаца — прикидка, и текст прыгал бы
        text.layoutManager.allowsNonContiguousLayout = false
        text.delegate = self
        text.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        for layer in [marker, bar] {
            layer.zPosition = -1
            text.layer.insertSublayer(layer, at: 0)
        }
        addSubview(text)
        layer.mask = fading
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Текст главы")
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PlayerTextView, _) in view.paint() }
    }

    required init?(coder: NSCoder) { nil }

    // MARK: - Что показать

    func show(_ new: PlayerLiveText) {
        let old = shown
        shown = new
        let isNewText = old?.chapter != new.chapter || old?.look != new.look || old?.paragraphs.count != new.paragraphs.count
        if isNewText {
            lengths = new.paragraphs.map { ($0 as NSString).length }
            isHeld = false
            returning?.cancel()
        }
        if old?.fade != new.fade { setNeedsLayout() }
        guard bounds.width > 0 else { return }
        // Место выбрал человек или голос снова пошёл — текст идёт к нему, даже если его только что листали
        let isStep = old?.step != new.step || (new.isPlaying && old?.isPlaying == false)
        if isStep {
            isHeld = false
            returning?.cancel()
        }
        if isNewText {
            build(around: new.spot.paragraph)
            text.contentOffset = .zero
            follow(always: true, animated: false)
        } else {
            if !isHeld, PlayerTextWindow.needsMove(part, lengths: lengths, paragraph: new.spot.paragraph) { moveWindow(to: new.spot.paragraph) }
            paint()
            guard !isHeld else { return }
            follow(always: new.isScrubbing || isStep, animated: !new.isScrubbing)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, let shown else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fading.frame = bounds
        fading.colors = [UIColor.clear, .black, .black, .clear].map(\.cgColor)
        fading.locations = [0, NSNumber(value: Double(Self.topInset / bounds.height)),
                            NSNumber(value: Double(max(1 - shown.fade / bounds.height, 0.3))), 1]
        CATransaction.commit()
        let isResized = text.frame != bounds
        text.frame = bounds
        // Последние строки главы тоже поднимаются к месту чтения
        let inset = UIEdgeInsets(top: Self.topInset, left: PlayerTextLook.margin, bottom: (bounds.height * 0.7).rounded(), right: PlayerTextLook.margin)
        if text.textContainerInset != inset { text.textContainerInset = inset }
        if part.isEmpty || laidOutWidth != bounds.width {
            laidOutWidth = bounds.width
            build(around: shown.spot.paragraph)
        }
        if isResized, !isHeld { follow(always: true, animated: false) }
    }

    // MARK: - Текст

    private func build(around paragraph: Int) {
        guard let shown else { return }
        part = PlayerTextWindow.range(lengths: lengths, around: paragraph)
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = shown.look.lineHeight
        style.maximumLineHeight = shown.look.lineHeight
        style.paragraphSpacing = (shown.look.font.pointSize * 0.55).rounded()
        let result = NSMutableString()
        starts = part.map { index in
            defer {
                // Картинку в живом тексте не показываем: голос её пропускает
                if !BookFigure.isFigure(shown.paragraphs[index]) { result.append(shown.paragraphs[index] + "\n") }
            }
            return result.length
        }
        text.attributedText = NSAttributedString(string: result as String, attributes: [
            .font: shown.look.font, .foregroundColor: shown.look.muted, .paragraphStyle: style,
        ])
        text.layoutManager.ensureLayout(for: text.textContainer)
        bright = nil
        paint()
    }

    /// Длинная глава: место подошло к краю показанного куска — собираем кусок вокруг него, строка остаётся на том же месте экрана
    private func moveWindow(to paragraph: Int) {
        let spot = PlayerSpot(paragraph: paragraph, offset: paragraph == shown?.spot.paragraph ? shown?.spot.offset ?? 0 : 0)
        let before = line(at: spot).map { $0.minY - text.contentOffset.y }
        build(around: paragraph)
        guard let before, let after = line(at: spot) else { return }
        text.contentOffset.y = min(max(after.minY - before, 0), lastOffset)
    }

    /// Символы абзаца главы в показанном тексте; nil — абзац не показан
    private func range(_ paragraph: Int, _ characters: NSRange? = nil) -> NSRange? {
        guard let shown, part.contains(paragraph), !BookFigure.isFigure(shown.paragraphs[paragraph]) else { return nil }
        let start = starts[paragraph - part.lowerBound]
        guard let characters else { return NSRange(location: start, length: lengths[paragraph]) }
        let location = min(max(characters.location, 0), lengths[paragraph])
        return NSRange(location: start + location, length: min(characters.length, lengths[paragraph] - location))
    }

    // MARK: - Цвета, подложка, черта

    private func paint() {
        guard let shown else { return }
        if bright != shown.spot.paragraph {
            text.textStorage.beginEditing()
            if let old = bright.flatMap({ range($0) }) { text.textStorage.addAttribute(.foregroundColor, value: shown.look.muted, range: old) }
            if let new = range(shown.spot.paragraph) { text.textStorage.addAttribute(.foregroundColor, value: shown.look.text, range: new) }
            text.textStorage.endEditing()
            bright = shown.spot.paragraph
            accessibilityValue = shown.paragraphs.indices.contains(shown.spot.paragraph) ? shown.paragraphs[shown.spot.paragraph] : nil
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let words = shown.marked.flatMap { range(shown.spot.paragraph, $0) }.map(boxes) ?? []
        let path = UIBezierPath()
        for box in words { path.append(UIBezierPath(roundedRect: box.insetBy(dx: -3, dy: -1), cornerRadius: 6)) }
        marker.path = path.cgPath
        marker.fillColor = shown.look.marker.resolvedColor(with: traitCollection).cgColor
        let phrase = shown.repeated.flatMap { range(shown.spot.paragraph, $0) }.map(boxes) ?? []
        if let first = phrase.first, let last = phrase.last {
            let line = CGRect(x: PlayerTextLook.margin - 13, y: first.minY, width: 3, height: last.maxY - first.minY)
            bar.path = UIBezierPath(roundedRect: line, cornerRadius: 1.5).cgPath
        } else {
            bar.path = nil
        }
        bar.fillColor = shown.look.bar.resolvedColor(with: traitCollection).cgColor
        CATransaction.commit()
    }

    /// Прямоугольники символов по строкам: по высоте букв, а не всей строки
    private func boxes(_ characters: NSRange) -> [CGRect] {
        guard let font = shown?.look.font, characters.length > 0 else { return [] }
        let manager = text.layoutManager, container = text.textContainer, inset = text.textContainerInset
        let glyphs = manager.glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
        var result: [CGRect] = []
        manager.enumerateLineFragments(forGlyphRange: glyphs) { line, _, _, lineGlyphs, _ in
            let part = NSIntersectionRange(lineGlyphs, glyphs)
            guard part.length > 0 else { return }
            let box = manager.boundingRect(forGlyphRange: part, in: container)
            let baseline = line.minY + manager.location(forGlyphAt: part.location).y
            result.append(CGRect(x: box.minX + inset.left, y: baseline - font.ascender + inset.top,
                                 width: box.width, height: font.ascender - font.descender))
        }
        return result
    }

    // MARK: - Вслед за голосом

    /// Строка, где стоит место; у пропущенного абзаца (картинка) — ближайшая после него
    private func line(at spot: PlayerSpot) -> CGRect? {
        guard let first = (spot.paragraph..<max(part.upperBound, spot.paragraph + 1)).first(where: { range($0) != nil }),
              let place = range(first, NSRange(location: first == spot.paragraph ? spot.offset : 0, length: 0)), text.textStorage.length > 0 else { return nil }
        let manager = text.layoutManager
        let glyph = manager.glyphIndexForCharacter(at: min(place.location, text.textStorage.length - 1))
        return manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).offsetBy(dx: 0, dy: text.textContainerInset.top)
    }

    private var lastOffset: CGFloat { max(text.contentSize.height - bounds.height, 0) }

    /// Читаемая строка ушла вниз (или место выбрали заново) — поднимаем её к верху: дальше несколько строк текст стоит на месте
    private func follow(always: Bool, animated: Bool) {
        guard let shown, bounds.height > 0, let line = line(at: shown.spot) else { return }
        let visible = bounds.height - shown.fade * 0.6
        let y = line.minY - text.contentOffset.y
        let isComfortable = y >= visible * 0.08 && line.maxY - text.contentOffset.y <= visible * 0.72
        // Строка и так на удобном месте: шаг на фразу вперёд текст не дёргает
        if isComfortable, !shown.isScrubbing, text.contentOffset.y <= lastOffset { return }
        if !always, Date() < movingUntil { return }
        let target = CGPoint(x: 0, y: min(max(line.minY - visible * 0.2, 0), lastOffset))
        guard abs(target.y - text.contentOffset.y) > 1 else { return }
        // Далеко (другая страница главы) — сразу, без долгой перемотки
        let isAnimated = animated && window != nil && !UIAccessibility.isReduceMotionEnabled && abs(target.y - text.contentOffset.y) < bounds.height * 3
        movingUntil = isAnimated ? Date(timeIntervalSinceNow: 0.5) : .distantPast
        text.setContentOffset(target, animated: isAnimated)
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        isHeld = true
        movingUntil = .distantPast
        returning?.cancel()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { release() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { release() }

    /// Отпустили: долистали до края показанного куска — подгружаем дальше; читает голос — через несколько секунд обратно к нему
    private func release() {
        if let top = paragraph(at: CGPoint(x: 0, y: text.contentOffset.y - text.textContainerInset.top + 1)),
           PlayerTextWindow.needsMove(part, lengths: lengths, paragraph: top.paragraph) {
            moveWindow(to: top.paragraph)
        }
        returning?.cancel()
        returning = Task { [weak self] in
            try? await Task.sleep(for: Self.returnDelay)
            guard !Task.isCancelled, let self, shown?.isPlaying == true else { return }
            isHeld = false
            if let paragraph = shown?.spot.paragraph, PlayerTextWindow.needsMove(part, lengths: lengths, paragraph: paragraph) { build(around: paragraph) }
            paint()
            follow(always: true, animated: true)
        }
    }

    // MARK: - Нажатие

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        let inset = text.textContainerInset
        let point = recognizer.location(in: text)
        guard let spot = paragraph(at: CGPoint(x: point.x - inset.left, y: point.y - inset.top)) else { return }
        onTap?(spot)
    }

    /// Абзац и символ в точке текста (координаты раскладки); nil — мимо строк
    private func paragraph(at point: CGPoint) -> PlayerSpot? {
        guard text.textStorage.length > 0, !starts.isEmpty else { return nil }
        let manager = text.layoutManager
        let glyph = manager.glyphIndex(for: point, in: text.textContainer)
        let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        guard point.y <= line.maxY + 12 else { return nil }
        let character = manager.characterIndexForGlyph(at: glyph)
        // Последний абзац, который начинается не позже символа; у пропущенной картинки начало то же, что у следующего
        guard let index = starts.lastIndex(where: { $0 <= character }) else { return nil }
        let paragraph = part.lowerBound + index
        return PlayerSpot(paragraph: paragraph, offset: min(character - starts[index], lengths[paragraph]))
    }
}

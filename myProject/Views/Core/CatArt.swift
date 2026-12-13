import SwiftUI

/// Позы кота у домика — раскадровка холста «LexiStream: Кот в домике» (вариант A)
nonisolated enum CatPose: Equatable {
    case sleep, peek, exit, sit, purr, happy, back

    /// Сидит снаружи (поза с мордочкой крупно)
    var isSitting: Bool { self == .sit || self == .purr || self == .happy }
}

/// Рисунок кота и домика в стиле «Скетч»: контур 1,5 pt, смещённая цветная тень. Координаты — из холста (поле 120×100)
nonisolated enum CatArt {
    static let canvas = CGSize(width: 120, height: 100)
    /// Где домик в поле рисунка: по нему нажимают дважды
    static let houseRect = CGRect(x: 60, y: 26, width: 56, height: 66)
    /// Где сидит вышедший кот: по нему нажимают, чтобы помурчал
    static let catRect = CGRect(x: 15, y: 28, width: 48, height: 64)

    struct Palette {
        let ink, cat, catShadow, wall, roof, houseShadow, door, belly, nose, ear, blush, heart, star, glint: Color

        static func of(_ scheme: ColorScheme) -> Palette {
            scheme == .dark
                ? Palette(ink: hex(0xEDE6D8), cat: hex(0xE0B040), catShadow: hex(0x2F5278), wall: hex(0x4A4326), roof: hex(0x2F5278),
                          houseShadow: hex(0x7A4A3A), door: hex(0x12100D), belly: hex(0xF2DB9A), nose: hex(0xE98F86), ear: hex(0xC77F6E),
                          blush: hex(0xE98F86), heart: hex(0xE98F86), star: hex(0xE0B040), glint: hex(0xFFF6E0))
                : Palette(ink: hex(0x26211C), cat: hex(0xEBBF47), catShadow: hex(0x72AFE3), wall: hex(0xFFF1C9), roof: hex(0x72AFE3),
                          houseShadow: hex(0xEFB59E), door: hex(0x3B3128), belly: hex(0xFFF1C9), nose: hex(0xE98F86), ear: hex(0xF0B9A8),
                          blush: hex(0xF0A9A0), heart: hex(0xE98F86), star: hex(0xEBBF47), glint: hex(0xFFFFFF))
        }

        private static func hex(_ value: UInt32) -> Color {
            Color(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
        }
    }

    /// Что меняется во времени: хвост качается, глаза моргают, кот приседает при входе и выходе
    struct Motion {
        var tailAngle: Double = 0
        var eyesClosed = false
    }

    /// Рисует всё в поле 120×100, растянутом на `size`
    static func draw(_ context: inout GraphicsContext, size: CGSize, pose: CatPose, motion: Motion, palette p: Palette) {
        let scale = size.width / canvas.width
        context.scaleBy(x: scale, y: scale)
        let line = 1.5 / scale
        let shadowOffset = 3.5 / scale
        let ctx = context

        func fill(_ path: Path, _ color: Color, stroke: Bool = true, width: CGFloat? = nil) {
            ctx.fill(path, with: .color(color))
            if stroke { ctx.stroke(path, with: .color(p.ink), style: style(width ?? line)) }
        }
        func outline(_ path: Path, _ color: Color? = nil, width: CGFloat? = nil) {
            ctx.stroke(path, with: .color(color ?? p.ink), style: style(width ?? line))
        }
        func shadow(_ paths: [Path], _ color: Color) {
            for path in paths { ctx.fill(path.offsetBy(dx: shadowOffset, dy: shadowOffset), with: .color(color)) }
        }

        func eyes(_ points: [CGPoint]) {
            for point in points { ctx.fill(ellipse(point.x, point.y, 1.3, 1.8), with: .color(p.ink)) }
        }

        // Домик
        shadow([Shapes.roof, Shapes.houseBody], p.houseShadow)
        fill(Shapes.chimney, p.wall)
        fill(Shapes.wall, p.wall)
        fill(Shapes.roof, p.roof)
        fill(ellipse(88, 42, 4, 4), p.wall)
        fill(Shapes.door, p.door)
        outline(Shapes.ground)

        switch pose {
        case .sleep:
            fill(Shapes.sleepEarLeft, p.cat)
            fill(Shapes.sleepEarRight, p.cat)
            fill(ellipse(88, 86, 9, 6.3), p.cat)
            outline(Shapes.sleepEyes)
            ctx.draw(zText("z", size: 8, p.ink), at: CGPoint(x: 103, y: 20))
            ctx.draw(zText("z", size: 11, p.ink), at: CGPoint(x: 111, y: 10))
        case .peek:
            fill(Shapes.peekEarLeft, p.cat)
            fill(Shapes.peekEarRight, p.cat)
            fill(ellipse(79, 79, 10, 8.5), p.cat)
            eyes([CGPoint(x: 75.5, y: 78.5), CGPoint(x: 82.5, y: 78.5)])
            fill(Shapes.peekNose, p.nose)
            outline(Shapes.peekWhiskers)
            fill(Shapes.peekPaw, p.cat)
        case .exit:
            fill(ellipse(86, 85, 12, 7), p.cat)
            fill(Shapes.exitEarLeft, p.cat)
            fill(Shapes.exitEarRight, p.cat)
            fill(ellipse(68.5, 77, 9.5, 8), p.cat)
            eyes([CGPoint(x: 65, y: 76.5), CGPoint(x: 72, y: 76.5)])
            fill(Shapes.exitNose, p.nose)
            fill(ellipse(63, 91, 3.2, 2), p.cat)
            fill(ellipse(71, 91.3, 3.2, 2), p.cat)
        case .back:
            fill(Shapes.backEarLeft, p.cat)
            fill(Shapes.backEarRight, p.cat)
            fill(ellipse(88, 74, 6.5, 6.5), p.cat)
            fill(Shapes.backBody, p.cat)
            outline(Shapes.backTail, width: 5 + 2 * line)
            outline(Shapes.backTail, p.cat, width: 5)
        case .sit, .purr, .happy:
            shadow([Shapes.sitBody, ellipse(34, 50, 13, 11), Shapes.sitEarLeft, Shapes.sitEarRight], p.catShadow)
            // Хвост качается от основания у тела
            let tail = Shapes.sitTail.applying(rotation(motion.tailAngle, around: CGPoint(x: 45, y: 89)))
            outline(tail, width: 5 + 2 * line)
            outline(tail, p.cat, width: 5)
            fill(Shapes.sitBody, p.cat)
            fill(Shapes.sitBelly, p.belly, stroke: false)
            fill(Shapes.sitPawLeft, p.cat)
            fill(Shapes.sitPawRight, p.cat)
            fill(Shapes.sitEarLeft, p.cat)
            fill(Shapes.sitEarRight, p.cat)
            fill(ellipse(34, 50, 13, 11), p.cat)
            fill(Shapes.sitInnerEars, p.ear, stroke: false)
            outline(Shapes.sitStripes)
            if pose == .purr || pose == .happy {
                outline(Shapes.sitEyesSquint)
            } else if motion.eyesClosed {
                outline(Shapes.sitEyesClosed)
            } else {
                for x in [29.0, 39.0] {
                    ctx.fill(ellipse(x, 50, 1.7, 2.3), with: .color(p.ink))
                    ctx.fill(ellipse(x + 0.6, 49.2, 0.6, 0.6), with: .color(p.glint))
                }
            }
            fill(Shapes.sitNose, p.nose)
            outline(Shapes.sitMouth)
            outline(Shapes.sitWhiskers)
            if pose == .purr || pose == .happy {
                ctx.fill(ellipse(25.5, 55.5, 2.4, 2.4), with: .color(p.blush.opacity(0.75)))
                ctx.fill(ellipse(42.5, 55.5, 2.4, 2.4), with: .color(p.blush.opacity(0.75)))
            }
            if pose == .purr {
                fill(Shapes.heart, p.heart)
                ctx.draw(zText(String(localized: "мрр"), size: 10, p.ink), at: CGPoint(x: 4, y: 32), anchor: .bottomLeading)
            }
            if pose == .happy {
                for (x, y, s) in [(11.0, 31.0, 1.0), (55, 27, 0.8), (7, 66, 0.7), (59, 45, 0.6)] {
                    fill(Shapes.sparkle.applying(CGAffineTransform(scaleX: s, y: s).concatenating(.init(translationX: x, y: y))), p.star)
                }
            }
        }

    }

    private static func style(_ width: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
    }

    private static func zText(_ text: String, size: CGFloat, _ color: Color) -> Text {
        Text(text).font(.custom("Newsreader", size: size).italic()).foregroundColor(color)
    }

    static func ellipse(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2))
    }

    private static func rotation(_ degrees: Double, around point: CGPoint) -> CGAffineTransform {
        CGAffineTransform(translationX: point.x, y: point.y)
            .rotated(by: degrees * .pi / 180)
            .translatedBy(x: -point.x, y: -point.y)
    }

    /// Контуры из холста (абсолютные команды M, L, C, Q, Z), разобранные один раз
    private enum Shapes {
        static let roof = svg("M60 54 L88 26 L116 54 Z")
        static let houseBody = svg("M66 52 L110 52 L110 92 L66 92 Z")
        static let chimney = svg("M99 42 L99 30 L106 30 L106 46")
        static let wall = svg("M66 50 L110 50 L110 92 L66 92 Z")
        static let ground = svg("M62 92.5 L114 92.5")
        static let door: Path = {
            var path = Path()
            path.move(to: CGPoint(x: 78, y: 92))
            path.addLine(to: CGPoint(x: 78, y: 76))
            path.addArc(center: CGPoint(x: 88, y: 76), radius: 10, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            path.addLine(to: CGPoint(x: 98, y: 92))
            path.closeSubpath()
            return path
        }()

        static let sleepEarLeft = svg("M80.5 83 L81.5 75.5 L86 80 Z")
        static let sleepEarRight = svg("M90 80 L94.5 75.5 L95.5 83 Z")
        static let sleepEyes = svg("M83.3 86 Q85 87.5 86.7 86 M89.3 86 Q91 87.5 92.7 86")

        static let peekEarLeft = svg("M70.5 76 L71.5 66.5 L78 72 Z")
        static let peekEarRight = svg("M80 72 L86.5 66.5 L87.5 76 Z")
        static let peekNose = svg("M78 82 L80 82 L79 83.2 Z")
        static let peekWhiskers = svg("M69 81 L63 80 M69 83.5 L63 85")
        static let peekPaw = svg("M70 92 C70 87.5 76 87.5 76 92")

        static let exitEarLeft = svg("M60 74 L61 64.5 L67.5 70 Z")
        static let exitEarRight = svg("M69.5 70 L76 64.5 L77 74 Z")
        static let exitNose = svg("M67.5 80 L69.5 80 L68.5 81.2 Z")

        static let backEarLeft = svg("M82 72 L83 64.5 L87 69 Z")
        static let backEarRight = svg("M89 69 L93 64.5 L94 72 Z")
        static let backBody = svg("M79.5 92 C79 82 82.5 78 88 78 C93.5 78 97 82 96.5 92 Z")
        static let backTail = svg("M84 86 C79 78 82 70 77 65")

        static let sitBody = svg("M21 92 C17 78 22 63 34 61 C46 63 51 78 47 92 Z")
        static let sitBelly = svg("M28 91.5 C27 82 29.5 72 34 71 C38.5 72 41 82 40 91.5 Z")
        static let sitTail = svg("M45 89 C57 92 61 81 56 73 C53.5 69 55.5 64.5 59.5 65.5")
        static let sitPawLeft = svg("M26 92 C26 87 32 87 32 92")
        static let sitPawRight = svg("M36 92 C36 87 42 87 42 92")
        static let sitEarLeft = svg("M22.5 46 L24 31 L33 40 Z")
        static let sitEarRight = svg("M35 40 L44 31 L45.5 46 Z")
        static let sitInnerEars = svg("M25.5 40.5 L26 35 L30 39 Z M38 39 L42 35 L42.5 40.5 Z")
        static let sitStripes = svg("M31 40.5 L31.5 44 M34 39.5 L34 43.5 M37 40.5 L36.5 44")
        static let sitEyesClosed = svg("M26.5 50.5 Q29 52.6 31.5 50.5 M36.5 50.5 Q39 52.6 41.5 50.5")
        static let sitEyesSquint = svg("M26.8 51.2 L29 48.8 L31.2 51.2 M36.8 51.2 L39 48.8 L41.2 51.2")
        static let sitNose = svg("M32.6 54 L35.4 54 L34 55.6 Z")
        static let sitMouth = svg("M34 55.6 Q33 57.6 31.2 56.8 M34 55.6 Q35 57.6 36.8 56.8")
        static let sitWhiskers = svg("M21.5 53.5 L15 52.5 M21.5 56 L15.5 57.5 M46.5 53.5 L53 52.5 M46.5 56 L52.5 57.5")
        static let heart = svg("M52 38 C45 33 45.5 27 49.5 27.3 C51 27.4 51.8 28.6 52 29.4 C52.2 28.6 53 27.4 54.5 27.3 C58.5 27 59 33 52 38 Z")
        static let sparkle = svg("M0 -5 L1.3 -1.3 L5 0 L1.3 1.3 L0 5 L-1.3 1.3 L-5 0 L-1.3 -1.3 Z")
    }

    /// Разбор пути SVG: только абсолютные M, L, C, Q, Z — других в рисунке нет
    static func svg(_ string: String) -> Path {
        var path = Path()
        var tokens: [String] = []
        var number = ""
        for char in string {
            if char.isLetter {
                if !number.isEmpty { tokens.append(number); number = "" }
                tokens.append(String(char))
            } else if char == " " || char == "," {
                if !number.isEmpty { tokens.append(number); number = "" }
            } else if char == "-" && !number.isEmpty {
                tokens.append(number)
                number = "-"
            } else {
                number.append(char)
            }
        }
        if !number.isEmpty { tokens.append(number) }

        var index = 0
        var command = "M"
        func point() -> CGPoint {
            let x = Double(tokens[index]) ?? 0, y = Double(tokens[index + 1]) ?? 0
            index += 2
            return CGPoint(x: x, y: y)
        }
        while index < tokens.count {
            if let first = tokens[index].first, first.isLetter {
                command = tokens[index]
                index += 1
                if command == "Z" { path.closeSubpath(); continue }
            }
            switch command {
            case "M": path.move(to: point()); command = "L"
            case "L": path.addLine(to: point())
            case "C":
                let c1 = point(), c2 = point(), end = point()
                path.addCurve(to: end, control1: c1, control2: c2)
            case "Q":
                let control = point(), end = point()
                path.addQuadCurve(to: end, control: control)
            default: index += 1
            }
        }
        return path
    }
}

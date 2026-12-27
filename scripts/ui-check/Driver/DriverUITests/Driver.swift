import XCTest

/// Пульт для Stream на симуляторе (scripts/ui-check): запускает приложение с выбранным оформлением и выполняет команды
/// из файла — cmd.txt → выполнить → out.txt. Его запускает run.sh, команды шлёт drive.
/// Окружение (из xcodebuild как TEST_RUNNER_…): UICHECK_DIR — папка для cmd/out, UICHECK_DESIGN — app_design (classic, sketch, glass),
/// UICHECK_ARGS — ещё аргументы запуска через пробел (например, крупный текст), UICHECK_MUTE — библиотека mute.m: приложение без звука
final class Driver: XCTestCase {
    let env = ProcessInfo.processInfo.environment
    lazy var dir = URL(fileURLWithPath: env["UICHECK_DIR"] ?? "/tmp/stream-ui-check")
    lazy var app = XCUIApplication(bundleIdentifier: "com.personalteam.stream")

    func testDrive() throws {
        executionTimeAllowance = 60 * 60 * 3
        continueAfterFailure = true
        // Оформление — через аргументы запуска (UserDefaults, домен аргументов): на диске настройки не меняются.
        // Язык — тоже: шаги ищут русские подписи, а симулятор бывает на английском
        app.launchArguments = ["-app_design", env["UICHECK_DESIGN"] ?? "classic", "-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
            + (env["UICHECK_ARGS"] ?? "").split(separator: " ").map(String.init)
        if let mute = env["UICHECK_MUTE"] { app.launchEnvironment["DYLD_INSERT_LIBRARIES"] = mute }
        app.launch()
        let fm = FileManager.default
        let cmdURL = dir.appendingPathComponent("cmd.txt")
        let outURL = dir.appendingPathComponent("out.txt")
        try? "ready".write(to: dir.appendingPathComponent("ready.txt"), atomically: true, encoding: .utf8)
        while true {
            guard let text = try? String(contentsOf: cmdURL, encoding: .utf8), text.hasSuffix("\n") else { usleep(200_000); continue }
            try? fm.removeItem(at: cmdURL)
            var log = ""
            for raw in text.split(separator: "\n") {
                let line = String(raw).trimmingCharacters(in: .whitespaces)
                if line.isEmpty { continue }
                if line == "quit" { try? "bye\n".write(to: outURL, atomically: true, encoding: .utf8); return }
                log += "> \(line)\n" + run(line) + "\n"
            }
            try? log.write(to: outURL, atomically: true, encoding: .utf8)
        }
    }

    // MARK: Дерево экрана

    struct Node {
        let type: XCUIElement.ElementType
        let label: String
        let ident: String
        let value: String
        let frame: CGRect
        let depth: Int
    }

    /// Снимок дерева: ошибки снимка ловятся, тест не падает, если элемент пропал между поиском и нажатием
    func nodes() -> [Node] {
        guard let root = try? app.snapshot() else { return [] }
        var out: [Node] = []
        func walk(_ s: XCUIElementSnapshot, _ d: Int) {
            out.append(Node(type: s.elementType, label: s.label, ident: s.identifier, value: (s.value as? String) ?? "", frame: s.frame, depth: d))
            for c in s.children { walk(c, d + 1) }
        }
        walk(root, 0)
        return out
    }

    /// Элемент по подписи или идентификатору: сначала точное совпадение (кнопки важнее), потом подпись содержит текст
    func find(_ label: String) -> Node? {
        let all = nodes().filter { $0.frame.width > 0 && $0.frame.height > 0 }
        let exact = all.filter { $0.label == label || $0.ident == label }
        if let b = exact.last(where: { $0.type == .button }) ?? exact.last { return b }
        let part = all.filter { $0.label.contains(label) }
        return part.last(where: { $0.type == .button }) ?? part.last
    }

    /// Типы, которые считаем управлением: их набор на экране сравнивается между оформлениями
    static let controlTypes: [XCUIElement.ElementType: String] = [
        .button: "button", .radioButton: "radio", .checkBox: "checkbox", .popUpButton: "popup", .menuButton: "menubutton",
        .toolbarButton: "toolbarbutton", .slider: "slider", .segmentedControl: "segmented", .picker: "picker", .switch: "switch",
        .toggle: "toggle", .searchField: "search", .textField: "textfield", .secureTextField: "securefield", .menuItem: "menuitem",
        .cell: "cell", .stepper: "stepper", .tab: "tab", .link: "link"
    ]

    /// Управление на экране: «тип<TAB>подпись», без повторов, по алфавиту. Ссылки (слова книги в «Контексте») — только числом.
    /// Без подписи и без идентификатора — пропускаем: это обёртки (кнопка вокруг кнопки, ячейка системного меню),
    /// по ним не понять, что за функция, а у разных оформлений их число разное
    func controls() -> String {
        var lines = Set<String>()
        var links = 0
        for n in nodes() where n.frame.width > 0 && n.frame.height > 0 {
            guard let name = Self.controlTypes[n.type] else { continue }
            if n.type == .link { links += 1; continue }
            if n.label.isEmpty && n.ident.isEmpty { continue }
            let title = n.label.isEmpty ? "id=\(n.ident)" : n.label
            lines.insert("\(name)\t\(title)")
        }
        if links > 0 { lines.insert("link\t×\(links)") }
        return lines.sorted().joined(separator: "\n") + "\n"
    }

    func tree() -> String {
        nodes().filter { !$0.label.isEmpty || !$0.ident.isEmpty }.map { n in
            let type = Self.controlTypes[n.type] ?? "\(n.type.rawValue)"
            return "\(String(repeating: " ", count: min(n.depth, 12)))\(type) [\(Int(n.frame.minX)),\(Int(n.frame.minY)) \(Int(n.frame.width))x\(Int(n.frame.height))] '\(n.label)' id=\(n.ident) v=\(n.value)"
        }.joined(separator: "\n")
    }

    // MARK: Команды

    func point(_ x: Double, _ y: Double) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    func write(_ text: String, to path: String) -> String {
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try text.write(to: url, atomically: true, encoding: .utf8); return "saved \(url.lastPathComponent)" } catch { return "ERR \(error)" }
    }

    func run(_ line: String) -> String {
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        let cmd = parts[0], arg = parts.count > 1 ? parts[1] : ""
        let nums = arg.split(separator: " ").compactMap { Double($0) }
        switch cmd {
        case "tap":
            guard let n = find(arg) else { return "NOT FOUND: \(arg)" }
            point(n.frame.midX, n.frame.midY).tap()
            return "ok \(n.frame)"
        case "tapxy": point(nums[0], nums[1]).tap(); return "ok"
        case "press": point(nums[0], nums[1]).press(forDuration: nums.count > 2 ? nums[2] : 1.0); return "ok"
        case "drag":
            point(nums[0], nums[1]).press(forDuration: nums.count > 4 ? nums[4] : 0.1, thenDragTo: point(nums[2], nums[3]))
            return "ok"
        case "wait": usleep(UInt32((nums.first ?? 1) * 1_000_000)); return "ok"
        // shot <путь без .png> — скриншот; screen <путь> — скриншот и список управления (<путь>.controls.txt)
        case "shot", "screen":
            let url = URL(fileURLWithPath: arg + ".png")
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            do { try XCUIScreen.main.screenshot().pngRepresentation.write(to: url) } catch { return "ERR \(error)" }
            guard cmd == "screen" else { return "saved \(url.lastPathComponent)" }
            return write(controls(), to: arg + ".controls.txt")
        case "tree": return write(tree(), to: dir.appendingPathComponent("tree.txt").path)
        case "type": app.typeText(arg); return "ok"
        // turn side — на бок, turn up — обратно
        case "turn": XCUIDevice.shared.orientation = arg == "side" ? .landscapeLeft : .portrait; return "ok"
        default: return "unknown command: \(cmd)"
        }
    }
}

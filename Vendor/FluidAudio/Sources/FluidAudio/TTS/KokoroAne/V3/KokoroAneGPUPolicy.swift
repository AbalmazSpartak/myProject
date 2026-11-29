import Foundation

/// LexiStream: видеоядро для Kokoro. При заблокированном экране iOS не даёт приложению видеоядро
/// («Error in building plan») — тогда фраза идёт путём без него: нейроядро + процессор
/// (Noise — Core ML на процессоре, Tail — KokoroAneV3NativeTail). LexiStream не загружает модели видеоядра вовсе
/// (loadsGPUModels = false): на iPhone 12 так даже быстрее. isAllowed — для случая, когда они загружены.
public enum KokoroAneGPUPolicy {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var allowed = true
    nonisolated(unsafe) private static var path = ""
    nonisolated(unsafe) private static var loadsGPU = true

    public static var isAllowed: Bool {
        get { lock.withLock { allowed } }
        set { lock.withLock { allowed = newValue } }
    }

    /// Загружать ли модели для видеоядра (быстрый вокодер SourceGenerator с декодерами, Noise и Tail на видеоядре).
    /// false — только путь без видеоядра: меньше памяти и быстрее загрузка. Читается при загрузке модели
    public static var loadsGPUModels: Bool {
        get { lock.withLock { loadsGPU } }
        set { lock.withLock { loadsGPU = newValue } }
    }

    /// Каким путём шла последняя фраза: «видеоядро, быстрый вокодер», «видеоядро», «без видеоядра»,
    /// «без видеоядра (повтор после ошибки видеоядра)» — для журнала замеров
    public static var lastPath: String {
        get { lock.withLock { path } }
        set { lock.withLock { path = newValue } }
    }
}

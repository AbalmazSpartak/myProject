#if TTS
import Foundation

/// LexiStream: каким путём шла последняя фраза Kokoro v3 — для журнала замеров приложения.
/// Без видеоядра Kokoro считается штатной настройкой FluidAudio: KokoroAneManager(…, computeUnits: .aneTailCpu)
/// (Noise и Tail на процессоре, быстрый вокодер выключен); тогда Tail считает KokoroAneV3NativeTail, а вся фраза —
/// на потоке с большим стеком (KokoroAneV3Pipeline). Так Kokoro читает и при заблокированном экране:
/// видеоядро iOS приложению в это время не даёт («Error in building plan»).
public enum KokoroAneGPUPolicy {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var path = ""

    /// «без видеоядра», «без видеоядра, Tail Core ML», «видеоядро», «видеоядро, быстрый вокодер»
    public static var lastPath: String {
        get { lock.withLock { path } }
        set { lock.withLock { path = newValue } }
    }

    nonisolated(unsafe) private static var skipsSmall = true

    /// LexiStream: короткие фразы (до 32 звуков) — через корзину Albert на 64, а не на 32. На iPhone 12 KokoroAlbert_32
    /// считает ~53 мс против 3 мс у KokoroAlbert_64 (Albert целиком — 11 мс), кусок многоголосой записи на 20% быстрее
    /// (замер 2026-12-13); от эталона (Albert целиком, без дополнения) звук 32 и 64 отличается одинаково мало, длительности
    /// звуков те же. Дополнение обрезается до длины фразы, как и раньше. false — как в оригинале (для сравнения)
    public static var skipsSmallAlbertBucket: Bool {
        get { lock.withLock { skipsSmall } }
        set { lock.withLock { skipsSmall = newValue } }
    }

    nonisolated(unsafe) private static var nativeTail = true
    nonisolated(unsafe) private static var largeStack = true

    /// LexiStream: Tail на vDSP (KokoroAneV3NativeTail); false — Core ML, как в оригинале (для сравнения)
    public static var usesNativeTail: Bool {
        get { lock.withLock { nativeTail } }
        set { lock.withLock { nativeTail = newValue } }
    }

    /// LexiStream: проходы — на потоке со стеком 128 МБ; false — на потоках Swift Concurrency, как в оригинале (для сравнения)
    public static var usesLargeStack: Bool {
        get { lock.withLock { largeStack } }
        set { lock.withLock { largeStack = newValue } }
    }
}
#endif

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
}
#endif

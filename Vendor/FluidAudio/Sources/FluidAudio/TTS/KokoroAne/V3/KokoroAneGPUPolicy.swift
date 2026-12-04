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
}
#endif

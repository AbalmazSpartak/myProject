import Foundation

/// Журнал на телефоне для замеров в отладочной сборке: Application Support/debug.log (забирается с телефона через devicectl).
/// В выпускной сборке ничего не пишет
nonisolated enum DeviceLog {
    static func write(_ text: String) {
        #if DEBUG
        let url = URL.applicationSupportDirectory.appending(path: "debug.log")
        let line = "\(Date().formatted(.iso8601.time(includingFractionalSeconds: true))) \(text)\n"
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
        #endif
    }
}

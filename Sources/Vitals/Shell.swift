import Foundation

enum Shell {
    struct Result: Sendable {
        let status: Int32
        let output: String
        var succeeded: Bool { status == 0 }
    }

    static func run(_ path: String, _ arguments: [String], qos: QualityOfService = .utility) -> String {
        execute(path, arguments, qos: qos).output
    }

    static func execute(_ path: String, _ arguments: [String], qos: QualityOfService = .utility,
                        timeout: TimeInterval? = nil) -> Result {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        // Números em C, senão o ps usa vírgula decimal; texto em UTF-8, senão du e lsof corrompem acentos.
        process.environment = [
            "LANG": "C", "LC_CTYPE": "UTF-8", "HOME": NSHomeDirectory(), "HOMEBREW_NO_AUTO_UPDATE": "1",
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = qos
        guard (try? process.run()) != nil else { return Result(status: -1, output: "") }
        if let timeout {
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
            }
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }

    /// Apps abertos pelo Finder não herdam o PATH do terminal.
    static func tool(_ name: String) -> String? {
        ["/opt/homebrew/bin/", "/usr/local/bin/", NSHomeDirectory() + "/.orbstack/bin/", NSHomeDirectory() + "/Library/pnpm/"]
            .map { $0 + name }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

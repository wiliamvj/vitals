import Foundation

/// Snapshots locais do Time Machine guardam o que foi apagado por até 24 h: apagar 10 GB pode não liberar nada na hora.
enum Snapshots {
    static func count() -> Int {
        Shell.execute("/usr/bin/tmutil", ["listlocalsnapshots", "/"], timeout: 20).output
            .split(separator: "\n").filter { $0.contains("com.apple.TimeMachine") }.count
    }

    /// Pede a senha de administrador. Falso se o usuário cancelar ou o comando falhar.
    static func release() -> Bool {
        let script = #"do shell script "/usr/bin/tmutil deletelocalsnapshots /" with administrator privileges"#
        return Shell.execute("/usr/bin/osascript", ["-e", script], timeout: 300).succeeded
    }

    /// Espaço livre sem contar o que o macOS pode liberar depois (snapshots e caches dele).
    static func realFree() -> Int64 {
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return Int64(values?.volumeAvailableCapacity ?? 0)
    }
}

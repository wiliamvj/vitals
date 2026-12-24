import Darwin
import Foundation
import IOKit

struct MemoryUsage {
    var used: UInt64 = 0
    var total: UInt64 = ProcessInfo.processInfo.physicalMemory
    var swap: UInt64 = 0
    var fraction: Double { total == 0 ? 0 : min(1, Double(used) / Double(total)) }
}

struct DiskUsage {
    var free: Int64 = 0
    var total: Int64 = 0
    var used: Int64 { max(0, total - free) }
    var fraction: Double { total == 0 ? 0 : min(1, Double(used) / Double(total)) }
}

struct DiskCounters {
    var read: UInt64 = 0
    var written: UInt64 = 0
}

enum SystemMetrics {
    private static let host = mach_host_self()

    static func cpuTicks() -> (busy: UInt32, idle: UInt32)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks
        return (t.0 &+ t.1 &+ t.3, t.2)
    }

    static func memory() -> MemoryUsage {
        var usage = MemoryUsage()
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            // Mesma conta do Monitor de Atividade: apps + residente + comprimida, sem o cache de arquivos.
            let internalPages = UInt64(info.internal_page_count)
            let app = internalPages - min(internalPages, UInt64(info.purgeable_count))
            let pages = app + UInt64(info.wire_count) + UInt64(info.compressor_page_count)
            usage.used = pages * UInt64(getpagesize())
        }
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 { usage.swap = swap.xsu_used }
        return usage
    }

    static func disk() -> DiskUsage? {
        // "Important usage" inclui o espaço que o macOS libera sozinho, igual ao Finder.
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity,
              let free = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return DiskUsage(free: free, total: Int64(total))
    }

    static func diskCounters() -> DiskCounters {
        var counters = DiskCounters()
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS
        else { return counters }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            let property = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)
            guard let stats = property?.takeRetainedValue() as? [String: Any] else { continue }
            counters.read += (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            counters.written += (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
        return counters
    }

    static func loadAverage() -> Double {
        var load = [0.0]
        return getloadavg(&load, 1) == 1 ? load[0] : 0
    }

    static let coreSummary: String = {
        let total = sysctlInt("hw.physicalcpu")
        let performance = sysctlInt("hw.perflevel0.physicalcpu")
        let efficiency = sysctlInt("hw.perflevel1.physicalcpu")
        guard performance > 0, efficiency > 0 else { return String(localized: "\(total) núcleos") }
        return String(localized: "\(total) núcleos (\(performance) + \(efficiency))")
    }()

    private static func sysctlInt(_ name: String) -> Int {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : 0
    }
}

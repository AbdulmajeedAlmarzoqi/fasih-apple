import Foundation
#if os(iOS)
import os
#endif

/// This process's memory as the system counts it against an extension's limit (the physical
/// footprint), for the log: the speech extension on iOS may use about 375 MB before it is ended
/// (`per-process-limit` in a jetsam report).
public enum ProcessMemory {
    static func vmInfo() -> task_vm_info_data_t? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? info : nil
    }

    public static var footprintMB: Int {
        vmInfo().map { Int($0.phys_footprint / 1_048_576) } ?? -1
    }

    /// The footprint now, its peak over the process's life, and (on iOS) how much more it may use
    /// before the system ends it (`os_proc_available_memory`), in MB.
    public static var summary: String {
        guard let info = vmInfo() else { return "memory unknown" }
        let mb = { (b: Int64) in b / 1_048_576 }
        var s = "footprint \(mb(Int64(info.phys_footprint))) MB, peak \(mb(max(0, info.ledger_phys_footprint_peak))) MB"
        #if os(iOS)
        s += ", available \(os_proc_available_memory() / 1_048_576) MB"
        #endif
        return s
    }
}

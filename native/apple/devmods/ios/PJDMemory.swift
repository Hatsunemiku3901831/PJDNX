import Darwin
import os

func pjdLogMemory(_ event: String) {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
    withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            _ = task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    let available = os_proc_available_memory() >> 20
    let footprint = info.phys_footprint >> 20
    let peak = (info.ledger_phys_footprint_peak + (1 << 20) - 1) >> 20
    fputs("PJDIOS: \(event) footprint \(footprint) MiB available \(available) MiB peak \(peak) MiB\n", stderr)
}

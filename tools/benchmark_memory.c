// Diagnostic-only, current-process memory. No other process is inspected.
#include <mach/mach.h>
#include <mach/task_info.h>
#include <stdint.h>
#include <sys/resource.h>

int inkora_benchmark_memory(uint64_t *resident, uint64_t *footprint, uint64_t *peak) {
    task_vm_info_data_t info = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    struct rusage usage = {0};
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS ||
        count < TASK_VM_INFO_REV1_COUNT || getrusage(RUSAGE_SELF, &usage) != 0) return 0;
    *resident = info.resident_size;
    *footprint = info.phys_footprint;
    *peak = (uint64_t)usage.ru_maxrss; // Darwin reports bytes, not Linux KiB.
    return 1;
}

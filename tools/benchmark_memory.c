// Diagnostic-only, current-process memory. No other process is inspected.
#include "benchmark_memory.h"
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <mach/task_info.h>
#include <mach/vm_statistics.h>
#include <string.h>
#include <sys/resource.h>

int inkora_benchmark_memory(InkoraMemoryCounters *result) {
    task_vm_info_data_t info = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    struct rusage usage = {0};
    if (!result) return 0;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS ||
        count < TASK_VM_INFO_REV1_COUNT || getrusage(RUSAGE_SELF, &usage) != 0) return 0;
    *result = (InkoraMemoryCounters){
        .resident_bytes = info.resident_size,
        .physical_footprint_bytes = info.phys_footprint,
        .lifetime_peak_resident_bytes = (uint64_t)usage.ru_maxrss, // Darwin bytes.
        .virtual_bytes = info.virtual_size,
        .internal_bytes = info.internal,
        .external_bytes = info.external,
        .reusable_bytes = info.reusable,
        .compressed_bytes = info.compressed,
        .device_bytes = info.device,
        .purgeable_volatile_resident_bytes = info.purgeable_volatile_resident,
    };
    return 1;
}

static void add_region(InkoraRegionUsage *usage, mach_vm_size_t size,
                       const vm_region_submap_info_data_64_t *info, uint64_t page_size) {
    usage->regions++;
    usage->virtual_bytes += size;
    usage->resident_page_bytes += (uint64_t)info->pages_resident * page_size;
    usage->dirty_page_bytes += (uint64_t)info->pages_dirtied * page_size;
    usage->swapped_page_bytes += (uint64_t)info->pages_swapped_out * page_size;
    usage->reusable_page_bytes += (uint64_t)info->pages_reusable * page_size;
}

int inkora_benchmark_regions(InkoraMemoryRegions *result) {
    if (!result) return 0;
    memset(result, 0, sizeof(*result));
    // vm_page_size is this process's page size. No task flags are changed.
    result->page_size = vm_page_size;
    if (!result->page_size) return 0;
    mach_vm_address_t address = 0;
    natural_t depth = 0;
    // Bound traversal even if native mappings change continuously. Every failure
    // rejects the snapshot; partial totals must never look like a completed walk.
    while (result->traversal_calls < 65536) {
        mach_vm_size_t size = 0;
        const mach_vm_address_t requested = address;
        vm_region_submap_info_data_64_t info = {0};
        mach_msg_type_number_t count = VM_REGION_SUBMAP_INFO_COUNT_64;
        kern_return_t status = mach_vm_region_recurse(mach_task_self(), &address, &size,
            &depth, (vm_region_recurse_info_t)&info, &count);
        result->traversal_calls++;
        if (status == KERN_INVALID_ADDRESS) return result->totals.regions != 0;
        if (status != KERN_SUCCESS || count < VM_REGION_SUBMAP_INFO_V1_COUNT_64 ||
            size == 0 || address < requested || size > UINT64_MAX - address) return 0;
        if (info.is_submap) {
            if (depth >= 64) return 0;
            depth++;
            result->submaps_entered++;
            continue;
        }
        unsigned int tag = info.user_tag < 256 ? info.user_tag : 256;
        add_region(&result->totals, size, &info, result->page_size);
        add_region(&result->by_tag[tag], size, &info, result->page_size);
        if (info.external_pager) add_region(&result->external_pager, size, &info, result->page_size);
        address += size;
    }
    return 0;
}

const char *inkora_benchmark_tag_name(unsigned int tag) {
#define TAG(name) case VM_MEMORY_##name: return #name
    switch (tag) {
        case 0: return "UNTAGGED";
        TAG(MALLOC); TAG(MALLOC_SMALL); TAG(MALLOC_LARGE); TAG(MALLOC_HUGE);
        TAG(REALLOC); TAG(MALLOC_TINY); TAG(MALLOC_LARGE_REUSABLE);
        TAG(MALLOC_LARGE_REUSED); TAG(MALLOC_NANO); TAG(MALLOC_MEDIUM);
        TAG(MALLOC_PROB_GUARD); TAG(ANALYSIS_TOOL); TAG(MACH_MSG); TAG(IOKIT);
        TAG(STACK); TAG(GUARD); TAG(SHARED_PMAP); TAG(DYLIB); TAG(OBJC_DISPATCHERS);
        TAG(UNSHARED_PMAP); TAG(APPKIT); TAG(FOUNDATION); TAG(COREGRAPHICS);
        TAG(CORESERVICES); TAG(COREDATA); TAG(ATS); TAG(LAYERKIT); TAG(CGIMAGE);
        TAG(TCMALLOC); TAG(COREGRAPHICS_DATA); TAG(COREGRAPHICS_SHARED);
        TAG(COREGRAPHICS_FRAMEBUFFERS); TAG(COREGRAPHICS_BACKINGSTORES);
        TAG(COREGRAPHICS_XALLOC); TAG(DYLD); TAG(DYLD_MALLOC); TAG(SQLITE);
        TAG(GLSL); TAG(OPENCL); TAG(COREIMAGE); TAG(IMAGEIO); TAG(OS_ALLOC_ONCE);
        TAG(LIBDISPATCH); TAG(ACCELERATE); TAG(COREUI); TAG(COREUIFILE);
        TAG(SWIFT_RUNTIME); TAG(SWIFT_METADATA); TAG(IOSURFACE);
        TAG(IOACCELERATOR); TAG(COLORSYNC);
        case 256: return "OUT_OF_RANGE_TAGS";
        default: return "UNCLASSIFIED";
    }
#undef TAG
}

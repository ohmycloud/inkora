#include "benchmark_memory.h"
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

// These mappings and their contents belong only to this diagnostic process.
int inkora_test_memory_regions(void) {
    const size_t size = (size_t)vm_page_size * 32;
    mach_vm_address_t address = 0;
    if (mach_vm_allocate(mach_task_self(), &address, size,
        (int)(VM_FLAGS_ANYWHERE | VM_MAKE_TAG(250u))) != KERN_SUCCESS) return 0;
    volatile unsigned char *bytes = (volatile unsigned char *)(uintptr_t)address;
    for (size_t i = 0; i < size; i += vm_page_size) bytes[i] = 0x5a;
    FILE *file = tmpfile();
    void *mapping = MAP_FAILED;
    int passed = 0;
    if (!file || ftruncate(fileno(file), (off_t)size) != 0) goto cleanup;
    mapping = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fileno(file), 0);
    if (mapping == MAP_FAILED) goto cleanup;
    volatile unsigned char *external = mapping;
    for (size_t i = 0; i < size; i += vm_page_size) external[i] = 0x6b;
    // Check the known file mapping directly, so shared-cache totals cannot make
    // this fixture pass if the file-backed part of the census is broken.
    mach_vm_address_t mapped_address = (mach_vm_address_t)(uintptr_t)mapping;
    mach_vm_size_t mapped_size = 0;
    natural_t depth = 64;
    vm_region_submap_info_data_64_t mapped_info = {0};
    mach_msg_type_number_t count = VM_REGION_SUBMAP_INFO_COUNT_64;
    if (mach_vm_region_recurse(mach_task_self(), &mapped_address, &mapped_size,
        &depth, (vm_region_recurse_info_t)&mapped_info, &count) != KERN_SUCCESS ||
        mapped_info.is_submap || !mapped_info.external_pager ||
        mapped_size < size || (uint64_t)mapped_info.pages_resident * vm_page_size < size) goto cleanup;
    InkoraMemoryCounters counters = {0};
    InkoraMemoryRegions regions = {0};
    if (!inkora_benchmark_memory(&counters) || !inkora_benchmark_regions(&regions)) goto cleanup;
    const InkoraRegionUsage *tagged = &regions.by_tag[250];
    if (regions.page_size != vm_page_size || !counters.resident_bytes ||
        !counters.physical_footprint_bytes || !regions.submaps_entered ||
        !tagged->regions || tagged->virtual_bytes < size ||
        tagged->resident_page_bytes < size || tagged->dirty_page_bytes < size ||
        regions.external_pager.virtual_bytes < size ||
        regions.external_pager.resident_page_bytes < size) goto cleanup;
    InkoraRegionUsage sum = {0};
    for (unsigned int tag = 0; tag < INKORA_MEMORY_TAG_BUCKETS; tag++) {
        const InkoraRegionUsage *item = &regions.by_tag[tag];
        sum.regions += item->regions;
        sum.virtual_bytes += item->virtual_bytes;
        sum.resident_page_bytes += item->resident_page_bytes;
        sum.dirty_page_bytes += item->dirty_page_bytes;
        sum.swapped_page_bytes += item->swapped_page_bytes;
        sum.reusable_page_bytes += item->reusable_page_bytes;
    }
    if (memcmp(&sum, &regions.totals, sizeof(sum)) != 0 ||
        regions.traversal_calls != regions.totals.regions + regions.submaps_entered + 1) goto cleanup;
    passed = 1;
cleanup:
    if (mapping != MAP_FAILED) munmap(mapping, size);
    if (file) fclose(file);
    if (mach_vm_deallocate(mach_task_self(), address, size) != KERN_SUCCESS) passed = 0;
    return passed;
}

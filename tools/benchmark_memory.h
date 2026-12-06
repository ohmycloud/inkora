#ifndef INKORA_BENCHMARK_MEMORY_H
#define INKORA_BENCHMARK_MEMORY_H

#include <stdint.h>

// Diagnostic-only ABI. All storage belongs to the caller; no allocation or PID API.
typedef struct {
    uint64_t resident_bytes;
    uint64_t physical_footprint_bytes;
    uint64_t lifetime_peak_resident_bytes;
    uint64_t virtual_bytes;
    uint64_t internal_bytes;
    uint64_t external_bytes;
    uint64_t reusable_bytes;
    uint64_t compressed_bytes;
    uint64_t device_bytes;
    uint64_t purgeable_volatile_resident_bytes;
} InkoraMemoryCounters;

typedef struct {
    uint64_t regions;
    uint64_t virtual_bytes;
    uint64_t resident_page_bytes;
    uint64_t dirty_page_bytes;
    uint64_t swapped_page_bytes;
    uint64_t reusable_page_bytes;
} InkoraRegionUsage;

// VM tags occupy eight bits. The final bucket preserves any extended/future tags.
#define INKORA_MEMORY_TAG_BUCKETS 257
typedef struct {
    uint64_t page_size;
    uint64_t traversal_calls;
    uint64_t submaps_entered;
    InkoraRegionUsage totals;
    InkoraRegionUsage external_pager;
    InkoraRegionUsage by_tag[INKORA_MEMORY_TAG_BUCKETS];
} InkoraMemoryRegions;

int inkora_benchmark_memory(InkoraMemoryCounters *result);
int inkora_benchmark_regions(InkoraMemoryRegions *result);
const char *inkora_benchmark_tag_name(unsigned int tag);

#endif

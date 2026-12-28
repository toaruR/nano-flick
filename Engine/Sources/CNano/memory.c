// SPDX-License-Identifier: MIT
#include "nano.h"
#ifdef __APPLE__
#include <TargetConditionals.h>
#include <mach/mach.h>
#if TARGET_OS_IPHONE
#include <os/proc.h>
#endif

NanoMemory nano_memory(void) {
    NanoMemory memory = {0, 0, 0};
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) == KERN_SUCCESS) {
        memory.now = info.phys_footprint;
        memory.peak = (uint64_t)info.ledger_phys_footprint_peak;
    }
#if TARGET_OS_IPHONE
    memory.left = os_proc_available_memory();
#endif
    return memory;
}
#else
NanoMemory nano_memory(void) { return (NanoMemory){0, 0, 0}; }
#endif

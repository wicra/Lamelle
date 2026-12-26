// What the iPhone has its own way to do, see workers.hpp.
#include "workers.hpp"

#include <TargetConditionals.h>
#include <mach/mach.h>
#include <malloc/malloc.h>
#include <os/proc.h>
#include <pthread/qos.h>
#include <sys/sysctl.h>

#include <tbb/scalable_allocator.h>

namespace sc {
// Right after the interface. Anything lower would only run on the slow cores.
void give_way() { pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0); }

void come_first() { pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0); }

Humble::Humble() : m_before(int(qos_class_self()))
{
    if (m_before > int(QOS_CLASS_USER_INITIATED)) give_way();
}

Humble::~Humble()
{
    if (m_before > int(QOS_CLASS_USER_INITIATED)) pthread_set_qos_class_self_np(qos_class_t(m_before), 0);
}

Memory memory_now()
{
    constexpr uint64_t MB = 1024 * 1024;

    uint64_t total = 0;
    size_t   size  = sizeof(total);
    sysctlbyname("hw.memsize", &total, &size, nullptr, 0);

    task_vm_info_data_t    mine{};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    task_info(mach_task_self(), TASK_VM_INFO, reinterpret_cast<task_info_t>(&mine), &count);

#if TARGET_OS_SIMULATOR
    const uint64_t left = total / 2; // nothing stops an app there
#else
    const uint64_t left = os_proc_available_memory();
#endif
    return {size_t(mine.phys_footprint / MB), size_t(left / MB), size_t(total / MB)};
}

void return_memory()
{
    scalable_allocation_command(TBBMALLOC_CLEAN_ALL_BUFFERS, nullptr);
    malloc_zone_pressure_relief(nullptr, 0);
}
} // namespace sc

// What Android and Linux have their own way to do, see workers.hpp.
#include "workers.hpp"

#include <fstream>
#include <string>

#include <malloc.h>
#include <sys/resource.h>
#include <sys/syscall.h>
#include <unistd.h>

#include <tbb/scalable_allocator.h>

namespace sc {
namespace {
constexpr int BEHIND = 10;

id_t me() { return id_t(syscall(SYS_gettid)); }
} // namespace

void give_way() { setpriority(PRIO_PROCESS, me(), BEHIND); }

void come_first()
{
#ifdef __ANDROID__
    setpriority(PRIO_PROCESS, me(), -4); // that of what is on the screen
#endif
}

Humble::Humble()
{
#ifdef __ANDROID__ // elsewhere, one may not be allowed to come back
    m_before = getpriority(PRIO_PROCESS, me());
    if (m_before < BEHIND) give_way();
#endif
}

Humble::~Humble()
{
#ifdef __ANDROID__
    if (m_before < BEHIND) setpriority(PRIO_PROCESS, me(), m_before);
#endif
}

Memory memory_now()
{
    auto read = [](const char *file, const std::string &field) {
        std::ifstream from(file);
        for (std::string word; from >> word;)
            if (word == field) {
                size_t kilobytes = 0;
                from >> kilobytes;
                return kilobytes / 1024;
            }
        return size_t(0);
    };
    return {read("/proc/self/status", "VmRSS:"), read("/proc/meminfo", "MemAvailable:"), read("/proc/meminfo", "MemTotal:")};
}

void return_memory()
{
    scalable_allocation_command(TBBMALLOC_CLEAN_ALL_BUFFERS, nullptr);
#ifdef __ANDROID__
    mallopt(M_PURGE, 0);
#else
    malloc_trim(0);
#endif
}
} // namespace sc

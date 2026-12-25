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

Keeper::~Keeper()
{
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_quit = true;
    }
    m_changed.notify_all();
    m_thread.join();
}

void Keeper::keep(std::function<bool()> job)
{
    {
        std::lock_guard<std::mutex> lock(m_mutex);
        std::swap(m_next, job);
    }
    m_changed.notify_all();
}

bool Keeper::wait()
{
    std::unique_lock<std::mutex> lock(m_mutex);
    m_changed.wait(lock, [this] { return !m_busy && !m_next; });
    return m_well;
}

void Keeper::run()
{
    give_way();
    std::unique_lock<std::mutex> lock(m_mutex);
    while (true) {
        m_changed.wait(lock, [this] { return m_quit || m_next; });
        if (!m_next) return;
        std::function<bool()> job = std::exchange(m_next, nullptr);
        m_busy                    = true;
        lock.unlock();
        bool well = false;
        try {
            well = job();
        } catch (const std::exception &) {}
        job = nullptr; // large
        return_memory();
        lock.lock();
        m_busy = false;
        m_well = well;
        m_changed.notify_all();
    }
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

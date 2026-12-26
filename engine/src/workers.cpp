#include "workers.hpp"

namespace sc {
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
} // namespace sc

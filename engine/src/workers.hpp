// What the calculations may take of the phone: the interface comes first.
#pragma once
#include <algorithm>
#include <condition_variable>
#include <functional>
#include <mutex>
#include <thread>
#include <utility>

#include <tbb/task_arena.h>
#include <tbb/task_scheduler_observer.h>

namespace sc {

// After what is on the screen, for the thread that calls it.
void give_way();
// For the one that draws.
void come_first();

// The cores, except one. The threads that help give way.
class Workers
{
public:
    Workers() : m_arena(std::max(2, int(std::thread::hardware_concurrency()) - 1)), m_manners(m_arena) {}
    template<class F> auto run(F &&job) { return m_arena.execute(std::forward<F>(job)); }

private:
    struct Manners : tbb::task_scheduler_observer
    {
        explicit Manners(tbb::task_arena &arena) : tbb::task_scheduler_observer(arena) { observe(true); }
        ~Manners() override { observe(false); }
        void on_scheduler_entry(bool worker) override
        {
            if (worker) give_way();
        }
    };
    tbb::task_arena m_arena;
    Manners         m_manners;
};

// The thread that calls gives way for some time.
class Humble
{
public:
    Humble();
    ~Humble();

private:
    int m_before = 0;
};

// Writes behind what the others do, one file after the other.
class Keeper
{
public:
    Keeper() : m_thread([this] { run(); }) {}
    // Ends what it has to write.
    ~Keeper();
    // Takes the place of what is not begun yet: it is an older state of the same thing. job tells whether it went well.
    void keep(std::function<bool()> job);
    // Until all is written. Did the last one go well?
    bool wait();

private:
    void run();

    std::mutex              m_mutex;
    std::condition_variable m_changed;
    std::function<bool()>   m_next;
    bool                    m_busy = false, m_quit = false, m_well = true;
    std::thread             m_thread; // the last: it uses the others
};

// In megabytes.
struct Memory
{
    size_t used = 0, available = 0, total = 0;
    // Little is left: what can be computed again must go.
    bool tight() const { return available < std::max<size_t>(1400, total / 5) || used > total / 4; }
};
Memory memory_now();
// Gives back to the system what the allocators keep for later.
void return_memory();
} // namespace sc

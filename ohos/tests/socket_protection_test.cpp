#include "../entry/src/main/cpp/socket_protection.h"

#include <cassert>
#include <future>
#include <thread>

using namespace std::chrono_literals;

namespace {
std::promise<uint32_t> queued;
int closed = 0;

bool Enqueue(uint32_t id) {
    queued.set_value(id);
    return true;
}

int Duplicate(int fd) { return fd + 100; }
void Close(int fd) {
    assert(fd == 107);
    ++closed;
}
}  // namespace

int main() {
    SocketProtection bridge;
    assert(!bridge.Protect(7));
    bridge.SetDispatcher([](uint32_t) { return false; });
    assert(!bridge.Protect(7));
    bridge.SetDispatcher(Enqueue);
    assert(!bridge.Protect(7, 0ms));
    const auto expired = queued.get_future().get();
    {
        queued = std::promise<uint32_t>();
        auto ticket = queued.get_future();
        auto worker = std::async(std::launch::async, [&] { return bridge.Protect(7); });
        const auto id = ticket.get();
        assert(bridge.Begin(id, [](int) { return -1; }) == -1);
        assert(worker.wait_for(1s) == std::future_status::ready);
        assert(!worker.get());
        bridge.Complete(id, true, Close);
        assert(closed == 0);
    }
    for (const bool success : {true, false}) {
        queued = std::promise<uint32_t>();
        auto ticket = queued.get_future();
        auto worker = std::async(std::launch::async, [&] { return bridge.Protect(7); });
        const auto id = ticket.get();
        assert(bridge.Begin(expired, Duplicate) == -1);
        assert(bridge.Begin(id, Duplicate) == 107);
        assert(worker.wait_for(0ms) == std::future_status::timeout);
        bridge.Complete(id, success, Close);
        bridge.Complete(id, !success, Close);
        assert(worker.get() == success);
    }
    assert(closed == 2);

    queued = std::promise<uint32_t>();
    auto ticket = queued.get_future();
    auto worker = std::async(std::launch::async, [&] { return bridge.Protect(7); });
    const auto id = ticket.get();
    assert(bridge.Begin(id, Duplicate) == 107);
    bridge.SetDispatcher(nullptr);
    assert(worker.wait_for(1s) == std::future_status::ready);
    assert(!worker.get());
    assert(closed == 2);
    bridge.Complete(id, true, Close);
    assert(closed == 3);

    bridge.SetDispatcher(Enqueue);
    queued = std::promise<uint32_t>();
    ticket = queued.get_future();
    worker = std::async(std::launch::async, [&] { return bridge.Protect(7, 150ms); });
    const auto late = ticket.get();
    assert(bridge.Begin(late, Duplicate) == 107);
    assert(!worker.get());
    assert(closed == 3);
    bridge.Complete(late, true, Close);
    assert(closed == 4);

    std::array<std::thread, SocketProtection::capacity> threads;
    std::array<std::future<bool>, SocketProtection::capacity> workers;
    std::array<uint32_t, SocketProtection::capacity> tickets;
    for (size_t i = 0; i < workers.size(); ++i) {
        queued = std::promise<uint32_t>();
        ticket = queued.get_future();
        std::packaged_task<bool()> task([&] { return bridge.Protect(7, 10s); });
        workers[i] = task.get_future();
        threads[i] = std::thread(std::move(task));
        assert(ticket.wait_for(1s) == std::future_status::ready);
        tickets[i] = ticket.get();
        assert(bridge.Begin(tickets[i], Duplicate) == 107);
    }
    assert(!bridge.Protect(7, 0ms));
    bridge.SetDispatcher(nullptr);
    for (auto& waiter : workers) {
        assert(waiter.wait_for(1s) == std::future_status::ready);
        assert(!waiter.get());
    }
    for (auto& thread : threads) thread.join();
    for (const auto pending : tickets) bridge.Complete(pending, true, Close);
    assert(closed == 4 + static_cast<int>(tickets.size()));
}

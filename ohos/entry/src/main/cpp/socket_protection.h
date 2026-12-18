#pragma once

#include <array>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <mutex>

// Corduit waits on worker threads. ArkTS must remain free to resolve protect().
class SocketProtection {
public:
    static constexpr size_t capacity = 64;
    using Ticket = uint32_t;
    using Enqueue = bool (*)(Ticket);

    void SetDispatcher(Enqueue enqueue) {
        std::lock_guard lock(mutex_);
        enqueue_ = enqueue;
        for (auto& slot : slots_) {
            if (slot.state == State::Queued || slot.state == State::Running ||
                slot.state == State::Allowed) {
                slot.state = State::Denied;
                slot.ready.notify_one();
            }
        }
    }

    bool Protect(int fd, std::chrono::milliseconds timeout = std::chrono::seconds(3)) {
        std::unique_lock lock(mutex_);
        if (!enqueue_ || fd < 0) return false;
        for (size_t i = 0; i < capacity; ++i) {
            auto& slot = slots_[i];
            if (slot.state != State::Free) continue;
            // The low bits select the slot. A stale queued call must not
            // protect a later socket that happens to reuse this slot.
            sequence_ += capacity;
            if (sequence_ == 0) sequence_ = capacity;
            slot.ticket = sequence_ + static_cast<Ticket>(i);
            slot.original = fd;
            slot.state = State::Queued;
            if (enqueue_(slot.ticket)) {
                slot.ready.wait_for(lock, timeout, [&slot] {
                    return slot.state == State::Allowed || slot.state == State::Denied;
                });
            }
            const bool allowed = slot.state == State::Allowed;
            // ArkTS may still be using the duplicate. Only its completion may
            // release it, even after timeout, cancellation or a session change.
            slot.state = slot.duplicate >= 0 ? State::Abandoned : State::Free;
            return allowed;
        }
        return false;
    }

    int Begin(Ticket ticket, int (*duplicate)(int)) {
        std::lock_guard lock(mutex_);
        auto& slot = slots_[ticket % capacity];
        if (slot.ticket != ticket || slot.state != State::Queued) return -1;
        slot.duplicate = duplicate(slot.original);
        if (slot.duplicate < 0) {
            slot.state = State::Denied;
            slot.ready.notify_one();
        } else {
            slot.state = State::Running;
        }
        return slot.duplicate;
    }

    void Complete(Ticket ticket, bool allowed, void (*release)(int)) {
        std::lock_guard lock(mutex_);
        auto& slot = slots_[ticket % capacity];
        if (slot.ticket != ticket || slot.duplicate < 0) return;
        release(slot.duplicate);
        slot.duplicate = -1;
        if (slot.state == State::Abandoned) {
            slot.state = State::Free;
        } else if (slot.state == State::Running) {
            slot.state = allowed ? State::Allowed : State::Denied;
            slot.ready.notify_one();
        }
    }

private:
    enum class State { Free, Queued, Running, Allowed, Denied, Abandoned };
    struct Slot {
        std::condition_variable ready;
        State state = State::Free;
        Ticket ticket = 0;
        int original = -1;
        int duplicate = -1;
    };
    std::mutex mutex_;
    std::array<Slot, capacity> slots_;
    Ticket sequence_ = 0;
    Enqueue enqueue_ = nullptr;
};

#include <new>
#include <stdlib.h>

namespace {
    void* allocate_aligned(std::size_t size, std::size_t alignment) noexcept {
        void* memory = nullptr;

        if (posix_memalign(&memory, alignment, size == 0 ? 1 : size) != 0)
            return nullptr;

        return memory;
    }
} // namespace

void* operator new(std::size_t size, std::align_val_t alignment) {
    void* memory = allocate_aligned(size, static_cast<std::size_t>(alignment));
    if (memory == nullptr)
        abort();

    return memory;
}

void* operator new[](std::size_t size, std::align_val_t alignment) {
    return ::operator new(size, alignment);
}

void operator delete(void* memory, std::align_val_t) noexcept {
    free(memory);
}

void operator delete[](void* memory, std::align_val_t) noexcept {
    free(memory);
}

void operator delete(void* memory, std::size_t, std::align_val_t) noexcept {
    free(memory);
}

void operator delete[](void* memory, std::size_t, std::align_val_t) noexcept {
    free(memory);
}

void* operator new(std::size_t size, const std::nothrow_t&) noexcept {
    return malloc(size == 0 ? 1 : size);
}

void* operator new[](std::size_t size, const std::nothrow_t&) noexcept {
    return malloc(size == 0 ? 1 : size);
}

void* operator new(std::size_t size, std::align_val_t alignment,
                   const std::nothrow_t&) noexcept {
    return allocate_aligned(size, static_cast<std::size_t>(alignment));
}

void* operator new[](std::size_t size, std::align_val_t alignment,
                     const std::nothrow_t&) noexcept {
    return allocate_aligned(size, static_cast<std::size_t>(alignment));
}

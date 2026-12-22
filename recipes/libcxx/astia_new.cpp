// Astia splits the replaceable global allocation functions:
//   - astialibc (src/cxx/runtime.cpp) defines the basic throwing
//     operator new/delete, including the array and sized forms;
//   - this file adds the aligned and nothrow forms that libc++ headers
//     reference.
// Keep the sets disjoint: a future astialibc addition must not define the
// aligned/nothrow forms again, or the archives will carry duplicates.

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

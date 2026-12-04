#ifndef SPEAKER_CORE_ATOMICS_H
#define SPEAKER_CORE_ATOMICS_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// A heap-allocated, lock-free 64-bit atomic. The struct stays opaque so Swift never sees an
/// `_Atomic` field. Every function is safe to call from a real-time audio thread except
/// `create` and `destroy`, which allocate and free.
typedef struct sc_atomic_i64 sc_atomic_i64;

/// Returns NULL only when allocation fails.
sc_atomic_i64 *_Nullable sc_atomic_i64_create(int64_t initial);
void sc_atomic_i64_destroy(sc_atomic_i64 *_Nullable a);
/// memory_order_acquire
int64_t sc_atomic_i64_load(const sc_atomic_i64 *_Nonnull a);
/// memory_order_release
void sc_atomic_i64_store(sc_atomic_i64 *_Nonnull a, int64_t value);

#ifdef __cplusplus
}
#endif

#endif

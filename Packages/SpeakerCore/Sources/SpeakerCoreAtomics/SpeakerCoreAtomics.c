#include "SpeakerCoreAtomics.h"

#include <stdatomic.h>
#include <stdlib.h>

struct sc_atomic_i64 {
    _Atomic int64_t value;
};

_Static_assert(__atomic_always_lock_free(sizeof(_Atomic int64_t), 0),
               "int64 atomics must be lock-free for the render block");

sc_atomic_i64 *sc_atomic_i64_create(int64_t initial) {
    sc_atomic_i64 *a = malloc(sizeof(sc_atomic_i64));
    if (a != NULL) {
        atomic_init(&a->value, initial);
    }
    return a;
}

void sc_atomic_i64_destroy(sc_atomic_i64 *a) {
    free(a);
}

int64_t sc_atomic_i64_load(const sc_atomic_i64 *a) {
    return atomic_load_explicit(&a->value, memory_order_acquire);
}

void sc_atomic_i64_store(sc_atomic_i64 *a, int64_t value) {
    atomic_store_explicit(&a->value, value, memory_order_release);
}

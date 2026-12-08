#ifndef WT_MARQO_NATIVE_H
#define WT_MARQO_NATIVE_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct WTMarqoScratch WTMarqoScratch;
WTMarqoScratch *wt_marqo_create(void);
void wt_marqo_destroy(WTMarqoScratch *scratch);
/* Output is exactly 3*224*224 contiguous Float32 values (planar RGB).
 * Returns zero only for a complete success; output undefined on any error.
 * Scratch is single-caller and must not be shared concurrently. */
int wt_marqo_jpeg(WTMarqoScratch *, const uint8_t *, size_t, int, int, int, float *, size_t);
int wt_marqo_rgba(WTMarqoScratch *, const uint8_t *, size_t, int, int, int, float *, size_t);
#ifdef __cplusplus
}
#endif
#endif

#ifndef DP_SMC_H
#define DP_SMC_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint32_t size;       // payload size in bytes
    uint32_t type;       // four-char data type, e.g. 'ui8 ', 'ui32', 'flag', 'hex_'
    uint8_t  attributes;
} DPSMCKeyInfo;

/// Opens the AppleSMC user client. Safe to call repeatedly. Returns 0 on success.
int dp_smc_open(void);
void dp_smc_close(void);

/// Returns 0 if the key exists and fills `info`, otherwise a non-zero SMC/IOKit result.
int dp_smc_key_info(const char *key, DPSMCKeyInfo *info);

/// Reads up to 32 bytes. `buf` must hold 32 bytes. Returns 0 on success.
int dp_smc_read(const char *key, uint8_t *buf, uint32_t *len, uint32_t *type);

/// Number of keys the SMC exposes (via '#KEY'), or -1.
int dp_smc_key_count(void);

/// Fills `out` (5 bytes incl. NUL) with the key at `index`. Returns 0 on success.
int dp_smc_key_at(uint32_t index, char out[5]);

/// Writes exactly `len` bytes; `len` must equal the key's size. Requires root. Returns 0 on success.
int dp_smc_write(const char *key, const uint8_t *buf, uint32_t len);

#ifdef __cplusplus
}
#endif

#endif

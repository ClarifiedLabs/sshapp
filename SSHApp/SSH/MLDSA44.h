#ifndef SSHAPP_MLDSA44_H
#define SSHAPP_MLDSA44_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define SSHAPP_MLDSA44_SEED_BYTES 32
#define SSHAPP_MLDSA44_PUBLIC_BYTES 1312
#define SSHAPP_MLDSA44_SIGNATURE_BYTES 2420

bool sshapp_mldsa44_generate(uint8_t seed[SSHAPP_MLDSA44_SEED_BYTES],
                             uint8_t public_key[SSHAPP_MLDSA44_PUBLIC_BYTES]);
bool sshapp_mldsa44_sign(const uint8_t seed[SSHAPP_MLDSA44_SEED_BYTES],
                         const char *context, const uint8_t *message, size_t message_len,
                         uint8_t signature[SSHAPP_MLDSA44_SIGNATURE_BYTES]);

#endif

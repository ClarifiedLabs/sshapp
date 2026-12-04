#pragma once

#include <openssl/core_names.h>
#include <openssl/evp.h>
#include <stdbool.h>
#include <stdint.h>

// Independent receiver for the FIPS 204 component of an OpenSSH 10.6 signature.
static inline bool verifyMLDSA44Component(const uint8_t *public_key, size_t public_len,
                                          const uint8_t *message, size_t message_len,
                                          const uint8_t *signature, size_t signature_len) {
    char label[] = "COMPSIG-MLDSA44-Ed25519-SHA512";
    OSSL_PARAM params[] = {
        OSSL_PARAM_octet_string(OSSL_SIGNATURE_PARAM_CONTEXT_STRING, label, sizeof(label) - 1),
        OSSL_PARAM_END
    };
    EVP_PKEY *key = EVP_PKEY_new_raw_public_key_ex(NULL, "ML-DSA-44", NULL, public_key, public_len);
    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    bool valid = key && ctx && EVP_DigestVerifyInit_ex(ctx, NULL, NULL, NULL, NULL, key, params) == 1 &&
        EVP_DigestVerify(ctx, signature, signature_len, message, message_len) == 1;
    EVP_MD_CTX_free(ctx);
    EVP_PKEY_free(key);
    return valid;
}

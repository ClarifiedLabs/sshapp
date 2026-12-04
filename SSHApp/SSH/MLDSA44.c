#include "MLDSA44.h"

#include <openssl/core_names.h>
#include <openssl/evp.h>
#include <string.h>

bool sshapp_mldsa44_generate(uint8_t seed[SSHAPP_MLDSA44_SEED_BYTES],
                             uint8_t public_key[SSHAPP_MLDSA44_PUBLIC_BYTES]) {
    EVP_PKEY *key = EVP_PKEY_Q_keygen(NULL, NULL, "ML-DSA-44");
    size_t length = 0;
    bool ok = key &&
        EVP_PKEY_get_octet_string_param(key, OSSL_PKEY_PARAM_PUB_KEY, public_key,
                                        SSHAPP_MLDSA44_PUBLIC_BYTES, &length) == 1 &&
        length == SSHAPP_MLDSA44_PUBLIC_BYTES &&
        EVP_PKEY_get_octet_string_param(key, OSSL_PKEY_PARAM_ML_DSA_SEED, seed,
                                        SSHAPP_MLDSA44_SEED_BYTES, &length) == 1 &&
        length == SSHAPP_MLDSA44_SEED_BYTES;
    EVP_PKEY_free(key);
    return ok;
}

bool sshapp_mldsa44_sign(const uint8_t seed[SSHAPP_MLDSA44_SEED_BYTES],
                         const char *context, const uint8_t *message, size_t message_len,
                         uint8_t signature[SSHAPP_MLDSA44_SIGNATURE_BYTES]) {
    OSSL_PARAM key_params[] = {
        OSSL_PARAM_octet_string(OSSL_PKEY_PARAM_ML_DSA_SEED, (void *)seed, SSHAPP_MLDSA44_SEED_BYTES),
        OSSL_PARAM_END
    };
    OSSL_PARAM sign_params[] = {
        OSSL_PARAM_octet_string(OSSL_SIGNATURE_PARAM_CONTEXT_STRING, (void *)context, strlen(context)),
        OSSL_PARAM_END
    };
    EVP_PKEY_CTX *import = EVP_PKEY_CTX_new_from_name(NULL, "ML-DSA-44", NULL);
    EVP_PKEY *key = NULL;
    EVP_MD_CTX *sign = EVP_MD_CTX_new();
    size_t length = SSHAPP_MLDSA44_SIGNATURE_BYTES;
    bool ok = import && sign && EVP_PKEY_fromdata_init(import) == 1 &&
        EVP_PKEY_fromdata(import, &key, EVP_PKEY_KEYPAIR, key_params) == 1 &&
        EVP_DigestSignInit_ex(sign, NULL, NULL, NULL, NULL, key, sign_params) == 1 &&
        EVP_DigestSign(sign, signature, &length, message, message_len) == 1 &&
        length == SSHAPP_MLDSA44_SIGNATURE_BYTES;
    EVP_MD_CTX_free(sign);
    EVP_PKEY_free(key);
    EVP_PKEY_CTX_free(import);
    return ok;
}

// The few functions of AWS-LC that encage needs, with every length checked and every secret on the
// stack cleared. Each returns 1, or 0 after clearing its output. encage_unseal returns 0 if the sealed bytes,
// their key or a length is wrong, and -1 if something else failed.

#include <stddef.h>
#include <stdint.h>

#include <openssl/aead.h>
#include <openssl/curve25519.h>
#include <openssl/digest.h>
#include <openssl/err.h>
#include <openssl/evp.h>
#include <openssl/experimental/kem_deterministic_api.h>
#include <openssl/hmac.h>
#include <openssl/mem.h>
#include <openssl/nid.h>

#ifndef OPENSSL_IS_AWSLC
#error "encage.awslc needs the headers of AWS-LC"
#endif

#define KEY_LEN 32u
#define NONCE_LEN 12u
#define TAG_LEN 16u
#define SEED_LEN 64u
#define PUBLIC_LEN 1184u
#define CIPHER_LEN 1088u

static const uint8_t NOTHING = 0;

// Blood passes an empty slice as a null pointer, which some functions do not take.
static const uint8_t *some(const uint8_t *p, size_t len) { return len == 0 ? &NOTHING : p; }

static int32_t done(int ok, uint8_t *out, size_t out_len) {
    if (!ok) OPENSSL_cleanse(out, out_len);
    ERR_clear_error();
    return ok ? 1 : 0;
}

// Also 0 when the result is all zeros.
int32_t encage_x25519(const uint8_t *secret, size_t secret_len, const uint8_t *public, size_t public_len,
                       uint8_t *out, size_t out_len) {
    int ok = secret_len == KEY_LEN && public_len == KEY_LEN && out_len == KEY_LEN && X25519(out, secret, public) == 1;
    return done(ok, out, out_len);
}

int32_t encage_hmac_sha256(const uint8_t *key, size_t key_len, const uint8_t *data, size_t data_len,
                            uint8_t *out, size_t out_len) {
    unsigned int written = 0;
    int ok = out_len == KEY_LEN &&
             HMAC(EVP_sha256(), some(key, key_len), key_len, some(data, data_len), data_len, out, &written) != NULL &&
             written == KEY_LEN;
    return done(ok, out, out_len);
}

int32_t encage_seal(const uint8_t *key, size_t key_len, const uint8_t *nonce, size_t nonce_len,
                     const uint8_t *plain, size_t plain_len, uint8_t *out, size_t out_len) {
    if (key_len != KEY_LEN || nonce_len != NONCE_LEN || out_len < TAG_LEN || out_len - TAG_LEN != plain_len) {
        return done(0, out, out_len);
    }
    EVP_AEAD_CTX ctx;
    EVP_AEAD_CTX_zero(&ctx);
    size_t written = 0;
    int ok = EVP_AEAD_CTX_init(&ctx, EVP_aead_chacha20_poly1305(), key, key_len, TAG_LEN, NULL) == 1 &&
             EVP_AEAD_CTX_seal(&ctx, out, &written, out_len, nonce, nonce_len, some(plain, plain_len), plain_len, NULL, 0) == 1 &&
             written == out_len;
    EVP_AEAD_CTX_cleanup(&ctx);
    return done(ok, out, out_len);
}

int32_t encage_unseal(const uint8_t *key, size_t key_len, const uint8_t *nonce, size_t nonce_len,
                       const uint8_t *sealed, size_t sealed_len, uint8_t *out, size_t out_len) {
    if (key_len != KEY_LEN || nonce_len != NONCE_LEN || sealed_len < TAG_LEN || sealed_len - TAG_LEN != out_len) {
        return done(0, out, out_len);
    }
    EVP_AEAD_CTX ctx;
    EVP_AEAD_CTX_zero(&ctx);
    size_t written = 0;
    uint8_t empty = 0;
    int ready = EVP_AEAD_CTX_init(&ctx, EVP_aead_chacha20_poly1305(), key, key_len, TAG_LEN, NULL) == 1;
    int ok = ready &&
             EVP_AEAD_CTX_open(&ctx, out_len == 0 ? &empty : out, &written, out_len, nonce, nonce_len, sealed, sealed_len, NULL, 0) == 1 &&
             written == out_len;
    EVP_AEAD_CTX_cleanup(&ctx);
    int32_t answer = done(ok, out, out_len);
    return ready ? answer : -1;
}

int32_t encage_scrypt(const uint8_t *password, size_t password_len, const uint8_t *salt, size_t salt_len,
                       uint32_t log_n, uint64_t memory, uint8_t *out, size_t out_len) {
    int ok = log_n >= 1 && log_n < 32 &&
             EVP_PBE_scrypt((const char *)some(password, password_len), password_len, some(salt, salt_len), salt_len,
                            (uint64_t)1 << log_n, 8, 1, (size_t)memory, out, out_len) == 1;
    return done(ok, out, out_len);
}

int32_t encage_sha3_256(const uint8_t *data, size_t data_len, uint8_t *out, size_t out_len) {
    int ok = out_len == KEY_LEN && EVP_Digest(some(data, data_len), data_len, out, NULL, EVP_sha3_256(), NULL) == 1;
    return done(ok, out, out_len);
}

int32_t encage_shake256(const uint8_t *data, size_t data_len, uint8_t *out, size_t out_len) {
    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    int ok = ctx != NULL && EVP_DigestInit_ex(ctx, EVP_shake256(), NULL) == 1 &&
             EVP_DigestUpdate(ctx, some(data, data_len), data_len) == 1 && EVP_DigestFinalXOF(ctx, out, out_len) == 1;
    EVP_MD_CTX_free(ctx);
    return done(ok, out, out_len);
}

static EVP_PKEY *key_of(const uint8_t *seed, size_t seed_len) {
    if (seed_len != SEED_LEN) return NULL;
    EVP_PKEY *key = NULL;
    EVP_PKEY_CTX *ctx = EVP_PKEY_CTX_new_id(EVP_PKEY_KEM, NULL);
    if (ctx == NULL || EVP_PKEY_CTX_kem_set_params(ctx, NID_MLKEM768) != 1 || EVP_PKEY_keygen_init(ctx) != 1 ||
        EVP_PKEY_keygen_deterministic(ctx, &key, seed, &seed_len) != 1) {
        EVP_PKEY_free(key);
        key = NULL;
    }
    EVP_PKEY_CTX_free(ctx);
    return key;
}

int32_t encage_ml_kem_public(const uint8_t *seed, size_t seed_len, uint8_t *out, size_t out_len) {
    EVP_PKEY *key = key_of(seed, seed_len);
    size_t written = out_len;
    int ok = key != NULL && out_len == PUBLIC_LEN && EVP_PKEY_get_raw_public_key(key, out, &written) == 1 && written == PUBLIC_LEN;
    EVP_PKEY_free(key);
    return done(ok, out, out_len);
}

int32_t encage_ml_kem_wrap(const uint8_t *public, size_t public_len, const uint8_t *random, size_t random_len,
                            uint8_t *cipher, size_t cipher_len, uint8_t *shared, size_t shared_len) {
    int ok = public_len == PUBLIC_LEN && random_len == KEY_LEN && cipher_len == CIPHER_LEN && shared_len == KEY_LEN;
    EVP_PKEY *key = ok ? EVP_PKEY_kem_new_raw_public_key(NID_MLKEM768, public, public_len) : NULL;
    EVP_PKEY_CTX *ctx = key != NULL ? EVP_PKEY_CTX_new(key, NULL) : NULL;
    size_t cipher_written = cipher_len, shared_written = shared_len;
    ok = ctx != NULL &&
         EVP_PKEY_encapsulate_deterministic(ctx, cipher, &cipher_written, shared, &shared_written, random, &random_len) == 1 &&
         cipher_written == CIPHER_LEN && shared_written == KEY_LEN;
    EVP_PKEY_CTX_free(ctx);
    EVP_PKEY_free(key);
    if (!ok) OPENSSL_cleanse(cipher, cipher_len);
    return done(ok, shared, shared_len);
}

int32_t encage_ml_kem_unwrap(const uint8_t *seed, size_t seed_len, const uint8_t *cipher, size_t cipher_len,
                              uint8_t *shared, size_t shared_len) {
    int ok = cipher_len == CIPHER_LEN && shared_len == KEY_LEN;
    EVP_PKEY *key = ok ? key_of(seed, seed_len) : NULL;
    EVP_PKEY_CTX *ctx = key != NULL ? EVP_PKEY_CTX_new(key, NULL) : NULL;
    size_t written = shared_len;
    ok = ctx != NULL && EVP_PKEY_decapsulate(ctx, shared, &written, cipher, cipher_len) == 1 && written == KEY_LEN;
    EVP_PKEY_CTX_free(ctx);
    EVP_PKEY_free(key);
    return done(ok, shared, shared_len);
}

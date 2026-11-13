#include "include/bridge.h"
#include <CommonCrypto/CommonKeyDerivation.h>
int tallybook_pbkdf2(const void *password, size_t passwordLength, const void *salt, size_t saltLength, uint32_t rounds, void *output, size_t outputLength) {
    return CCKeyDerivationPBKDF(kCCPBKDF2, password, passwordLength, salt, saltLength, kCCPRFHmacAlgSHA256, rounds, output, outputLength);
}

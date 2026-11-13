#include "sqlite3.h"
#include <stddef.h>
#include <stdint.h>
int tallybook_pbkdf2(const void *password, size_t passwordLength, const void *salt, size_t saltLength, uint32_t rounds, void *output, size_t outputLength);

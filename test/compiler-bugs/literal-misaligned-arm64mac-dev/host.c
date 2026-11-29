// The host: the runtime symbols a Roc archive calls, and a main that prints what the app's main!
// returns. macOS's malloc gives 16-byte alignment, enough for anything Roc asks for here.
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

void *roc_alloc(size_t length, size_t alignment) { (void)alignment; return malloc(length); }
void *roc_realloc(void *ptr, size_t length, size_t alignment) { (void)alignment; return realloc(ptr, length); }
void roc_dealloc(void *ptr, size_t alignment) { (void)alignment; free(ptr); }
void roc_dbg(const char *bytes, size_t len) { fprintf(stderr, "dbg: %.*s\n", (int)len, bytes); }
void roc_expect_failed(const char *bytes, size_t len) { fprintf(stderr, "expect failed: %.*s\n", (int)len, bytes); }
void roc_crashed(const char *bytes, size_t len) { fprintf(stderr, "Roc crashed: %.*s\n", (int)len, bytes); exit(1); }

uint64_t roc_main(void);

int main(void) {
	printf("%llu\n", (unsigned long long)roc_main());
	return 0;
}

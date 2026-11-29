// Spike C follow-up: call through a pointer stored in .data. A startup patch
// changes that pointer from orig() to alt(); both functions must be lifted.
#include <stdio.h>

static int orig(void) { puts("SPIKE_C_ORIG"); return 1; }
static int alt(void) { puts("SPIKE_C_ALT"); return 2; }

typedef int (*fn_t)(void);
static fn_t table[2] = { orig, alt };

int main(void)
{
    int r = table[0]();
    printf("SPIKE_C_RESULT %d\n", r);
    return 0;
}

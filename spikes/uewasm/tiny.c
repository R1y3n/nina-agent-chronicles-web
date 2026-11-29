// Spike B input: tiny 32-bit x86 PE with a stdcall-ish import and integer/x87 work.
#include <stdio.h>
#include <math.h>

int add(int a, int b) { return a + b; }

int main(void)
{
    double x = sqrt(9.0);
    int r = add((int)x, 7);
    printf("SPIKE_B_TINY %d\n", r);
    return r == 10 ? 0 : 1;
}

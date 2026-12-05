__attribute__((visibility("hidden"))) extern void Rest(void);
__attribute__((naked)) void Trampoline(void) { __asm__(".inst 0xaa1e03e6\nb _Rest\n"); }

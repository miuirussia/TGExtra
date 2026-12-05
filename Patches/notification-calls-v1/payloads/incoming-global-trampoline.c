__attribute__((visibility("hidden"))) extern void Rest(void);
__attribute__((naked)) void Trampoline(void) { __asm__(".inst 0xd10283ff\nb _Rest\n"); }

__attribute__((visibility("hidden"))) extern void Rest(void);
__attribute__((naked)) void Trampoline(void) { __asm__(".inst 0xd101c3ff\nb _Rest\n"); }

typedef struct { void *code, *context; } Closure;
extern void *dlsym(void *, const char *);

// Reached from the factory's RET after its frame and swiftself were restored.
// The factory result is a +1 thick Swift closure in x0/x1; its node is in x20.
Closure __attribute__((swiftcall)) Gate(void *code, void *context,
                                       void *node __attribute__((swift_context))) {
    Closure result = {code, context};
    void (*wrap)(void *, void *, void *, Closure *) =
        dlsym((void *)-2, "TGExtraWrapFilteredMessageLayout");
    if (wrap) wrap(code, context, node, &result);
    return result;
}

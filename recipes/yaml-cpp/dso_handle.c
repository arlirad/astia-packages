/* A shared yaml-cpp registers function-local destructors with __cxa_atexit,
 * which needs the DSO handle that GCC normally emits in crtbeginS.o.  The
 * Astia gcc package ships only the executable startup objects, so each DSO
 * provides its own hidden handle. */
__attribute__((visibility("hidden"))) void* __dso_handle = 0;

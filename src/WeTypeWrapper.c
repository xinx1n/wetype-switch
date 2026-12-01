#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <mach-o/dyld.h>

int main(int argc, char *argv[]) {
    (void)argc;
    char exe[PATH_MAX];
    uint32_t size = sizeof(exe);
    if (_NSGetExecutablePath(exe, &size) != 0) {
        return 127;
    }

    char resolved[PATH_MAX];
    const char *base = exe;
    if (realpath(exe, resolved) != NULL) {
        base = resolved;
    }

    char dir[PATH_MAX];
    snprintf(dir, sizeof(dir), "%s", base);
    char *slash = strrchr(dir, '/');
    if (slash == NULL) {
        return 127;
    }
    *slash = '\0';

    char real[PATH_MAX];
    char dylib[PATH_MAX];
    snprintf(real, sizeof(real), "%s/WeType.real", dir);
    snprintf(dylib, sizeof(dylib), "%s/WeTypeSwitch.dylib", dir);

    setenv("DYLD_INSERT_LIBRARIES", dylib, 1);
    execv(real, argv);

    fprintf(stderr, "WeTypeSwitch wrapper: failed to exec %s\n", real);
    return 127;
}

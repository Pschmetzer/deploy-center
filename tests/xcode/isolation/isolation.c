// What tests/isolate.sh does for the shell suites, for the package target AppTests (Xcode or `swift run AppTests`):
// a HOME of its own, no tokens or DEPLOYS_* settings of this shell, no network, the stand-ins of tests/stubs first
// in PATH, and the repository root as the working folder. A constructor, so it runs before the tests' first line.
#include <ctype.h>
#include <crt_externs.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int ends_with(const char *s, const char *end) {
    size_t a = strlen(s), b = strlen(end);
    return a >= b && strcmp(s + a - b, end) == 0;
}

static int foreign(const char *name) {
    static const char *ends[] = {"_TOKEN", "_TOKEN_CMD", "_API_KEY", "_API_KEY_CMD", "_PAT"};
    if (strncmp(name, "DEPLOYS_", 8) == 0 || strncmp(name, "DEPLOYCENTER_", 13) == 0) return 1;
    if (!strcmp(name, "CLOUDFLARE_ACCOUNT_ID") || !strcmp(name, "COOLIFY_URL") || !strcmp(name, "XDG_CONFIG_HOME")
        || !strcmp(name, "CLAUDE_CONFIG_DIR") || !strcmp(name, "CODEX_HOME")) return 1;
    for (size_t i = 0; i < sizeof ends / sizeof *ends; i++) if (ends_with(name, ends[i])) return 1;
    return 0;
}

static void fail(const char *what) {
    fprintf(stderr, "AppTests: %s; not running the tests without isolation.\n", what);
    exit(1);
}

__attribute__((constructor)) static void isolate(void) {
    // unsetenv moves the list, so start over after each one.
    for (char **e = *_NSGetEnviron(); *e; ) {
        char name[256];
        size_t n = strcspn(*e, "=");
        if (n < sizeof name) {
            memcpy(name, *e, n); name[n] = 0;
            if (foreign(name)) { unsetenv(name); e = *_NSGetEnviron(); continue; }
        }
        e++;
    }
    const char *tmp = getenv("TMPDIR");
    char home[1024];
    snprintf(home, sizeof home, "%s/dc-test-home.XXXXXX", tmp ? tmp : "/tmp");
    if (!mkdtemp(home)) fail("no temporary HOME");
    setenv("HOME", home, 1);
    setenv("CFFIXED_USER_HOME", home, 1);   // Foundation's home folder
    setenv("DEPLOYS_TESTING", "1", 1);
    static const char *proxies[] = {"HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"};
    for (size_t i = 0; i < sizeof proxies / sizeof *proxies; i++) setenv(proxies[i], "http://127.0.0.1:9", 1);
    setenv("NO_PROXY", "localhost,127.0.0.1,::1", 1);
    setenv("no_proxy", "localhost,127.0.0.1,::1", 1);

    // This file is <root>/tests/xcode/isolation/isolation.c.
    char root[2048];
    snprintf(root, sizeof root, "%s", __FILE__);
    for (int i = 0; i < 4; i++) {
        char *slash = strrchr(root, '/');
        if (!slash) fail("the repository root is not known");
        *slash = 0;
    }
    if (chdir(root) != 0) fail("the repository root is gone");
    const char *path = getenv("PATH");
    char with_stubs[8192];
    snprintf(with_stubs, sizeof with_stubs, "%s/tests/stubs:%s", root, path ? path : "/usr/bin:/bin");
    setenv("PATH", with_stubs, 1);
}

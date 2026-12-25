#!/usr/bin/env python3
"""幂等修正源码中已知的编译问题（CI 与本地都能跑）。"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
changed = []


def rd(p):
    with open(p, encoding="utf-8") as f:
        return f.read()


def wr(p, s, tag):
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)
    changed.append(tag)


def patch_collector():
    p = os.path.join(ROOT, "JiboMonitor", "JMCollector.m")
    s = rd(p)
    o = s
    if "netinet/in.h" not in s:
        s = s.replace("#include <net/if.h>",
                      "#include <net/if.h>\n#include <netinet/in.h>", 1)
    s = s.replace("[NSDate timeIntervalSince1970]",
                  "[[NSDate date] timeIntervalSince1970]")
    if s != o:
        wr(p, s, "JMCollector.m")


def patch_audit():
    p = os.path.join(ROOT, "JiboMonitor", "JMAudit.m")
    s = rd(p)
    o = s
    s = re.sub(r"(?<![(]\()(\w+)\.lastObject\.doubleValue",
               r"((NSNumber *)\1.lastObject).doubleValue", s)
    s = re.sub(r"(?<![(]\()(\w+)\.firstObject\.doubleValue",
               r"((NSNumber *)\1.firstObject).doubleValue", s)
    # 助手改为 /usr/bin/jibo-jmctl
    if "jibo-jmctl" not in s:
        s = re.sub(r'@"/usr/bin/jmctl"', '@"/usr/bin/jibo-jmctl"', s)
        s = re.sub(r'@"/var/jb/usr/bin/jmctl"', '@"/var/jb/usr/bin/jibo-jmctl"', s)
    if s != o:
        wr(p, s, "JMAudit.m")


def patch_theme():
    p = os.path.join(ROOT, "JiboMonitor", "UI", "JMTheme.m")
    s = rd(p)
    o = s
    s = s.replace('return [self duration:d] + @"前";',
                  'return [[self duration:d] stringByAppendingString:@"前"];')
    s = s.replace('return [JMFormat duration:s] + @"前";',
                  'return [[JMFormat duration:s] stringByAppendingString:@"前"];')
    if s != o:
        wr(p, s, "JMTheme.m")


def patch_jmctl():
    p = os.path.join(ROOT, "jmctl", "main.c")
    s = rd(p)
    o = s
    s = s.replace('#include <libproc.h>', '#include "libproc.h"')
    s = s.replace('"/usr/bin/jmctl"', '"/usr/bin/jibo-jmctl"')
    s = s.replace('"/var/jb/usr/bin/jmctl"', '"/var/jb/usr/bin/jibo-jmctl"')
    if "system(cmd);" in s or "\n    system(" in s:
        if "#include <spawn.h>" not in s:
            s = s.replace("#include <pwd.h>",
                          "#include <pwd.h>\n#include <spawn.h>\nextern char **environ;", 1)
        start = s.find("static void launch_bundle(const char *bundle) {")
        if start >= 0:
            depth = 0
            i = start
            while i < len(s):
                if s[i] == "{":
                    depth += 1
                elif s[i] == "}":
                    depth -= 1
                    if depth == 0:
                        i += 1
                        break
                i += 1
            new = (
                'static void launch_bundle(const char *bundle) {\n'
                '    static const char *cands[] = { "/var/jb/usr/bin/open", "/usr/bin/open",\n'
                '                                   "/var/jb/usr/bin/uiopen", "/usr/bin/uiopen", NULL };\n'
                '    for (int i = 0; cands[i]; i++) {\n'
                '        if (access(cands[i], X_OK) != 0) continue;\n'
                '        pid_t pid = 0;\n'
                '        char *argv[4];\n'
                '        argv[0] = (char *)"open";\n'
                '        argv[1] = (char *)"-b";\n'
                '        argv[2] = (char *)bundle;\n'
                '        argv[3] = NULL;\n'
                '        posix_spawn_file_actions_t fa;\n'
                '        posix_spawn_file_actions_init(&fa);\n'
                '        posix_spawn_file_actions_addopen(&fa, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);\n'
                '        posix_spawn_file_actions_addopen(&fa, STDERR_FILENO, "/dev/null", O_WRONLY, 0);\n'
                '        int rc = posix_spawn(&pid, cands[i], &fa, NULL, argv, environ);\n'
                '        posix_spawn_file_actions_destroy(&fa);\n'
                '        if (rc == 0) return;\n'
                '    }\n'
                '}')
            s = s[:start] + new + s[i:]
    if s != o:
        wr(p, s, "jmctl/main.c")


def main():
    patch_collector()
    patch_audit()
    patch_theme()
    patch_jmctl()
    print("patched:", ", ".join(changed) if changed else "none (already clean)")


if __name__ == "__main__":
    sys.exit(main())
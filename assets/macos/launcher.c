// SPDX-License-Identifier: Apache-2.0
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char *argv[]) {
  char executable[PATH_MAX];
  uint32_t size = sizeof(executable);
  if (_NSGetExecutablePath(executable, &size) != 0) {
    fputs("Cannot locate AOSStudio.app\n", stderr);
    return 1;
  }
  char *separator = strrchr(executable, '/');
  if (separator == NULL) {
    fputs("Cannot locate the AOSStudio launcher directory\n", stderr);
    return 1;
  }
  *separator = '\0';

  char script[PATH_MAX];
  int length =
      snprintf(script, sizeof(script), "%s/../bin/aosstudio", executable);
  if (length < 0 || length >= (int)sizeof(script)) {
    fputs("The AOSStudio application path is too long\n", stderr);
    return 1;
  }
  argv[0] = script;
  execv(script, argv);
  perror(script);
  return 1;
}

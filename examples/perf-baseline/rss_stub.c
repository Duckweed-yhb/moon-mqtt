/* ============================================================
 * moon-mqtt · examples/perf-baseline — 进程峰值常驻内存读数
 *
 * 只做一件事：把当前进程的峰值 RSS（常驻集）读出来。
 *   Windows: GetProcessMemoryInfo → PeakWorkingSetSize
 *   POSIX:   /proc/self/status 的 VmHWM（Linux）。macOS 没有 /proc，
 *            返回 0，调用方据此标注「该平台未取到内存读数」。
 *
 * 为什么用 FFI 而不是外部工具：基线要在本机跑、也要能被别人重跑，
 * 读数必须来自被测进程自己，而不是隔着一层 shell 去问操作系统。
 * ============================================================ */

#include "moonbit.h"
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#ifdef _WIN32

#include <windows.h>
#include <psapi.h>
#if defined(_MSC_VER)
#pragma comment(lib, "psapi.lib")
#endif

uint64_t moon_mqtt_peak_rss_kib(void) {
  PROCESS_MEMORY_COUNTERS counters;
  if (GetProcessMemoryInfo(GetCurrentProcess(), &counters, sizeof(counters))) {
    return (uint64_t)(counters.PeakWorkingSetSize / 1024);
  }
  return 0;
}

#else

uint64_t moon_mqtt_peak_rss_kib(void) {
  FILE *status = fopen("/proc/self/status", "r");
  if (status == NULL) {
    return 0;
  }
  char line[256];
  unsigned long long kib = 0;
  while (fgets(line, sizeof(line), status) != NULL) {
    if (strncmp(line, "VmHWM:", 6) == 0) {
      if (sscanf(line + 6, "%llu", &kib) != 1) {
        kib = 0;
      }
      break;
    }
  }
  fclose(status);
  return (uint64_t)kib;
}

#endif

/* ============================================================
 * moon-mqtt · examples/bench-session — 两个读数
 *
 * 1. 单调时钟（纳秒）：会话快照的单次写入 / 读取 / 重放都在毫秒以下，
 *    用 @async.now()（毫秒）量不出来。Windows 用 QueryPerformanceCounter，
 *    POSIX 用 clock_gettime(CLOCK_MONOTONIC)。
 * 2. 进程峰值常驻（KiB）：Windows 用 PeakWorkingSetSize，Linux 用
 *    /proc/self/status 的 VmHWM，macOS 没有 /proc 返回 0，调用方据此标注
 *    「该平台未取到内存读数」。做法与 examples/perf-baseline 一致，只是
 *    符号名分开，避免两个示例链接进同一进程时重名。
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

uint64_t moon_mqtt_bench_now_ns(void) {
  static LARGE_INTEGER frequency;
  static int initialized = 0;
  if (!initialized) {
    QueryPerformanceFrequency(&frequency);
    initialized = 1;
  }
  LARGE_INTEGER counter;
  QueryPerformanceCounter(&counter);
  if (frequency.QuadPart == 0) {
    return 0;
  }
  return (uint64_t)((counter.QuadPart * 1000000000) / frequency.QuadPart);
}

uint64_t moon_mqtt_bench_peak_rss_kib(void) {
  PROCESS_MEMORY_COUNTERS counters;
  if (GetProcessMemoryInfo(GetCurrentProcess(), &counters, sizeof(counters))) {
    return (uint64_t)(counters.PeakWorkingSetSize / 1024);
  }
  return 0;
}

#else

#include <time.h>

uint64_t moon_mqtt_bench_now_ns(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0;
  }
  return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}

uint64_t moon_mqtt_bench_peak_rss_kib(void) {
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

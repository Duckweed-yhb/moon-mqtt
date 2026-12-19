/* ============================================================
 * moon-mqtt · examples/bench_mqtt_qos — 单调时钟（纳秒）
 *
 * 端到端时延在 0.1–10 ms 量级，毫秒时钟不够分辨 p50；Windows 用
 * QueryPerformanceCounter，POSIX 用 clock_gettime(CLOCK_MONOTONIC)。
 * 符号名独立，避免与 examples/bench-session 的符号重名。
 * ============================================================ */

#include "moonbit.h"
#include <stdint.h>

#ifdef _WIN32

#include <windows.h>

uint64_t moon_mqtt_bench_qos_now_ns(void) {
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

#else

#include <time.h>

uint64_t moon_mqtt_bench_qos_now_ns(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0;
  }
  return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}

#endif

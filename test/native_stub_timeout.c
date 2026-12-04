#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <time.h>
#include <unistd.h>

extern unsigned int alarm(unsigned int);

extern int32_t moonshell_run_process(
    const char *command, int32_t command_length,
    const char *input_path, int32_t input_length,
    const char *output_path, int32_t output_length,
    const char *error_path, int32_t error_length,
    int32_t max_output_bytes);

static double monotonic_seconds(void) {
  struct timespec now;
  if (clock_gettime(CLOCK_MONOTONIC, &now) != 0) return -1.0;
  return (double)now.tv_sec + (double)now.tv_nsec / 1000000000.0;
}

static int make_temp(char *path, size_t size, const char *suffix) {
  char pattern[] = "/tmp/moonshell-timeout-XXXXXX";
  int fd = mkstemp(pattern);
  if (fd < 0) return -1;
  close(fd);
  int written = snprintf(path, size, "%s%s", pattern, suffix);
  if (written <= 0 || (size_t)written >= size) return -1;
  return rename(pattern, path) == 0 ? 0 : -1;
}

int main(void) {
  char input_path[] = "/tmp/moonshell-timeout-in-XXXXXX";
  char output_path[] = "/tmp/moonshell-timeout-out-XXXXXX";
  char error_path[] = "/tmp/moonshell-timeout-err-XXXXXX";
  if (make_temp(input_path, sizeof(input_path), ".in") != 0 ||
      make_temp(output_path, sizeof(output_path), ".out") != 0 ||
      make_temp(error_path, sizeof(error_path), ".err") != 0) {
    perror("mkstemp");
    return 2;
  }

  const char *command = "sleep 5";
  alarm(7);
  double started = monotonic_seconds();
  int32_t status = moonshell_run_process(
      command, (int32_t)strlen(command),
      input_path, (int32_t)strlen(input_path),
      output_path, (int32_t)strlen(output_path),
      error_path, (int32_t)strlen(error_path),
      1024);
  double elapsed = monotonic_seconds() - started;
  alarm(0);

  unlink(input_path);
  unlink(output_path);
  unlink(error_path);

  printf("silent external command: status=%d elapsed=%.3fs\n", status, elapsed);
  if (status != 124) {
    fprintf(stderr, "expected timeout status 124, got %d\n", status);
    return 1;
  }
  if (elapsed < 2.5 || elapsed > 6.0) {
    fprintf(stderr, "expected the 3-second deadline to fire, elapsed=%.3fs\n", elapsed);
    return 1;
  }
  return 0;
}

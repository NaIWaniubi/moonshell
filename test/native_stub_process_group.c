#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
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

static int make_temp(char *path, size_t size) {
  (void)size;
  int fd = mkstemp(path);
  if (fd < 0) return -1;
  close(fd);
  return 0;
}

static int read_pid(const char *path, pid_t *pid) {
  FILE *file = fopen(path, "r");
  if (file == NULL) return -1;
  long value = 0;
  int scanned = fscanf(file, "%ld", &value);
  fclose(file);
  if (scanned != 1 || value <= 0) return -1;
  *pid = (pid_t)value;
  return 0;
}

static int process_is_running(pid_t pid) {
  if (kill(pid, 0) != 0) return errno == EPERM;

  char path[64];
  char stat[4096];
  int written = snprintf(path, sizeof(path), "/proc/%ld/stat", (long)pid);
  if (written > 0 && (size_t)written < sizeof(path)) {
    FILE *file = fopen(path, "r");
    if (file != NULL) {
      if (fgets(stat, sizeof(stat), file) != NULL) {
        char *end = strrchr(stat, ')');
        if (end != NULL && end[1] == ' ' && end[2] != '\0') {
          fclose(file);
          return end[2] != 'Z' && end[2] != 'X';
        }
      }
      fclose(file);
    }
  }

  usleep(100000);
  return kill(pid, 0) == 0 || errno == EPERM;
}

int main(void) {
  char input_path[] = "/tmp/moonshell-group-in-XXXXXX";
  char output_path[] = "/tmp/moonshell-group-out-XXXXXX";
  char error_path[] = "/tmp/moonshell-group-err-XXXXXX";
  char pid_path[] = "/tmp/moonshell-group-pid-XXXXXX";
  if (make_temp(input_path, sizeof(input_path)) != 0 ||
      make_temp(output_path, sizeof(output_path)) != 0 ||
      make_temp(error_path, sizeof(error_path)) != 0 ||
      make_temp(pid_path, sizeof(pid_path)) != 0) {
    perror("mkstemp");
    return 2;
  }

  char command[512];
  int command_length = snprintf(
      command, sizeof(command), "sleep 60 & echo $! > %s; wait", pid_path);
  if (command_length <= 0 || (size_t)command_length >= sizeof(command)) {
    fprintf(stderr, "failed to build process-group command\n");
    return 2;
  }

  alarm(8);
  double started = monotonic_seconds();
  int32_t status = moonshell_run_process(
      command, command_length,
      input_path, (int32_t)strlen(input_path),
      output_path, (int32_t)strlen(output_path),
      error_path, (int32_t)strlen(error_path),
      1024);
  double elapsed = monotonic_seconds() - started;
  alarm(0);

  pid_t sleeper = 0;
  int pid_read = read_pid(pid_path, &sleeper);
  int sleeper_running = pid_read == 0 && process_is_running(sleeper);
  if (sleeper_running) kill(sleeper, SIGKILL);

  unlink(input_path);
  unlink(output_path);
  unlink(error_path);
  unlink(pid_path);

  printf(
      "process group timeout: status=%d elapsed=%.3fs descendant=%s\n",
      status, elapsed, sleeper_running ? "running" : "stopped");
  if (status != 124) {
    fprintf(stderr, "expected timeout status 124, got %d\n", status);
    return 1;
  }
  if (elapsed < 2.5 || elapsed > 6.5) {
    fprintf(stderr, "expected the 3-second deadline to fire, elapsed=%.3fs\n", elapsed);
    return 1;
  }
  if (pid_read != 0) {
    fprintf(stderr, "failed to read background sleep pid\n");
    return 1;
  }
  if (sleeper_running) {
    fprintf(stderr, "background sleep survived the native timeout\n");
    return 1;
  }
  return 0;
}

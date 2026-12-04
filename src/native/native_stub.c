#ifdef __cplusplus
extern "C" {
#endif

#include "moonbit.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#include <process.h>
#include <windows.h>
#else
#include <sys/types.h>
#include <sys/wait.h>
#include <sys/stat.h>
#include <unistd.h>
#include <signal.h>
#include <time.h>
#include <errno.h>
#endif

MOONBIT_FFI_EXPORT int32_t moonshell_is_windows(void) {
#ifdef _WIN32
  return 1;
#else
  return 0;
#endif
}

MOONBIT_FFI_EXPORT int32_t moonshell_pid(void) {
#ifdef _WIN32
  return _getpid();
#else
  return (int32_t)getpid();
#endif
}

MOONBIT_FFI_EXPORT int32_t moonshell_next_id(void) {
  static int32_t counter = 0;
  counter += 1;
  return counter;
}

static char *copy_string(const char *data, int32_t length) {
  char *copy = (char *)malloc((size_t)length + 1);
  if (copy == NULL) return NULL;
  memcpy(copy, data, (size_t)length);
  copy[length] = '\0';
  return copy;
}

#ifdef _WIN32
static wchar_t *utf8_to_wide(const char *text) {
  int needed = MultiByteToWideChar(CP_UTF8, 0, text, -1, NULL, 0);
  if (needed <= 0) return NULL;
  wchar_t *wide = (wchar_t *)malloc((size_t)needed * sizeof(wchar_t));
  if (wide == NULL) return NULL;
  if (MultiByteToWideChar(CP_UTF8, 0, text, -1, wide, needed) == 0) {
    free(wide);
    return NULL;
  }
  return wide;
}

static uint64_t file_size_handle(HANDLE handle) {
  LARGE_INTEGER size;
  if (!GetFileSizeEx(handle, &size)) return 0;
  return (uint64_t)size.QuadPart;
}

static void truncate_wide(const wchar_t *path, int32_t limit) {
  HANDLE handle = CreateFileW(path, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
                              NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
  if (handle == INVALID_HANDLE_VALUE) return;
  LARGE_INTEGER end;
  end.QuadPart = limit;
  SetFilePointerEx(handle, end, NULL, FILE_BEGIN);
  SetEndOfFile(handle);
  CloseHandle(handle);
}
#else
static uint64_t monotonic_milliseconds(void) {
  struct timespec now;
  if (clock_gettime(CLOCK_MONOTONIC, &now) != 0) return 0;
  return (uint64_t)now.tv_sec * 1000u + (uint64_t)now.tv_nsec / 1000000u;
}
#endif

MOONBIT_FFI_EXPORT int32_t moonshell_run_process(
    const char *command, int32_t command_length,
    const char *input_path, int32_t input_length,
    const char *output_path, int32_t output_length,
    const char *error_path, int32_t error_length,
    int32_t max_output_bytes) {
  char *command_copy = copy_string(command, command_length);
  char *input_copy = copy_string(input_path, input_length);
  char *output_copy = copy_string(output_path, output_length);
  char *error_copy = copy_string(error_path, error_length);
  if (command_copy == NULL || input_copy == NULL || output_copy == NULL || error_copy == NULL) {
    free(command_copy); free(input_copy); free(output_copy); free(error_copy);
    return 127;
  }
  int32_t result = 127;
#ifdef _WIN32
  wchar_t *wide_command = utf8_to_wide(command_copy);
  wchar_t *wide_input = utf8_to_wide(input_copy);
  wchar_t *wide_output = utf8_to_wide(output_copy);
  wchar_t *wide_error = utf8_to_wide(error_copy);
  if (wide_command == NULL || wide_input == NULL || wide_output == NULL || wide_error == NULL) {
    free(wide_command); free(wide_input); free(wide_output); free(wide_error);
    free(command_copy); free(input_copy); free(output_copy); free(error_copy);
    return 127;
  }
  SECURITY_ATTRIBUTES security = { sizeof(SECURITY_ATTRIBUTES), NULL, TRUE };
  HANDLE input = CreateFileW(wide_input, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE,
                             &security, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
  HANDLE output = CreateFileW(wide_output, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
                              &security, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
  HANDLE error = CreateFileW(wide_error, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
                             &security, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
  if (input == INVALID_HANDLE_VALUE || output == INVALID_HANDLE_VALUE || error == INVALID_HANDLE_VALUE) {
    if (input != INVALID_HANDLE_VALUE) CloseHandle(input);
    if (output != INVALID_HANDLE_VALUE) CloseHandle(output);
    if (error != INVALID_HANDLE_VALUE) CloseHandle(error);
    free(wide_command); free(wide_input); free(wide_output); free(wide_error);
    free(command_copy); free(input_copy); free(output_copy); free(error_copy);
    return 127;
  }
  SetHandleInformation(output, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT);
  SetHandleInformation(error, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT);
  STARTUPINFOW startup;
  PROCESS_INFORMATION process;
  ZeroMemory(&startup, sizeof(startup));
  ZeroMemory(&process, sizeof(process));
  startup.cb = sizeof(startup);
  startup.dwFlags = STARTF_USESTDHANDLES;
  startup.hStdInput = input;
  startup.hStdOutput = output;
  startup.hStdError = error;
  wchar_t *mutable_command = _wcsdup(wide_command);
  if (mutable_command == NULL || !CreateProcessW(NULL, mutable_command, NULL, NULL, TRUE, 0,
                                                  NULL, NULL, &startup, &process)) {
    if (mutable_command != NULL) free(mutable_command);
    CloseHandle(input); CloseHandle(output); CloseHandle(error);
    free(wide_command); free(wide_input); free(wide_output); free(wide_error);
    free(command_copy); free(input_copy); free(output_copy); free(error_copy);
    return 127;
  }
  free(mutable_command);
  CloseHandle(input);
  uint64_t started = GetTickCount64();
  int done = 0;
  while (!done) {
    DWORD wait = WaitForSingleObject(process.hProcess, 5);
    if (wait == WAIT_OBJECT_0) {
      DWORD code = 0;
      GetExitCodeProcess(process.hProcess, &code);
      result = (int32_t)code;
      done = 1;
    } else {
      uint64_t bytes = file_size_handle(output) + file_size_handle(error);
      if (bytes > (uint64_t)max_output_bytes || GetTickCount64() - started > 3000) {
        TerminateProcess(process.hProcess, 124);
        WaitForSingleObject(process.hProcess, INFINITE);
        result = 124;
        done = 1;
      }
    }
  }
  CloseHandle(process.hThread);
  CloseHandle(process.hProcess);
  CloseHandle(output);
  CloseHandle(error);
  if (result == 124) {
    truncate_wide(wide_output, max_output_bytes);
    truncate_wide(wide_error, max_output_bytes);
  }
  free(wide_command); free(wide_input); free(wide_output); free(wide_error);
#else
  FILE *input = fopen(input_copy, "rb");
  FILE *output = fopen(output_copy, "wb");
  FILE *error = fopen(error_copy, "wb");
  if (input == NULL || output == NULL || error == NULL) {
    if (input != NULL) fclose(input);
    if (output != NULL) fclose(output);
    if (error != NULL) fclose(error);
    free(command_copy); free(input_copy); free(output_copy); free(error_copy);
    return 127;
  }
  pid_t child = fork();
  if (child == 0) {
    if (setpgid(0, 0) != 0) _exit(127);
    dup2(fileno(input), STDIN_FILENO);
    dup2(fileno(output), STDOUT_FILENO);
    dup2(fileno(error), STDERR_FILENO);
    fclose(input); fclose(output); fclose(error);
    execl("/bin/sh", "sh", "-c", command_copy, (char *)NULL);
    _exit(127);
  }
  fclose(input);
  if (child < 0) {
    fclose(output);
    fclose(error);
    free(command_copy); free(input_copy); free(output_copy); free(error_copy);
    return 127;
  }
  /* The child also calls setpgid before exec; EACCES/ESRCH here are benign races. */
  (void)setpgid(child, child);
  uint64_t started = monotonic_milliseconds();
  int done = 0;
  while (!done) {
    int status = 0;
    pid_t waited = waitpid(child, &status, WNOHANG);
    if (waited == child) {
      if (WIFEXITED(status)) result = WEXITSTATUS(status);
      else if (WIFSIGNALED(status)) result = 128 + WTERMSIG(status);
      else result = 127;
      done = 1;
    } else if (waited == 0) {
      struct stat output_stat;
      struct stat error_stat;
      uint64_t bytes = 0;
      if (fstat(fileno(output), &output_stat) == 0 && output_stat.st_size > 0) bytes += (uint64_t)output_stat.st_size;
      if (fstat(fileno(error), &error_stat) == 0 && error_stat.st_size > 0) bytes += (uint64_t)error_stat.st_size;
      uint64_t elapsed = monotonic_milliseconds() - started;
      if (bytes > (uint64_t)max_output_bytes || elapsed >= 3000u) {
        if (killpg(child, SIGKILL) != 0) {
          kill(child, SIGKILL);
        }
        while (waitpid(child, &status, 0) < 0 && errno == EINTR) {}
        result = 124;
        done = 1;
      } else {
        usleep(5000);
      }
    } else if (errno == EINTR) {
      continue;
    } else {
      result = 127;
      done = 1;
    }
  }
  fclose(output);
  fclose(error);
  if (result == 124) {
    truncate(output_copy, max_output_bytes);
    truncate(error_copy, max_output_bytes);
  }
#endif
  free(command_copy); free(input_copy); free(output_copy); free(error_copy);
  return result;
}

MOONBIT_FFI_EXPORT int32_t moonshell_write_stdout(moonbit_bytes_t data,
                                                  int32_t length) {
#ifdef _WIN32
  static int configured = 0;
  if (!configured) {
    _setmode(_fileno(stdout), _O_BINARY);
    configured = 1;
  }
#endif
  return (int32_t)fwrite(data, 1, (size_t)length, stdout);
}

MOONBIT_FFI_EXPORT int32_t moonshell_write_stderr(moonbit_bytes_t data,
                                                  int32_t length) {
#ifdef _WIN32
  static int configured = 0;
  if (!configured) {
    _setmode(_fileno(stderr), _O_BINARY);
    configured = 1;
  }
#endif
  return (int32_t)fwrite(data, 1, (size_t)length, stderr);
}

MOONBIT_FFI_EXPORT void moonshell_exit(int32_t code) {
  fflush(NULL);
  exit(code);
}

#ifdef __cplusplus
}
#endif

// The program of the launchd job, and the one macOS holds responsible for the
// file access of everything the job starts. Full Disk Access is granted to this
// binary, so it takes no arguments, runs one fixed command, and stays alive as
// the parent: after an exec, macOS would look at bash instead.
#include <errno.h>
#include <spawn.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>

#ifndef NIX_DEPLOY_RUN
#define NIX_DEPLOY_RUN "/etc/nix-deploy/run"
#endif

extern char **environ;

int main(void) {
  char *const command[] = {"/bin/bash", NIX_DEPLOY_RUN, NULL};
  pid_t pid;
  int error = posix_spawn(&pid, command[0], NULL, NULL, command, environ);
  if (error != 0) {
    fprintf(stderr, "nix-deploy: cannot start %s: %s\n", command[0], strerror(error));
    return 1;
  }

  int status;
  while (waitpid(pid, &status, 0) == -1) {
    if (errno != EINTR) {
      perror("nix-deploy: waitpid");
      return 1;
    }
  }
  return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
}

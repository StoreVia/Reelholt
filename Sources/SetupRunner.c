#include <sys/wait.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>

int main(int argc, char **argv) {
    if (argc != 6) return 2;
    const char *script = argv[1], *module = argv[2], *root = argv[3], *arch = argv[4];
    if (!*module || module[strspn(module,"abcdefghijklmnopqrstuvwxyz0123456789")]) return 2;
    if (chdir(root) || setenv("REELHOLT_RESOURCES", argv[5], 1)) return 2;
    int lock = open(".setup.lock", O_CREAT | O_RDWR | O_CLOEXEC, 0600);
    if (lock < 0 || flock(lock, LOCK_EX | LOCK_NB)) {
        fprintf(stderr,"Another setup is running. Retry when it finishes.\n");
        return 1;
    }
    char stage[4096], package[4096];
    if (snprintf(stage,sizeof stage,"%s/.install-XXXXXX",root)>=(int)sizeof stage || !mkdtemp(stage)) return 2;
    if (snprintf(package,sizeof package,"%s/package",stage)>=(int)sizeof package) return 2;
    pid_t child = fork();
    if (!child) {
        setpgid(0,0);
        int devnull = open("/dev/null",O_RDONLY);
        dup2(devnull,STDIN_FILENO);
        execl("/bin/bash","bash",script,module,stage,root,arch,NULL);
        _exit(127);
    }
    if (child < 0) return 2;
    setpgid(child,child);
    struct pollfd pipe = {STDIN_FILENO,POLLIN,0};
    int status = 0, result = 1;
    for (;;) {
        pid_t finished = waitpid(child,&status,WNOHANG);
        if (finished==child) {
            if (WIFEXITED(status) && WEXITSTATUS(status)==0) {
                struct stat info;
                if (chdir(package)==0) {
                    int ready = stat("version",&info)==0 && info.st_size>0;
                    if (chdir(root)==0 && ready) {
                        int exists = lstat(module,&info)==0;
                        result = exists ? renamex_np(package,module,RENAME_SWAP) : rename(package,module);
                        if (result) perror("Cannot activate module");
                    }
                }
            }
            break;
        }
        if (finished<0 && errno!=EINTR) break;
        if (poll(&pipe,1,100)>0) {
            kill(-child,SIGTERM);
            usleep(350000);
            kill(-child,SIGKILL);
            waitpid(child,&status,0);
            result = 130;
            break;
        }
    }
    pid_t cleanup = fork();
    if (!cleanup) { execl("/bin/rm","rm","-rf","--",stage,NULL); _exit(1); }
    if (cleanup>0) waitpid(cleanup,NULL,0);
    return result;
}

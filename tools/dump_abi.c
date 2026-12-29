/* Prints the C side of every type and constant mirrored through LuaJIT FFI.
 * tools/check_abi.lua compares this output with the Lua definitions. */
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stddef.h>
#include <stdio.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#if defined(__APPLE__)
#include <sys/event.h>
#include <sys/ttycom.h>
#define ABI_OS "OSX"
#elif defined(__linux__)
#include <sys/signalfd.h>
#define ABI_OS "Linux"
#else
#error "unsupported OS"
#endif

#if defined(__aarch64__) || defined(__arm64__)
#define ABI_ARCH "arm64"
#elif defined(__x86_64__)
#define ABI_ARCH "x64"
#else
#error "unsupported architecture"
#endif

#include "../csrc/media_limits.h"

#define SIZE(type) printf("SIZEOF %s %zu\n", #type, sizeof(type))
#define OFFSET(type, field) \
  printf("OFFSETOF %s %s %zu\n", #type, #field, offsetof(type, field))
#define CONST(name) printf("CONST %s %lld\n", #name, (long long)(name))

static void dump_types(void) {
  SIZE(void *);
  SIZE(long);
  SIZE(tcflag_t);
  SIZE(cc_t);
  SIZE(speed_t);
  SIZE(size_t);
  SIZE(ssize_t);
  SIZE(off_t);
  SIZE(mode_t);
  SIZE(nfds_t);

  SIZE(struct termios);
  OFFSET(struct termios, c_iflag);
  OFFSET(struct termios, c_oflag);
  OFFSET(struct termios, c_cflag);
  OFFSET(struct termios, c_lflag);
#ifdef __linux__
  OFFSET(struct termios, c_line);
#endif
  OFFSET(struct termios, c_cc);
  OFFSET(struct termios, c_ispeed);
  OFFSET(struct termios, c_ospeed);

  SIZE(struct winsize);
  OFFSET(struct winsize, ws_row);
  OFFSET(struct winsize, ws_col);
  OFFSET(struct winsize, ws_xpixel);
  OFFSET(struct winsize, ws_ypixel);

  SIZE(struct pollfd);
  OFFSET(struct pollfd, fd);
  OFFSET(struct pollfd, events);
  OFFSET(struct pollfd, revents);

  SIZE(struct timespec);
  OFFSET(struct timespec, tv_sec);
  OFFSET(struct timespec, tv_nsec);

#ifdef __linux__
  SIZE(sigset_t);
  SIZE(struct signalfd_siginfo);
  OFFSET(struct signalfd_siginfo, ssi_signo);
  OFFSET(struct signalfd_siginfo, ssi_errno);
  OFFSET(struct signalfd_siginfo, ssi_code);
  OFFSET(struct signalfd_siginfo, ssi_pid);
  OFFSET(struct signalfd_siginfo, ssi_uid);
  OFFSET(struct signalfd_siginfo, ssi_fd);
  OFFSET(struct signalfd_siginfo, ssi_tid);
  OFFSET(struct signalfd_siginfo, ssi_band);
  OFFSET(struct signalfd_siginfo, ssi_overrun);
  OFFSET(struct signalfd_siginfo, ssi_trapno);
  OFFSET(struct signalfd_siginfo, ssi_status);
  OFFSET(struct signalfd_siginfo, ssi_int);
  OFFSET(struct signalfd_siginfo, ssi_ptr);
  OFFSET(struct signalfd_siginfo, ssi_utime);
  OFFSET(struct signalfd_siginfo, ssi_stime);
  OFFSET(struct signalfd_siginfo, ssi_addr);
  OFFSET(struct signalfd_siginfo, ssi_addr_lsb);
  OFFSET(struct signalfd_siginfo, ssi_syscall);
  OFFSET(struct signalfd_siginfo, ssi_call_addr);
  OFFSET(struct signalfd_siginfo, ssi_arch);
#else
  SIZE(struct kevent);
  OFFSET(struct kevent, ident);
  OFFSET(struct kevent, filter);
  OFFSET(struct kevent, flags);
  OFFSET(struct kevent, fflags);
  OFFSET(struct kevent, data);
  OFFSET(struct kevent, udata);
#endif
}

static void dump_constants(void) {
  CONST(NCCS);
  CONST(TCSANOW);
  CONST(TCSADRAIN);
  CONST(TCSAFLUSH);
  CONST(VMIN);
  CONST(VTIME);

  CONST(IGNBRK);
  CONST(BRKINT);
  CONST(PARMRK);
  CONST(ISTRIP);
  CONST(INLCR);
  CONST(IGNCR);
  CONST(ICRNL);
  CONST(IXON);
  CONST(OPOST);
  CONST(CSIZE);
  CONST(CS8);
  CONST(PARENB);
  CONST(ISIG);
  CONST(ICANON);
  CONST(ECHO);
  CONST(ECHONL);
  CONST(IEXTEN);

  CONST(TIOCGWINSZ);
  CONST(TIOCSWINSZ);
  CONST(CLOCK_MONOTONIC);

  CONST(SIGWINCH);
  CONST(SIGINT);
  CONST(SIGTERM);
  CONST(SIGHUP);
  CONST(SIGQUIT);
  CONST(SIGKILL);
  CONST(SIGCONT);
  CONST(SIG_BLOCK);
  CONST(SIG_UNBLOCK);
  CONST(SIG_SETMASK);

  CONST(WNOHANG);
  CONST(X_OK);
  CONST(TIOCSCTTY);
  CONST(O_NOCTTY);
  CONST(O_CLOEXEC);
  CONST(F_GETFD);
  CONST(F_SETFD);
  CONST(FD_CLOEXEC);

  CONST(POLLIN);
  CONST(POLLOUT);
  CONST(POLLERR);
  CONST(POLLHUP);
  CONST(POLLNVAL);

  CONST(O_RDONLY);
  CONST(O_WRONLY);
  CONST(O_RDWR);
  CONST(O_CREAT);
  CONST(O_EXCL);
  CONST(O_TRUNC);
  CONST(O_NONBLOCK);
  CONST(F_GETFL);
  CONST(F_SETFL);

  CONST(PROT_NONE);
  CONST(PROT_READ);
  CONST(PROT_WRITE);
  CONST(PROT_EXEC);
  CONST(MAP_SHARED);
  CONST(MAP_PRIVATE);

  CONST(EINTR);
  CONST(EBADF);
  CONST(EAGAIN);
  CONST(EWOULDBLOCK);
  CONST(EEXIST);
  CONST(ENAMETOOLONG);

#ifdef __linux__
  CONST(TCGETS);
  CONST(TCSETS);
  CONST(SFD_NONBLOCK);
  CONST(SFD_CLOEXEC);
  CONST(MAP_ANONYMOUS);
  CONST(VINTR);
  CONST(VQUIT);
  CONST(VERASE);
  CONST(VKILL);
  CONST(VEOF);
  CONST(IXANY);
  CONST(IXOFF);
  CONST(ONLCR);
  CONST(CREAD);
  CONST(CLOCAL);
  CONST(ECHOE);
  CONST(ECHOK);
#else
  CONST(MAP_ANON);
  CONST(EVFILT_READ);
  CONST(EVFILT_SIGNAL);
  CONST(EV_ADD);
  CONST(EV_ENABLE);
  CONST(EV_CLEAR);
  CONST(EV_EOF);
  CONST(EV_ERROR);
#endif

  CONST(MEDIA_MAX_DIM);
  CONST(MEDIA_MAX_RGBA_BYTES);
}

int main(void) {
  printf("OS %s\n", ABI_OS);
  printf("ARCH %s\n", ABI_ARCH);
  dump_types();
  dump_constants();
  return 0;
}

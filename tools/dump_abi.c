#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/types.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#ifdef __APPLE__
#include <sys/event.h>
#include <sys/ttycom.h>
#endif

int main(void) {
  printf("=== PLATFORM ===\n");
#if defined(__APPLE__)
  printf("OS: OSX\n");
#elif defined(__linux__)
  printf("OS: Linux\n");
#else
  printf("OS: unknown\n");
#endif
#if defined(__aarch64__) || defined(__arm64__)
  printf("ARCH: arm64\n");
#elif defined(__x86_64__)
  printf("ARCH: x64\n");
#else
  printf("ARCH: unknown\n");
#endif
  printf("sizeof(void *) = %zu\n", sizeof(void *));
  printf("sizeof(long) = %zu\n\n", sizeof(long));

  printf("=== STRUCT TERMIOS ===\n");
  printf("sizeof(struct termios) = %zu\n", sizeof(struct termios));
  printf("sizeof(tcflag_t) = %zu\n", sizeof(tcflag_t));
  printf("sizeof(cc_t) = %zu\n", sizeof(cc_t));
  printf("sizeof(speed_t) = %zu\n", sizeof(speed_t));
#ifdef NCCS
  printf("#define NCCS         %d\n", (int)NCCS);
#endif
  printf("offsetof(struct termios, c_iflag) = %zu\n",
         offsetof(struct termios, c_iflag));
  printf("offsetof(struct termios, c_oflag) = %zu\n",
         offsetof(struct termios, c_oflag));
  printf("offsetof(struct termios, c_cflag) = %zu\n",
         offsetof(struct termios, c_cflag));
  printf("offsetof(struct termios, c_lflag) = %zu\n",
         offsetof(struct termios, c_lflag));
#ifdef __linux__
  printf("offsetof(struct termios, c_line) = %zu\n",
         offsetof(struct termios, c_line));
#endif
  printf("offsetof(struct termios, c_cc) = %zu\n",
         offsetof(struct termios, c_cc));
  printf("offsetof(struct termios, c_ispeed) = %zu\n",
         offsetof(struct termios, c_ispeed));
  printf("offsetof(struct termios, c_ospeed) = %zu\n\n",
         offsetof(struct termios, c_ospeed));

  printf("=== TERMIOS CONSTANTS (RAW MODE) ===\n");
  printf("#define TCSANOW      %d\n", TCSANOW);
  printf("#define TCSADRAIN    %d\n", TCSADRAIN);
  printf("#define TCSAFLUSH    %d\n", TCSAFLUSH);
  printf("#define VMIN         %d\n", VMIN);
  printf("#define VTIME        %d\n", VTIME);
  printf("#define IGNBRK       0x%x\n", IGNBRK);
  printf("#define BRKINT       0x%x\n", BRKINT);
  printf("#define PARMRK       0x%x\n", PARMRK);
  printf("#define ISTRIP       0x%x\n", ISTRIP);
  printf("#define INLCR        0x%x\n", INLCR);
  printf("#define IGNCR        0x%x\n", IGNCR);
  printf("#define ICRNL        0x%x\n", ICRNL);
  printf("#define IXON         0x%x\n", IXON);
  printf("#define OPOST        0x%x\n", OPOST);
  printf("#define ECHO         0x%x\n", ECHO);
  printf("#define ECHONL       0x%x\n", ECHONL);
  printf("#define ICANON       0x%x\n", ICANON);
  printf("#define ISIG         0x%x\n", ISIG);
  printf("#define IEXTEN       0x%x\n", IEXTEN);
  printf("#define CSIZE        0x%x\n", CSIZE);
  printf("#define PARENB       0x%x\n", PARENB);
  printf("#define CS8          0x%x\n\n", CS8);

  printf("=== STRUCT WINSIZE & IOCTL ===\n");
  printf("sizeof(struct winsize) = %zu\n", sizeof(struct winsize));
  printf("offsetof(struct winsize, ws_row) = %zu\n",
         offsetof(struct winsize, ws_row));
  printf("offsetof(struct winsize, ws_col) = %zu\n",
         offsetof(struct winsize, ws_col));
  printf("offsetof(struct winsize, ws_xpixel) = %zu\n",
         offsetof(struct winsize, ws_xpixel));
  printf("offsetof(struct winsize, ws_ypixel) = %zu\n",
         offsetof(struct winsize, ws_ypixel));
  printf("#define TIOCGWINSZ   0x%lx\n\n", (unsigned long)TIOCGWINSZ);

  printf("=== STRUCT POLLFD ===\n");
  printf("sizeof(struct pollfd) = %zu\n", sizeof(struct pollfd));
  printf("sizeof(nfds_t) = %zu\n", sizeof(nfds_t));
  printf("offsetof(struct pollfd, fd) = %zu\n",
         offsetof(struct pollfd, fd));
  printf("offsetof(struct pollfd, events) = %zu\n",
         offsetof(struct pollfd, events));
  printf("offsetof(struct pollfd, revents) = %zu\n",
         offsetof(struct pollfd, revents));
  printf("#define POLLIN       0x%x\n", POLLIN);
  printf("#define POLLOUT      0x%x\n", POLLOUT);
  printf("#define POLLERR      0x%x\n", POLLERR);
  printf("#define POLLHUP      0x%x\n", POLLHUP);
  printf("#define POLLNVAL     0x%x\n\n", POLLNVAL);

  printf("=== TIMESPEC & MONOTONIC CLOCK ===\n");
  printf("sizeof(struct timespec) = %zu\n", sizeof(struct timespec));
  printf("offsetof(struct timespec, tv_sec) = %zu\n",
         offsetof(struct timespec, tv_sec));
  printf("offsetof(struct timespec, tv_nsec) = %zu\n",
         offsetof(struct timespec, tv_nsec));
  printf("#define CLOCK_MONOTONIC %d\n\n", (int)CLOCK_MONOTONIC);

  printf("=== SIGNALS, FCNTL & SHM (KGP) ===\n");
  printf("#define SIGWINCH     %d\n", SIGWINCH);
  printf("#define SIGINT       %d\n", SIGINT);
  printf("#define SIGTERM      %d\n", SIGTERM);
  printf("#define F_GETFL      %d\n", F_GETFL);
  printf("#define F_SETFL      %d\n", F_SETFL);
  printf("#define O_NONBLOCK   0x%x\n", O_NONBLOCK);
  printf("#define O_CREAT      0x%x\n", O_CREAT);
  printf("#define O_RDWR       0x%x\n", O_RDWR);
  printf("#define O_EXCL       0x%x\n", O_EXCL);
  printf("#define PROT_READ    0x%x\n", PROT_READ);
  printf("#define PROT_WRITE   0x%x\n", PROT_WRITE);
  printf("#define MAP_SHARED   0x%x\n", MAP_SHARED);

#ifdef __APPLE__
  printf("\n=== KQUEUE ===\n");
  printf("sizeof(struct kevent) = %zu\n", sizeof(struct kevent));
  printf("offsetof(struct kevent, ident) = %zu\n",
         offsetof(struct kevent, ident));
  printf("offsetof(struct kevent, filter) = %zu\n",
         offsetof(struct kevent, filter));
  printf("offsetof(struct kevent, flags) = %zu\n",
         offsetof(struct kevent, flags));
  printf("offsetof(struct kevent, fflags) = %zu\n",
         offsetof(struct kevent, fflags));
  printf("offsetof(struct kevent, data) = %zu\n",
         offsetof(struct kevent, data));
  printf("offsetof(struct kevent, udata) = %zu\n",
         offsetof(struct kevent, udata));
  printf("#define EVFILT_READ  %d\n", EVFILT_READ);
  printf("#define EVFILT_SIGNAL %d\n", EVFILT_SIGNAL);
  printf("#define EV_ADD       0x%x\n", EV_ADD);
  printf("#define EV_ENABLE    0x%x\n", EV_ENABLE);
  printf("#define EV_CLEAR     0x%x\n", EV_CLEAR);
#endif

  return 0;
}

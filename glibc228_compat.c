/*
 * glibc 2.28 兼容 shim —— 为 LocalSend 1.19.1 的 C++ 启动器提供 stat/fstat。
 *
 * glibc 2.33 起才直接导出 stat/fstat（此前通过 __xstat/__fxstat 兼容层），
 * 官方启动器用较新 glibc 编译，因此带了 GLIBC_2.33 版本需求，在 UOS 20
 * (glibc 2.28) 上加载即失败。这里用内核 syscall 补上这两个符号，配合
 * 版本记录改名 + LD_PRELOAD，使官方启动器原样运行，不改动其逻辑。
 *
 * stat/fstat 的 struct stat 布局在 aarch64 / x86_64 上内核与 glibc 一致，
 * 因此直接透传 syscall 结果是安全的。
 */
#include <fcntl.h>
#include <sys/syscall.h>

extern long syscall(long number, ...);

int stat(const char *path, void *buf) {
  return (int) syscall(SYS_newfstatat, AT_FDCWD, path, buf, 0);
}

int fstat(int fd, void *buf) {
  return (int) syscall(SYS_fstat, fd, buf);
}

/* musl shim: musl has no <linux/unistd.h>; the syscall numbers live in
   <bits/syscall.h>, which musl pulls in via <sys/syscall.h>. */
#ifndef _MUSL_SHIM_LINUX_UNISTD_H_
#define _MUSL_SHIM_LINUX_UNISTD_H_

#include <sys/syscall.h>

#endif

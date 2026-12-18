/* musl shim: glibc exposes the non-standard name sigval_t; musl only has
   union sigval. */
#ifndef _MUSL_SHIM_SIGVAL_T_H_
#define _MUSL_SHIM_SIGVAL_T_H_

#include <signal.h>

typedef union sigval sigval_t;

#endif

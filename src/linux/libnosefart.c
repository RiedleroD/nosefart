#include "config.h"
#include "nsf.h"
#include "types.h"
#include "nsfinfo.h"
#include <gnu/libc-version.h>

#define CC_SELFREPORT __VERSION__

#ifdef __Aro__

// TODO: fix majmin version detection
#define CC_NAME "Aro"
#define CC_MAJOR 0
#define CC_MINOR 0

#elif __clang__ == 1

#define CC_NAME "Clang"
#define CC_MAJOR __clang_major__
#define CC_MINOR __clang_minor__

#else

#define CC_NAME "GCC"
#define CC_MAJOR __GNUC__
#define CC_MINOR __GNUC_MINOR__

#endif

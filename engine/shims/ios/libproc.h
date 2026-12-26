// The iPhone has this function without its header. libslic3r asks for the name of the program, for its log files.
#pragma once
#include <stdint.h>
#define PROC_PIDPATHINFO_MAXSIZE 4096
static inline int proc_pidpath(int, void *, uint32_t) { return 0; }

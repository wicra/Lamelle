// Not in the SDK of the iPhone, whose apps have no other variables than these.
#pragma once
extern "C" char **environ;
static inline char ***_NSGetEnviron() { return &environ; }

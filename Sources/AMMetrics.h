#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

enum { AMMaxCores = 128, AMMaxProcesses = 8192 };
typedef struct { uint32_t user, system, nice, idle; } AMCore;
typedef struct { size_t count; AMCore core[AMMaxCores]; } AMTicks;
typedef struct { double busy, user, system; } AMLoad;

// Missing, discontinuous or denied observations are NAN, never invented zeroes.
double AMRate(uint64_t now, uint64_t before, double seconds);
double AMUsage(uint64_t user, uint64_t system, uint64_t lastUser, uint64_t lastSystem,
               uint64_t now, uint64_t lastTime, uint64_t birth, uint64_t lastBirth);
AMLoad AMHostLoad(const AMTicks *current, const AMTicks *previous);
double AMCoreBusy(const AMTicks *current, const AMTicks *previous, size_t index);
int AMCompare(double a, double b, bool ascending);
double AMEffectiveInterval(double requested, bool lowPower, bool hot);

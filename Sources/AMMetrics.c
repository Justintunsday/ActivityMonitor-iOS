#include "AMMetrics.h"
#include <math.h>

double AMRate(uint64_t now, uint64_t before, double seconds) {
    if (now < before || !isfinite(seconds) || seconds <= 0 || seconds > 40) return NAN;
    double result = (double)(now - before) / seconds;
    return isfinite(result) ? result : NAN;
}

// All four CPU counters and both timestamps use the same clock units.
// 100% means one core. Multithreaded work can exceed 100%.
double AMUsage(uint64_t user, uint64_t system, uint64_t lastUser, uint64_t lastSystem,
               uint64_t now, uint64_t lastTime, uint64_t birth, uint64_t lastBirth) {
    if (!birth || birth != lastBirth || now <= lastTime || user < lastUser || system < lastSystem) return NAN;
    return 100.0 * ((double)(user - lastUser) + (double)(system - lastSystem)) / (double)(now - lastTime);
}

AMLoad AMHostLoad(const AMTicks *current, const AMTicks *previous) {
    const AMLoad missing = {NAN, NAN, NAN};
    if (!current || !previous || !current->count || current->count > AMMaxCores ||
        current->count != previous->count) return missing;
    uint64_t user = 0, system = 0, idle = 0;
    for (size_t i=0; i < current->count; i++) {
        const AMCore n=current->core[i], o=previous->core[i];
        if (n.user<o.user || n.nice<o.nice || n.system<o.system || n.idle<o.idle) return missing;
        user += (uint64_t)(n.user-o.user) + (n.nice-o.nice);
        system += n.system-o.system;
        idle += n.idle-o.idle;
    }
    const double total = (double)(user+system+idle);
    if (total == 0) return missing;
    return (AMLoad){100.0*(user+system)/total, 100.0*user/total, 100.0*system/total};
}

int AMCompare(double a, double b, bool ascending) {
    if (!isfinite(a) || !isfinite(b)) return (int)!isfinite(a) - (int)!isfinite(b);
    return ((a > b) - (a < b)) * (ascending ? 1 : -1);
}

double AMEffectiveInterval(double requested, bool lowPower, bool hot) {
    if (requested != 1 && requested != 2 && requested != 5 && requested != 10) requested = 2;
    return fmax(requested, hot ? 10.0 : lowPower ? 5.0 : 1.0);
}

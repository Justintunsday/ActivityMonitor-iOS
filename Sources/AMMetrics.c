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

typedef struct { uint64_t user, system, idle; } AMDelta;
static bool AMReadDelta(const AMTicks *n, const AMTicks *o, size_t index, AMDelta *out) {
    if (!n || !o || n->count != o->count || index >= n->count || n->count > AMMaxCores) return false;
    AMCore a = n->core[index], b = o->core[index];
    if (a.user<b.user || a.nice<b.nice || a.system<b.system || a.idle<b.idle) return false;
    *out = (AMDelta){(uint64_t)(a.user-b.user) + (a.nice-b.nice), a.system-b.system, a.idle-b.idle};
    return true;
}

static AMLoad AMPercentages(AMDelta d) {
    double total = (double)(d.user+d.system+d.idle);
    if (total == 0) return (AMLoad){NAN, NAN, NAN};
    return (AMLoad){100.0*(d.user+d.system)/total, 100.0*d.user/total, 100.0*d.system/total};
}

double AMCoreBusy(const AMTicks *current, const AMTicks *previous, size_t index) {
    AMDelta d;
    return AMReadDelta(current,previous,index,&d) ? AMPercentages(d).busy : NAN;
}

AMLoad AMHostLoad(const AMTicks *current, const AMTicks *previous) {
    // Sum the actual deltas. Averaging percentages overweights cores with fewer ticks.
    const AMLoad missing = {NAN, NAN, NAN};
    if (!current || !current->count || current->count > AMMaxCores) return missing;
    AMDelta total = {0};
    for (size_t i=0; i < current->count; i++) {
        AMDelta d;
        if (!AMReadDelta(current,previous,i,&d)) return missing;
        total.user += d.user;
        total.system += d.system;
        total.idle += d.idle;
    }
    return AMPercentages(total);
}

int AMCompare(double a, double b, bool ascending) {
    if (!isfinite(a) || !isfinite(b)) return (int)!isfinite(a) - (int)!isfinite(b);
    return ((a > b) - (a < b)) * (ascending ? 1 : -1);
}

double AMEffectiveInterval(double requested, bool lowPower, bool hot) {
    if (requested != 1 && requested != 2 && requested != 5 && requested != 10) requested = 2;
    return fmax(requested, hot ? 10.0 : lowPower ? 5.0 : 1.0);
}

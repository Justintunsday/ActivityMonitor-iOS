#include "AMMetrics.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

int main(void) {
    assert(AMRate(1500, 500, 2.5) == 400 && AMRate(9, 9, 3) == 0);
    assert(isnan(AMRate(9, 10, 3)) && isnan(AMRate(100, 2, 0)));
    assert(isnan(AMRate(100, 1, INFINITY)) && isnan(AMRate(100, 1, NAN)));
    assert(isnan(AMRate(101, 100, 41)) && AMRate(UINT64_MAX, UINT64_MAX-4, 1)==4);
    assert(AMUsage(300, 200, 200, 100, 300, 200, 1, 1) == 200.0);
    assert(isnan(AMUsage(300, 200, 200, 100, 300, 200, 2, 1)));
    assert(isnan(AMUsage(100, 200, 200, 100, 300, 200, 1, 1)));
    assert(isnan(AMUsage(300, 200, 200, 100, 200, 200, 1, 1)));
    assert(AMUsage(9, 9, 9, 9, 2, 1, 42, 42) == 0);
    AMTicks a = { .count = 2, .core = {{1, 1, 1, 1}, {3, 1, 7, 4}} };
    AMTicks b = { .count = 2, .core = {{11, 11, 1, 81}, {63, 11, 17, 24}} };
    AMLoad load = AMHostLoad(&b, &a);
    assert(load.busy == 50 && load.user == 40 && load.system == 10);
    assert(AMCoreBusy(&b,&a,0)==20 && AMCoreBusy(&b,&a,1)==80);
    assert(isnan(AMCoreBusy(&b,&a,2)) && isnan(AMCoreBusy(NULL,&a,0)));
    assert(isnan(AMCoreBusy(&b,&b,0)) && isnan(AMCoreBusy(&a,&b,1)));
    AMTicks uneven = b;
    uneven.core[0].idle += 200;
    assert(AMHostLoad(&uneven,&a).busy == 25); // weighted by actual ticks, not per-core mean
    assert(AMCoreBusy(&uneven,&a,1)==80);
    uneven.core[1] = a.core[1];
    assert(isnan(AMCoreBusy(&uneven,&a,1)) && isfinite(AMCoreBusy(&uneven,&a,0)));
    assert(isnan(AMHostLoad(&a,&a).busy));
    assert(isnan(AMHostLoad(&a,&b).busy));
    assert(isnan(AMHostLoad(&b,NULL).busy));
    b.count = 1;
    assert(isnan(AMHostLoad(&b,&a).busy) && isnan(AMCoreBusy(&b,&a,0)));
    b.count = a.count = AMMaxCores+1;
    assert(isnan(AMHostLoad(&b,&a).busy) && isnan(AMCoreBusy(&b,&a,0)));
    assert(AMCompare(NAN,4,true)>0 && AMCompare(NAN,4,false)>0 && AMCompare(NAN,NAN,false)==0);
    assert(AMCompare(5,1,true)>0 && AMCompare(5,1,false)<0);
    assert(AMEffectiveInterval(1,true,false)==5 && AMEffectiveInterval(1,false,true)==10);
    assert(AMEffectiveInterval(10,true,false)==10 && AMEffectiveInterval(0,false,false)==2);
    for (unsigned k=1; k<=100000; k++) {
        double r=AMRate(k, k-1, (double)k/5000.0);
        assert(r>0 && isfinite(r));
    }
    puts("PASS: deltas, time gaps, PID reuse, counter resets, core count, sorting and energy intervals");
}

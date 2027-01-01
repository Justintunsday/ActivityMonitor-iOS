#include "AMProcessList.h"
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <limits.h>

typedef struct {
    size_t estimate,count,reads;
    int queryError,firstError,lastError;
    bool fillCapacity;
    size_t elementSize;
} Fixture;
static int query(void *ctx,void *buffer,size_t *bytes) {
    Fixture *f=ctx;
    size_t size=f->elementSize?f->elementSize:sizeof(int32_t);
    if (!buffer) { *bytes=f->estimate*size; return f->queryError; }
    f->reads++;
    if (f->reads==1 && f->firstError) {
        *bytes=f->count*size;
        return f->firstError;
    }
    if (f->reads>1 && f->lastError) return f->lastError;
    size_t capacity=*bytes/size;
    if (capacity<f->count && !f->fillCapacity) {
        *bytes=f->count*size;
        return ENOMEM;
    }
    size_t n=capacity<f->count?capacity:f->count;
    memset(buffer,1,n*size);
    *bytes=n*size;
    return 0;
}
static AMListResult get(Fixture *f,size_t cap) {
    return AMReadList(query,f,sizeof(int32_t),cap*sizeof(int32_t));
}
int main(void) {
    AMListResult r=AMReadList(NULL,NULL,4,1024); assert(r.state==AMListUnavailable);
    int32_t pids[]={0,30,30,-2,17,INT_MAX,1,1,17};
    const int32_t expected[]={1,17,30,INT_MAX};
    assert(AMUniquePIDs(pids,9)==4 && !memcmp(pids,expected,sizeof(expected)));
    Fixture f={.queryError=EPERM}; r=get(&f,8192); assert(r.state==AMListDenied && !f.reads);
    f=(Fixture){.queryError=ENOTSUP}; r=get(&f,8192); assert(r.state==AMListUnavailable);
    f=(Fixture){0}; r=get(&f,8192); assert(r.state==AMListEmpty && f.reads==1); AMFreeList(&r);
    f=(Fixture){.estimate=3,.count=1000}; r=get(&f,8192); assert(r.state==AMListRead && r.count==1000 && f.reads>=2); AMFreeList(&r);
    f=(Fixture){.estimate=64,.count=64}; r=get(&f,8192); assert(r.state==AMListRead && r.count==64); AMFreeList(&r);
    f=(Fixture){.estimate=2,.count=150,.fillCapacity=true}; r=get(&f,8192); assert(r.state==AMListRead && r.count==150); AMFreeList(&r);
    f=(Fixture){.estimate=10000,.count=10000,.fillCapacity=true}; r=get(&f,128); assert(r.state==AMListLimited && r.count==128); AMFreeList(&r);
    f=(Fixture){.estimate=10000,.count=10000}; r=get(&f,128); assert(r.state==AMListLimited && r.count==0); AMFreeList(&r);
    f=(Fixture){.estimate=1,.count=90,.firstError=EINTR}; r=get(&f,8192); assert(r.count==90 && r.state==AMListRead); AMFreeList(&r);
    f=(Fixture){.estimate=1,.count=100,.fillCapacity=true,.lastError=EACCES}; r=get(&f,8192); assert(r.state==AMListDenied && r.count==0 && !r.records);
    f=(Fixture){.estimate=0,.count=4000,.fillCapacity=true}; r=get(&f,8192); assert(r.state==AMListRead && r.count==4000); AMFreeList(&r);
    f=(Fixture){.estimate=10000,.count=4000,.firstError=EINTR}; r=get(&f,8192); assert(r.state==AMListRead && r.count==4000); AMFreeList(&r);
    f=(Fixture){.estimate=10000,.count=4000,.firstError=EAGAIN}; r=get(&f,8192); assert(r.state==AMListRead && r.count==4000); AMFreeList(&r);
    f=(Fixture){.estimate=3,.count=90,.elementSize=1}; r=get(&f,8192); assert(r.state==AMListError && r.error==EPROTO); AMFreeList(&r);
    for(size_t i=1;i<6000;i+=37) {
        f=(Fixture){.estimate=i/3,.count=i,.fillCapacity=true}; r=get(&f,8192);
        assert(r.count==i && r.state==AMListRead);
        AMFreeList(&r);
    }
    puts("PASS: process list bounded retries, full/empty/denied/unsupported/invalid results, and PID dedupe");
}

#include "AMProcessList.h"
#include <errno.h>
#include <stdlib.h>

static AMListState AMErrorState(int error) {
    if (error == EPERM || error == EACCES) return AMListDenied;
    if (error == ENOSYS || error == ENOTSUP || error == EOPNOTSUPP) return AMListUnavailable;
    return AMListError;
}
AMListResult AMReadList(AMListReader reader, void *context, size_t recordSize, size_t byteLimit) {
    AMListResult result = { .state=AMListUnavailable };
    if (!reader) return result;
    if (!recordSize || byteLimit < recordSize) { result.state=AMListError; result.error=EINVAL; return result; }
    size_t limit=byteLimit/recordSize, estimate=0;
    int error=reader(context,NULL,&estimate);
    if (error && error != ENOMEM && error != EINTR && error != EAGAIN) {
        result.state=AMErrorState(error); result.error=error; return result;
    }
    // Size estimates can be high, low, stale, or zero. Always do one real read.
    size_t capacity=estimate/recordSize + (estimate%recordSize!=0);
    if (capacity < limit) {
        size_t spare=capacity/3+32;
        capacity=spare>limit-capacity ? limit:capacity+spare;
    } else capacity=limit;
    if (capacity < 64 && limit >= 64) capacity=64;
    if (!capacity) capacity=1;
    enum { AMReadAttempts=4 };
    for (size_t attempt=0;attempt<AMReadAttempts;attempt++) {
        size_t bytes=capacity*recordSize;
        void *buffer=calloc(1,bytes);
        result.attempts++;
        if (!buffer) { result.error=ENOMEM; if (!result.count) result.state=AMListError; break; }
        size_t used=bytes;
        error=reader(context,buffer,&used);
        if (!error && used <= bytes && used%recordSize==0) {
            free(result.records);
            result.records=buffer;
            result.count=used/recordSize;
            result.error=0;
            // A full buffer can mean truncation. Retry with headroom, unless bounded.
            if (used<bytes) {
                result.state=result.count?AMListRead:AMListEmpty;
                return result;
            }
            result.state=AMListLimited;
            buffer=NULL;
        } else {
            if (!error) error=used>bytes?ENOMEM:EPROTO;
            result.error=error;
            result.state=result.count?AMListLimited:AMErrorState(error);
        }
        free(buffer);
        if (result.error && result.error!=ENOMEM && result.error!=EINTR && result.error!=EAGAIN) {
            // Never retain partial data after permission loss.
            if (result.error==EPERM || result.error==EACCES) {
                free(result.records); result.records=NULL; result.count=0; result.state=AMListDenied;
            }
            break;
        }
        if (capacity==limit) {
            if (result.error==ENOMEM || result.error==EINTR || result.error==EAGAIN) {
                if (attempt+1<AMReadAttempts) continue; // transient failure at full capacity
            }
            if (!result.error || result.error==ENOMEM) result.state=AMListLimited;
            break;
        }
        size_t wanted=used/recordSize+(used%recordSize!=0);
        size_t next=capacity>limit/2?limit:capacity*2;
        if (wanted>next) next=wanted>limit?limit:wanted;
        capacity=attempt+2==AMReadAttempts ? limit : next;
    }
    if (result.error==ENOMEM && result.state==AMListError && capacity==limit)
        result.state=AMListLimited;
    return result;
}

void AMFreeList(AMListResult *result) {
    if (!result) return;
    free(result->records);
    result->records=NULL;
    result->count=0;
}
static int AMPido(const void *a,const void *b) {
    int32_t x=*(const int32_t *)a,y=*(const int32_t *)b;
    return (x>y)-(x<y);
}
size_t AMUniquePIDs(int32_t *pids,size_t count) {
    if (!pids || !count) return 0;
    qsort(pids,count,sizeof(*pids),AMPido);
    size_t out=0;
    for (size_t i=0;i<count;i++)
        if (pids[i]>0 && (!out || pids[i]!=pids[out-1])) pids[out++]=pids[i];
    return out;
}

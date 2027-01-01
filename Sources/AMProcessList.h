#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef enum {
    AMListUnavailable, AMListEmpty, AMListRead, AMListDenied, AMListLimited, AMListError
} AMListState;

typedef struct {
    AMListState state;
    int error;
    void *records;
    size_t count, attempts;
} AMListResult;

// Return an errno value (zero on success); size is in bytes.
// A NULL buffer requests a size estimate. A read can return a larger required size.
typedef int (*AMListReader)(void *context, void *buffer, size_t *size);
AMListResult AMReadList(AMListReader reader, void *context, size_t recordSize, size_t byteLimit);
void AMFreeList(AMListResult *result);

// Compact positive, unique PIDs in place. Sorted for deterministic presentation.
size_t AMUniquePIDs(int32_t *pids, size_t count);

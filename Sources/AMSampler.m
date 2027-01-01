#import "AMSampler.h"
#import <TargetConditionals.h>
#import <dlfcn.h>
#import <errno.h>
#import <sys/types.h>
#import <sys/socket.h>
#import <string.h>
#import <stdlib.h>
#import <ifaddrs.h>
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <mach/processor_info.h>
#import <net/if.h>
#import <net/if_var.h>
#import <sys/sysctl.h>
#import <sys/resource.h>
#import <unistd.h>
#import <math.h>

@implementation AMProcess
- (instancetype)init {
    if ((self = [super init])) _cpu = _footprint = _readRate = _writeRate = _wakeRate = NAN;
    return self;
}
@end
@implementation AMFrame
- (instancetype)init {
    if ((self = [super init])) {
        _freePagesBytes = _networkIn = _networkOut = _battery = NAN;
        _load = (AMLoad){NAN,NAN,NAN};
    }
    return self;
}
@end

// XNU libproc.h: optional resource counters. No private framework is opened.
// We never request another process's task port or its arguments, path or memory.
#if defined(RUSAGE_INFO_V2)
typedef int (*AMUsageSource)(int, int, rusage_info_t *);
static AMUsageSource AMUsageFunction(void) {
    static dispatch_once_t once;
    static AMUsageSource fn;
    dispatch_once(&once, ^{ fn = (AMUsageSource)dlsym(RTLD_DEFAULT, "proc_pid_rusage"); });
    return fn;
}
#endif

typedef struct {
    uint64_t birth, user, system, timeBase, reads, writes, wakeups;
    double time;
    bool rich;
} AMCounters;

static uint64_t AMMicros(struct timeval v) {
    return (uint64_t)v.tv_sec * 1000000ULL + (uint64_t)v.tv_usec;
}

static bool AMReadCounters(AMProcess *row, AMCounters *out) {
    AMCounters c = {0};
    c.time = NSProcessInfo.processInfo.systemUptime;
#if defined(RUSAGE_INFO_V2)
    AMUsageSource fn = AMUsageFunction();
    struct rusage_info_v2 usage = {0};
    if (fn && fn(row.pid, RUSAGE_INFO_V2, (rusage_info_t *)&usage) == 0) {
        c.birth = usage.ri_proc_start_abstime;
        c.user = usage.ri_user_time;
        c.system = usage.ri_system_time;
        c.timeBase = mach_absolute_time();
        c.rich = true;
        c.reads = usage.ri_diskio_bytesread;
        c.writes = usage.ri_diskio_byteswritten;
        c.wakeups = usage.ri_interrupt_wkups;
        row.footprint = (double)usage.ri_phys_footprint;
        *out = c;
        return true;
    }
#endif
    if (!row.own) return false;
    // Fallback uses only our own process. Never mix clock domains across samples.
    task_vm_info_data_t vm = {0};
    mach_msg_type_number_t size = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &size) == KERN_SUCCESS &&
        size >= TASK_VM_INFO_REV1_COUNT) row.footprint = (double)vm.phys_footprint;
    struct rusage ru = {0};
    if (getrusage(RUSAGE_SELF, &ru) != 0) return false;
    c.birth = 1; // self's process identity is constant over the lifetime of this app.
    c.user = AMMicros(ru.ru_utime);
    c.system = AMMicros(ru.ru_stime);
    c.timeBase = (uint64_t)(c.time * 1000000.0);
    *out = c;
    return true;
}

static AMTicks AMReadHost(AMFrame *frame) {
    AMTicks result = {0};
    mach_port_t host = mach_host_self();
    if (!MACH_PORT_VALID(host)) return result;
    natural_t count = 0;
    processor_info_array_t info = NULL;
    mach_msg_type_number_t length = 0;
    kern_return_t status = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &length);
    if (status == KERN_SUCCESS && info != NULL) {
        if (count && count <= AMMaxCores && length >= count * PROCESSOR_CPU_LOAD_INFO_COUNT) {
            processor_cpu_load_info_t cpu = (processor_cpu_load_info_t)info;
            result.count = count;
            for (natural_t i=0; i<count; ++i) {
                result.core[i] = (AMCore){cpu[i].cpu_ticks[CPU_STATE_USER], cpu[i].cpu_ticks[CPU_STATE_SYSTEM],
                    cpu[i].cpu_ticks[CPU_STATE_NICE], cpu[i].cpu_ticks[CPU_STATE_IDLE]};
            }
        }
        vm_deallocate(mach_task_self(), (vm_address_t)info, length * sizeof(integer_t));
    }
    vm_statistics64_data_t memory = {0};
    mach_msg_type_number_t n = HOST_VM_INFO64_COUNT;
    vm_size_t page = 0;
    if (host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&memory, &n) == KERN_SUCCESS &&
        host_page_size(host, &page) == KERN_SUCCESS && page)
        frame.freePagesBytes = (double)memory.free_count * (double)page;
    mach_port_deallocate(mach_task_self(), host);
    return result;
}

static NSDictionary<NSString *,NSArray<NSNumber *> *> *AMInterfaces(void) {
    struct ifaddrs *first = NULL;
    if (getifaddrs(&first) != 0 || !first) return @{};
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    for (struct ifaddrs *it=first; it; it=it->ifa_next) {
        if (!it->ifa_name || !it->ifa_addr || !it->ifa_data || it->ifa_addr->sa_family != AF_LINK ||
            !(it->ifa_flags & IFF_UP) || (it->ifa_flags & IFF_LOOPBACK)) continue;
        NSString *name = [NSString stringWithUTF8String:it->ifa_name];
        if (![name hasPrefix:@"en"] && ![name hasPrefix:@"pdp_ip"]) continue;
        const struct if_data *data = (const struct if_data *)it->ifa_data;
        values[name] = @[@(data->ifi_ibytes), @(data->ifi_obytes)];
    }
    freeifaddrs(first);
    return values;
}

static NSArray<AMProcess *> *AMVisibleRows(AMFrame *frame, BOOL *denied) {
    AMProcess *mine = [AMProcess new];
    mine.pid = getpid();
    mine.own = YES;
    mine.name = @"活动监视器";
    frame.own = mine;
    NSMutableArray *rows = [NSMutableArray arrayWithObject:mine];
    frame.scope = @"仅本应用";
    frame.limited = YES;
#if !TARGET_OS_SIMULATOR && defined(KERN_PROC_ALL)
    if (*denied) return rows;
    // Ordinary, bounded read-only request. Do not retry a denial during this session.
    const size_t maximum = 16U * 1024U * 1024U;
    int query[] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t bytes = 0;
    if (sysctl(query, 4, NULL, &bytes, NULL, 0) != 0) {
        *denied = (errno == EPERM || errno == EACCES);
        return rows;
    }
    if (!bytes || bytes > maximum) return rows;
    size_t capacity = MIN(maximum, bytes + 64 * sizeof(struct kinfo_proc));
    struct kinfo_proc *items = calloc(1, capacity);
    if (!items) return rows;
    size_t used = capacity;
    if (sysctl(query, 4, items, &used, NULL, 0) != 0) {
        *denied = (errno == EPERM || errno == EACCES);
        free(items);
        return rows;
    }
    if (used > capacity || used % sizeof(*items)) { free(items); return rows; }
    size_t count = used / sizeof(*items);
    for (size_t i=0; i<count; ++i) {
        if (rows.count >= AMMaxProcesses) { frame.scope = @"已达列表上限"; break; }
        struct extern_proc *kp = &items[i].kp_proc;
        if (kp->p_pid <= 0 || kp->p_pid == mine.pid) continue;
        AMProcess *row = [AMProcess new];
        row.pid = kp->p_pid;
        row.birth = AMMicros(kp->p_starttime);
        NSString *name = [[NSString alloc] initWithBytes:kp->p_comm
                 length:strnlen(kp->p_comm, sizeof(kp->p_comm)) encoding:NSUTF8StringEncoding];
        row.name = name.length ? name : @"未命名进程";
        [rows addObject:row];
    }
    free(items);
    if (rows.count > 1) {
        frame.limited = NO;
        if (rows.count < AMMaxProcesses) frame.scope = @"系统允许可见";
    }
#elif TARGET_OS_SIMULATOR
    // A simulator can expose its Mac host. Never enumerate those processes.
    frame.scope = @"模拟器 · 仅本应用";
#endif
    return rows;
}

@implementation AMSampler {
    AMTicks _ticks;
    BOOL _denied;
    NSDictionary<NSNumber *,NSValue *> *_previous;
    NSDictionary<NSString *,NSArray<NSNumber *> *> *_interfaces;
    double _networkTime;
}
- (void)reset {
    _ticks = (AMTicks){0};
    _denied = NO;
    _previous = nil;
    _interfaces = nil;
    _networkTime = 0;
}
- (AMFrame *)sample {
    AMFrame *frame = [AMFrame new];
    frame.timestamp = NSProcessInfo.processInfo.systemUptime;
    frame.physicalMemory = NSProcessInfo.processInfo.physicalMemory;
    AMTicks now = AMReadHost(frame);
    // Reuse the host snapshot. Expanding the grid never collects another sample.
    NSMutableArray *perCore = [NSMutableArray arrayWithCapacity:now.count];
    for (size_t i=0; i<now.count; ++i) [perCore addObject:@(AMCoreBusy(&now,&_ticks,i))];
    frame.coreBusy = perCore;
    frame.load = AMHostLoad(&now, &_ticks);
    _ticks = now;
    NSDictionary *ports = AMInterfaces();
    double stamp = NSProcessInfo.processInfo.systemUptime;
    if (ports.count && _interfaces.count == ports.count) {
        double down = 0, up = 0;
        for (NSString *name in ports) {
            NSArray<NSNumber *> *a = ports[name], *b = _interfaces[name];
            if (!b) { down=up=NAN; break; }
            down += AMRate(a[0].unsignedLongLongValue, b[0].unsignedLongLongValue, stamp-_networkTime);
            up += AMRate(a[1].unsignedLongLongValue, b[1].unsignedLongLongValue, stamp-_networkTime);
        }
        frame.networkIn = down;
        frame.networkOut = up;
    }
    _interfaces = ports;
    _networkTime = stamp;

    NSArray *rows = AMVisibleRows(frame, &_denied);
    NSMutableDictionary<NSNumber *,NSValue *> *next = [NSMutableDictionary dictionaryWithCapacity:rows.count];
    for (AMProcess *row in rows) {
        AMCounters cur;
        if (!AMReadCounters(row, &cur)) continue;
        if (cur.birth) row.birth = cur.birth;
        NSNumber *key = @(row.pid);
        NSValue *previous = _previous[key];
        if (previous) {
            AMCounters last = {0};
            [previous getValue:&last size:sizeof(last)];
            double elapsed = cur.time - last.time;
            if (cur.rich == last.rich && cur.birth && cur.birth == last.birth && elapsed > 0 && elapsed <= 40) {
                row.cpu = AMUsage(cur.user, cur.system, last.user, last.system, cur.timeBase, last.timeBase, cur.birth, last.birth);
                if (cur.rich) {
                    row.readRate = AMRate(cur.reads, last.reads, elapsed);
                    row.writeRate = AMRate(cur.writes, last.writes, elapsed);
                    row.wakeRate = AMRate(cur.wakeups, last.wakeups, elapsed);
                }
            }
        }
        next[key] = [NSValue valueWithBytes:&cur objCType:@encode(AMCounters)];
    }
    _previous = next;
    frame.processes = rows;
    return frame;
}
@end

#import "AMSampler.h"
#import <TargetConditionals.h>
#import <dlfcn.h>
#import <errno.h>
#import <sys/types.h>
#import <sys/socket.h>
#import <string.h>
#import <stdlib.h>
#import <limits.h>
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

// Optional XNU libproc ABI. Only use the platform's already-loaded read-only entry
// points; no private framework, privilege request, or alternative process context.
// libproc.h: proc_listpids returns BYTES (not proc_listallpids's count).
typedef int (*AMPIDListSource)(uint32_t,uint32_t,void *,int);
typedef int (*AMNameSource)(int,void *,uint32_t);
static AMPIDListSource AMPIDListFunction(void) {
    static dispatch_once_t once; static AMPIDListSource fn;
    dispatch_once(&once,^{ fn=(AMPIDListSource)dlsym(RTLD_DEFAULT,"proc_listpids"); });
    return fn;
}
static AMNameSource AMNameFunction(void) {
    static dispatch_once_t once; static AMNameSource fn;
    dispatch_once(&once,^{ fn=(AMNameSource)dlsym(RTLD_DEFAULT,"proc_name"); });
    return fn;
}

NSString *AMResourceDescription(AMProcess *row) {
    switch(row.resourceState) {
        case AMResourceRead: return @"可读取资源计数";
        case AMResourceOwn: return @"本应用公共接口（部分指标）";
        case AMResourceDenied: return [NSString stringWithFormat:@"资源读取被拒（%d）",row.resourceError];
        case AMResourceGone: return @"进程已经退出或不可见";
        case AMResourceError: return [NSString stringWithFormat:@"资源读取失败（%d）",row.resourceError];
        default: return @"资源接口不可用";
    }
}
BOOL AMSameProcess(AMProcess *a, AMProcess *b) {
    if (!a||!b||a.pid!=b.pid) return NO;
    if (a.own && b.own) return YES;
    // If either common identity domain disagrees, never reuse a different process.
    if (a.birth && b.birth && a.birth!=b.birth) return NO;
    if (a.listBirth && b.listBirth && a.listBirth!=b.listBirth) return NO;
    return (a.birth && b.birth) || (a.listBirth && b.listBirth);
}

static AMResourceState AMResourceErrorState(int error) {
    if (error==EPERM || error==EACCES) return AMResourceDenied;
    if (error==ESRCH || error==ENOENT) return AMResourceGone;
    if (error==ENOSYS || error==ENOTSUP || error==EOPNOTSUPP) return AMResourceUnavailable;
    return AMResourceError;
}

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
    errno=0;
    int rc=fn?fn(row.pid,RUSAGE_INFO_V2,(rusage_info_t *)&usage):-1;
    int error=fn?errno:ENOSYS;
    if (rc==0) {
        c.birth = usage.ri_proc_start_abstime;
        c.user = usage.ri_user_time;
        c.system = usage.ri_system_time;
        c.timeBase = mach_absolute_time();
        c.rich = true;
        c.reads = usage.ri_diskio_bytesread;
        c.writes = usage.ri_diskio_byteswritten;
        c.wakeups = usage.ri_interrupt_wkups;
        row.footprint = (double)usage.ri_phys_footprint;
        row.resourceState=AMResourceRead;
        *out = c;
        return true;
    }
    row.resourceError=error;
    row.resourceState=AMResourceErrorState(error);
#endif
    if (!row.own) return false;
    // Fallback uses only our own process. Never mix clock domains across samples.
    task_vm_info_data_t vm = {0};
    mach_msg_type_number_t size = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &size) == KERN_SUCCESS &&
        size >= TASK_VM_INFO_REV1_COUNT) row.footprint = (double)vm.phys_footprint;
    struct rusage ru = {0};
    if (isfinite(row.footprint)) row.resourceState=AMResourceOwn;
    if (getrusage(RUSAGE_SELF, &ru) != 0) return false;
    row.resourceState=AMResourceOwn;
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

static NSString *AMName(const char *chars,size_t available) {
    size_t n=strnlen(chars,available);
    NSString *name=[[NSString alloc] initWithBytes:chars length:n encoding:NSUTF8StringEncoding];
    if (!name.length) return nil;
    NSString *safe=[[name componentsSeparatedByCharactersInSet:NSCharacterSet.controlCharacterSet] componentsJoinedByString:@" "];
    return [safe stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
static AMProcess *AMRow(int pid) {
    AMProcess *row=[AMProcess new];
    row.pid=pid;
    row.name=@"名称不可读";
    return row;
}
NSArray<AMProcess *> *AMMergeProcesses(AMProcess *own, NSArray<AMProcess *> *bsd,
                                     NSArray<NSNumber *> *listed, BOOL *truncated) {
    NSMutableDictionary<NSNumber *,AMProcess *> *unique=[NSMutableDictionary dictionary];
    unique[@(own.pid)]=own;
    for (AMProcess *row in bsd) {
        if (row.pid<=0 || row.pid==own.pid) continue;
        NSNumber *key=@(row.pid);
        AMProcess *existing=unique[key];
        if (existing) {
            if (!existing.nameKnown && row.nameKnown) unique[key]=row;
            continue;
        }
        if (unique.count>=AMMaxProcesses) { if(truncated)*truncated=YES; continue; }
        unique[key]=row;
    }
    for (NSNumber *pid in listed) {
        if (pid.longLongValue<=0 || pid.longLongValue>INT_MAX || unique[pid]) continue;
        if (unique.count>=AMMaxProcesses) { if(truncated)*truncated=YES; continue; }
        unique[pid]=AMRow(pid.intValue);
    }
    NSMutableArray *rows=[NSMutableArray arrayWithObject:own];
    for (NSNumber *pid in [[unique allKeys] sortedArrayUsingSelector:@selector(compare:)])
        if (pid.intValue!=own.pid) [rows addObject:unique[pid]];
    return rows;
}
#if !TARGET_OS_SIMULATOR
#if defined(KERN_PROC_ALL)
static int AMBSDList(void *context,void *buffer,size_t *bytes) {
    int query[]={CTL_KERN,KERN_PROC,KERN_PROC_ALL,0};
    return sysctl(query,4,buffer,bytes,NULL,0)==0 ? 0 : (errno?errno:EIO);
}
#endif
static int AMLibprocList(void *context,void *buffer,size_t *bytes) {
    AMPIDListSource fn=AMPIDListFunction();
    if (!fn) return ENOSYS;
    if (*bytes>INT_MAX) return EOVERFLOW;
    errno=0;
    // XNU proc_info.h: PROC_ALL_PIDS == 1. A zero-byte success has errno=0.
    int n=fn(1U,0U,buffer,buffer?(int)*bytes:0);
    if (n<0 || (n==0 && errno)) return errno?errno:EIO;
    *bytes=(size_t)n;
    return 0;
}
#endif

typedef struct { BOOL stopped; AMListState state; int error; } AMListCache;
static AMListResult AMCachedList(AMListCache *cache, AMListReader reader, size_t size,size_t maxBytes) {
    if (cache->stopped) return (AMListResult){.state=cache->state,.error=cache->error};
    AMListResult r=AMReadList(reader,NULL,size,maxBytes);
    if (r.state==AMListDenied || r.state==AMListUnavailable)
        *cache=(AMListCache){YES,r.state,r.error};
    return r;
}
static NSString *AMListDescription(AMListResult r,NSUInteger uniqueCount) {
    switch(r.state) {
        case AMListRead:
        case AMListEmpty: return [NSString stringWithFormat:@"成功 · %lu 个 PID%@",(unsigned long)uniqueCount,uniqueCount==0?@"（空列表）":@""];
        case AMListDenied: return [NSString stringWithFormat:@"访问被拒 · errno %d",r.error];
        case AMListLimited: return [NSString stringWithFormat:@"容量/重试上限 · %lu 个 PID",(unsigned long)uniqueCount];
        case AMListError: return [NSString stringWithFormat:@"读取失败 · errno %d",r.error];
        default: return @"平台接口不可用";
    }
}
static NSArray<AMProcess *> *AMVisibleRows(AMFrame *frame,AMListCache *bsdCache,AMListCache *libCache) {
    AMProcess *mine=AMRow(getpid());
    mine.own=YES; mine.name=@"活动监视器"; mine.nameKnown=YES;
    frame.own=mine;
    frame.scope=@"仅本应用";
    frame.limited=YES;
#if TARGET_OS_SIMULATOR
    // A simulator can expose its Mac host. Never enumerate host processes.
    frame.scope=@"模拟器 · 仅本应用";
    frame.listDiagnostics=@"模拟器：避免把 Mac 宿主进程误当作 iPhone 进程，实时列表只显示应用自身。";
    return @[mine];
#else
    NSMutableArray<AMProcess *> *bsd=[NSMutableArray array];
    NSMutableArray<NSNumber *> *listed=[NSMutableArray array];
    NSMutableSet<NSNumber *> *bsdIDs=[NSMutableSet set];
#if defined(KERN_PROC_ALL)
    AMListResult first=AMCachedList(bsdCache,AMBSDList,sizeof(struct kinfo_proc),16U*1024U*1024U);
    const struct kinfo_proc *items=first.records;
    for(size_t i=0;i<first.count;i++) {
        const struct extern_proc *kp=&items[i].kp_proc;
        if(kp->p_pid<=0) continue;
        NSNumber *pid=@(kp->p_pid);
        if([bsdIDs containsObject:pid]) continue;
        [bsdIDs addObject:pid];
        if(kp->p_pid==mine.pid) continue;
        AMProcess *row=AMRow(kp->p_pid);
        row.listBirth=AMMicros(kp->p_starttime);
        NSString *name=AMName(kp->p_comm,sizeof(kp->p_comm));
        if(name.length) { row.name=name; row.nameKnown=YES; }
        if(bsd.count<AMMaxProcesses) [bsd addObject:row];
        else frame.truncated=YES;
    }
#else
    AMListResult first={.state=AMListUnavailable};
#endif
    AMListResult second=AMCachedList(libCache,AMLibprocList,sizeof(int32_t),sizeof(int32_t)*AMMaxProcesses);
    size_t n=AMUniquePIDs(second.records,second.count);
    int32_t *pids=second.records;
    for(size_t i=0;i<n;i++) [listed addObject:@(pids[i])];
    BOOL capped=frame.truncated || first.state==AMListLimited || second.state==AMListLimited;
    NSArray<AMProcess *> *rows=AMMergeProcesses(mine,bsd,listed,&capped);
    frame.truncated=capped;
    AMNameSource nameFn=AMNameFunction();
    for(AMProcess *row in rows) {
        if(row.nameKnown || !nameFn) continue;
        char name[128]={0};
        if(nameFn(row.pid,name,sizeof(name))>0) {
            NSString *value=AMName(name,sizeof(name));
            if(value.length) { row.name=value; row.nameKnown=YES; }
        }
    }
    frame.limited=rows.count<=1;
    if(!frame.limited) frame.scope=capped?@"可见进程（达到上限）":@"系统允许可见";
    frame.listDiagnostics=[NSString stringWithFormat:@"sysctl：%@\nlibproc：%@\n两次独立读取已按 PID 合并，不代表权限外的进程也能列出。%@",
        AMListDescription(first,bsdIDs.count),AMListDescription(second,n),capped?@"\n已达到容量上限，可能有遗漏。":@""];
    AMFreeList(&first); AMFreeList(&second);
    return rows;
#endif
}
@implementation AMSampler {
    AMTicks _ticks;
    AMListCache _bsdCache,_libCache;
    NSDictionary<NSNumber *,NSValue *> *_previous;
    NSDictionary<NSString *,NSArray<NSNumber *> *> *_interfaces;
    double _networkTime;
}
- (void)reset {
    _ticks = (AMTicks){0};
    _bsdCache=(AMListCache){0}; _libCache=(AMListCache){0};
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

    NSArray<AMProcess *> *rows = AMVisibleRows(frame,&_bsdCache,&_libCache);
    NSMutableDictionary<NSNumber *,NSValue *> *next = [NSMutableDictionary dictionaryWithCapacity:rows.count];
    for (AMProcess *row in rows) {
        if(row.nameKnown) frame.named++;
        AMCounters cur;
        BOOL cached=AMReadCounters(row,&cur);
        if(row.resourceState==AMResourceRead || row.resourceState==AMResourceOwn) frame.resources++;
        if(row.resourceState==AMResourceDenied) frame.deniedResources++;
        if(row.resourceState==AMResourceGone) frame.goneResources++;
        if (!cached) continue;
        if (cur.rich && cur.birth) row.birth=cur.birth;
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

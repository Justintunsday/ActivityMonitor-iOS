#import <Foundation/Foundation.h>
#import "AMSampler.h"
#import "AMJetsam.h"
#import <math.h>
#import <stdio.h>

static AMProcess *Find(AMFrame *f,int pid) {
    for(AMProcess *p in f.processes) if(p.pid==pid) return p;
    return nil;
}
static AMProcess *Row(int pid,NSString *name) {
    AMProcess *p=[AMProcess new];p.pid=pid;p.name=name;p.nameKnown=name.length>0;return p;
}
static NSData *UTF8(NSString *text) { return [text dataUsingEncoding:NSUTF8StringEncoding]; }

static void TestMerge(void) {
    AMProcess *mine=Row(123,@"fixture"); mine.own=YES;
    AMProcess *known=Row(456,@"fixture-two"); known.listBirth=100;
    BOOL limit=NO;
    NSArray<AMProcess *> *rows=AMMergeProcesses(mine,@[Row(0,@"zero"),known,known],@[@123,@456,@789,@789,@0,@(-1)],&limit);
    NSCAssert(!limit && rows.count==3 && rows[0]==mine && rows[1]==known && rows[2].pid==789,@"union");
    NSCAssert(!rows[2].nameKnown && isnan(rows[2].cpu) && isnan(rows[2].footprint),@"PID only is not fabricated");
    AMProcess *same=Row(456,@"changed");same.listBirth=100;NSCAssert(AMSameProcess(known,same),@"stable BSD identity");
    same.listBirth=101;NSCAssert(!AMSameProcess(known,same),@"PID reuse");
    same.listBirth=0;NSCAssert(!AMSameProcess(known,same),@"missing identity");
    same.birth=102;known.birth=103;NSCAssert(!AMSameProcess(known,same),@"Mach identity mismatch");
    NSMutableArray *pids=[NSMutableArray array];
    for(int i=2000;i<6200;i++) [pids addObject:@(i)];
    rows=AMMergeProcesses(mine,@[],pids,&limit);
    NSCAssert(rows.count==4201 && !limit,@"more than 2048 rows");
    for(int i=6200;i<11000;i++) [pids addObject:@(i)];
    rows=AMMergeProcesses(mine,@[],pids,&limit);
    NSCAssert(rows.count==AMMaxProcesses && limit,@"explicit cap");
    puts("PASS: merge, PID-only rows, process identity and 8192-entry bound");
}

static void TestJetsam(void) {
    NSError *error=nil;
    // Invented test data. No real device log or unrelated process names.
    NSString *body=@"{\"date\":\"2027-01-01T01:02:03+08:00\",\"memoryStatus\":{\"pageSize\":16384},"
                    "\"processes\":[{\"name\":\"fixture small\",\"pid\":11,\"rpages\":2},"
                    "{\"name\":\"fixture large\",\"pid\":22,\"rpages\":100},"
                    "{\"name\":\"pid absent\",\"rpages\":1},{\"pid\":55},{\"name\":\"bools\",\"pid\":true,\"rpages\":false},"
                    "{\"name\":\"invalid count\",\"rpages\":-1},null]}";
    NSData *data=UTF8([@"{\"bug_type\":\"298\",\"timestamp\":\"2027-01-01T01:00:00+08:00\"}\n" stringByAppendingString:body]);
    AMJetsamReport *r=AMParseJetsam(data,&error);
    NSCAssert(r && !error && r.entries.count==6 && r.skipped==1,@"two-object IPS structure");
    NSCAssert(r.entries.firstObject.pid.intValue==22 && r.entries.firstObject.bytes.unsignedLongLongValue==1638400,@"pages multiplied and sorted");
    NSCAssert([r.recordedTime isEqualToString:@"2027-01-01T01:02:03+08:00"],@"report date");
    NSCAssert(AMFilterJetsam(r.entries,@" 22 ").count==1 && AMFilterJetsam(r.entries,@"FIXTURE").count==2,@"filter name and PID");
    r=AMParseJetsam(UTF8(@" {\"bug_type\":298,\"processes\":[{\"name\":\"x\",\"rpages\":10}]}"),&error);
    NSCAssert(r && !r.pageSize && r.entries[0].pages.intValue==10 && !r.entries[0].bytes,@"missing page size not fabricated");
    r=AMParseJetsam(UTF8(@" {\"bug_type\":298,\"processes\":[{\"name\":\"x\",\"rpages\":9007199254740991}],\"memoryStatus\":{\"pageSize\":65536}}"),&error);
    NSCAssert(r && !r.entries[0].bytes,@"overflow");
    r=AMParseJetsam(UTF8(@" {\"processes\":[{\"name\":\"x\"}]}"),&error);
    NSCAssert(!r && error,@"wrong report type");
    r=AMParseJetsam([NSMutableData dataWithLength:AMJetsamMaxBytes+1],&error);
    NSCAssert(!r && error,@"oversize");
    NSURL *file=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"am-%@.ips",NSUUID.UUID.UUIDString]]];
    NSCAssert([data writeToURL:file options:0 error:NULL],@"test file");
    error=nil;r=AMLoadJetsam(file,&error);
    NSCAssert(r && !error && r.entries.count==6,@"same URL reader as document picker");
    [NSFileManager.defaultManager removeItemAtURL:file error:NULL];
    puts("PASS: Jetsam metadata/body, byte conversion, unknown PID/pages, report date, filtering, malformed/oversize reports, and selected-file reader");
}
static void TestLive(void) {
    // Observe only our own short-lived test children; never print the host list.
    NSTask *first=[NSTask new],*second=[NSTask new];
    for(NSTask *child in @[first,second]) {
        child.executableURL=[NSURL fileURLWithPath:@"/bin/sleep"];
        child.arguments=@[@"5"];
        NSError *error=nil; BOOL ok=[child launchAndReturnError:&error];
        NSCAssert(ok,@"could not start owned test child");
    }
    AMSampler *sampler=[AMSampler new];
    AMFrame *frame=[sampler sample];
    AMProcess *one=Find(frame,first.processIdentifier),*two=Find(frame,second.processIdentifier);
    NSCAssert(one && two && one.nameKnown && two.nameKnown,@"authorized host process inventory must include own children");
    NSCAssert([one.name containsString:@"sleep"] && [two.name containsString:@"sleep"],@"names for test children");
    NSCAssert(frame.listDiagnostics.length>0 && frame.processes.count>=3,@"diagnostic summary");
    [first waitUntilExit]; [second waitUntilExit]; // natural exit, no process control in app.
    AMFrame *after=[sampler sample];
    AMProcess *left=Find(after,first.processIdentifier),*right=Find(after,second.processIdentifier);
    NSCAssert(!left || !AMSameProcess(left,one),@"child removed or PID reused");
    NSCAssert(!right || !AMSameProcess(right,two),@"child removed or PID reused");
    puts("PASS: real Mac inventory observed own two child PIDs and names, then natural exits (not an iPhone permission test)");
}
int main(void) {
    @autoreleasepool { TestMerge(); TestJetsam(); TestLive(); }
    return 0;
}

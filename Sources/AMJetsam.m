#import "AMJetsam.h"
#import <CoreFoundation/CoreFoundation.h>
#import <math.h>
#import <stdint.h>
#import <limits.h>

const NSUInteger AMJetsamMaxBytes=8U*1024U*1024U;
static const NSUInteger AMJetsamMaxEntries=8192;
@implementation AMJetsamEntry
@end
@implementation AMJetsamReport
@end

static AMJetsamReport *AMJetFail(NSError **error,NSString *message) {
    if(error) *error=[NSError errorWithDomain:@"ActivityMonitor.Jetsam" code:1
                       userInfo:@{NSLocalizedDescriptionKey:message}];
    return nil;
}
static NSDictionary *AMDictionary(id value) {
    return [value isKindOfClass:NSDictionary.class]?value:nil;
}
static NSString *AMCleanString(id value,NSUInteger maxLength) {
    if(![value isKindOfClass:NSString.class] || ![value length]) return nil;
    NSString *s=value;
    if(s.length>maxLength) {
        // Do not split a surrogate pair in a process name or timestamp.
        NSRange last=[s rangeOfComposedCharacterSequenceAtIndex:maxLength-1];
        s=[s substringToIndex:last.location+last.length<=maxLength?maxLength:last.location];
    }
    s=[[s componentsSeparatedByCharactersInSet:NSCharacterSet.controlCharacterSet] componentsJoinedByString:@" "];
    s=[s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return s.length?s:nil;
}
static NSNumber *AMUInt(id value,uint64_t maximum) {
    if(![value isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)value)==CFBooleanGetTypeID()) return nil;
    double d=[value doubleValue];
    if(!isfinite(d) || d<0 || d>9007199254740991.0 || d>(double)maximum || floor(d)!=d) return nil;
    return @((uint64_t)d);
}
static NSNumber *AMPageSize(id value) {
    NSNumber *n=AMUInt(value,65536);
    uint64_t v=n.unsignedLongLongValue;
    return v>=1024 && !(v&(v-1)) ? n:nil;
}
static NSDictionary *AMJSON(NSData *data) {
    @try {
        return AMDictionary([NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]);
    } @catch(NSException *exception) {
        return nil;
    }
}
AMJetsamReport *AMParseJetsam(NSData *data,NSError **error) {
    if(!data.length || data.length>AMJetsamMaxBytes)
        return AMJetFail(error,@"报告为空或超过 8 MB 限制。");
    const uint8_t *bytes=data.bytes;
    if(data.length>=3 && bytes[0]==0xef && bytes[1]==0xbb && bytes[2]==0xbf)
        data=[data subdataWithRange:NSMakeRange(3,data.length-3)];
    NSDictionary *body=AMJSON(data),*header=nil;
    if(!body || ![body[@"processes"] isKindOfClass:NSArray.class]) {
        // The .ips container may have a separate JSON metadata object on line one.
        const uint8_t *p=data.bytes;
        NSUInteger nl=NSNotFound,scan=MIN(data.length,(NSUInteger)65536);
        for(NSUInteger i=0;i<scan;i++) if(p[i]=='\n') { nl=i; break; }
        if(nl==NSNotFound || nl+1>=data.length)
            return AMJetFail(error,@"无法解析 JetsamEvent JSON 报告。");
        header=AMJSON([data subdataWithRange:NSMakeRange(0,nl)]);
        if(!header) return AMJetFail(error,@"报告头格式无效。");
        body=AMJSON([data subdataWithRange:NSMakeRange(nl+1,data.length-nl-1)]);
    }
    NSArray *processes=[body[@"processes"] isKindOfClass:NSArray.class]?body[@"processes"]:nil;
    NSDictionary *memory=AMDictionary(body[@"memoryStatus"]);
    id bug=header[@"bug_type"]?:body[@"bug_type"];
    BOOL marker=[bug isKindOfClass:NSString.class]?[bug isEqualToString:@"298"]:
        ([AMUInt(bug,298) unsignedLongLongValue]==298);
    if(!body || !processes || (!memory && !marker && !AMPageSize(body[@"pageSize"])))
        return AMJetFail(error,@"不是可识别的 JetsamEvent 进程快照。请从系统分析数据中选择 JetsamEvent 文件。");
    AMJetsamReport *report=[AMJetsamReport new];
    report.recordedTime=AMCleanString(body[@"date"],96) ?: AMCleanString(header[@"timestamp"],96);
    if(!report.recordedTime.length) report.recordedTime=@"报告未提供时间";
    report.pageSize=AMPageSize(memory[@"pageSize"])?:AMPageSize(body[@"pageSize"]);
    NSMutableArray<AMJetsamEntry *> *rows=[NSMutableArray arrayWithCapacity:MIN(processes.count,AMJetsamMaxEntries)];
    for(id item in processes) {
        NSDictionary *row=AMDictionary(item);
        NSString *name=AMCleanString(row[@"name"],160);
        NSNumber *pid=AMUInt(row[@"pid"],INT_MAX);
        if(!name.length && !pid) { report.skipped++; continue; }
        if(rows.count>=AMJetsamMaxEntries) { report.omitted=processes.count-rows.count-report.skipped; break; }
        NSNumber *pages=AMUInt(row[@"rpages"],UINT64_MAX);
        AMJetsamEntry *entry=[AMJetsamEntry new];
        entry.name=name.length?name:@"名称缺失";
        entry.pid=pid; entry.pages=pages;
        uint64_t pageSize=report.pageSize.unsignedLongLongValue;
        if(pages && pageSize && pages.unsignedLongLongValue<=UINT64_MAX/pageSize)
            entry.bytes=@(pages.unsignedLongLongValue*pageSize);
        [rows addObject:entry];
    }
    if(!rows.count) return AMJetFail(error,@"有报告头，但没有可读取的进程记录。");
    [rows sortUsingComparator:^NSComparisonResult(AMJetsamEntry *a,AMJetsamEntry *b) {
        if(a.pages && b.pages) {
            NSComparisonResult result=[b.pages compare:a.pages]; if(result!=NSOrderedSame) return result;
        } else if(a.pages||b.pages) return a.pages?NSOrderedAscending:NSOrderedDescending;
        NSComparisonResult names=[a.name localizedCaseInsensitiveCompare:b.name];
        if(names!=NSOrderedSame) return names;
        return [(a.pid?:@(-1)) compare:(b.pid?:@(-1))];
    }];
    report.entries=rows;
    return report;
}
AMJetsamReport *AMLoadJetsam(NSURL *file,NSError **error) {
    if(!file.isFileURL) return AMJetFail(error,@"请选择本地文件。");
    BOOL accessed=[file startAccessingSecurityScopedResource];
    __block AMJetsamReport *report=nil;
    __block NSError *readError=nil;
    NSError *coordinateError=nil;
    NSFileCoordinator *coordinator=[[NSFileCoordinator alloc] initWithFilePresenter:nil];
    [coordinator coordinateReadingItemAtURL:file options:0 error:&coordinateError byAccessor:^(NSURL *url) {
        NSNumber *regular=nil;
        NSError *localError=nil;
        [url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:&localError];
        if(!regular.boolValue) { AMJetFail(&localError,@"选择的项目不是普通文件。"); readError=localError; return; }
        localError=nil;
        NSNumber *length=nil;
        [url getResourceValue:&length forKey:NSURLFileSizeKey error:NULL];
        if(length.unsignedLongLongValue>AMJetsamMaxBytes) {
            AMJetFail(&localError,@"文件超过 8 MB 读取上限。"); readError=localError; return;
        }
        NSInputStream *input=[NSInputStream inputStreamWithURL:url]; [input open];
        NSMutableData *data=[NSMutableData data];
        uint8_t buffer[16384]; NSInteger n;
        while((n=[input read:buffer maxLength:sizeof(buffer)])>0) {
            if((NSUInteger)n>AMJetsamMaxBytes-data.length) {
                AMJetFail(&localError,@"文件超过 8 MB 读取上限。"); break;
            }
            [data appendBytes:buffer length:(NSUInteger)n];
        }
        if(n<0) localError=input.streamError?:[NSError errorWithDomain:@"ActivityMonitor.Jetsam" code:2 userInfo:@{NSLocalizedDescriptionKey:@"无法读取该文件。"}];
        [input close];
        if(!localError) report=AMParseJetsam(data,&localError);
        readError=localError;
    }];
    if(accessed) [file stopAccessingSecurityScopedResource];
    if(!report && error) *error=coordinateError?:readError?:[NSError errorWithDomain:@"ActivityMonitor.Jetsam" code:3 userInfo:@{NSLocalizedDescriptionKey:@"无法访问所选报告。"}];
    return report;
}
NSArray<AMJetsamEntry *> *AMFilterJetsam(NSArray<AMJetsamEntry *> *entries,NSString *query) {
    NSString *q=[query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if(!q.length) return entries;
    NSMutableArray *matches=[NSMutableArray array];
    for(AMJetsamEntry *entry in entries)
        if([entry.name localizedCaseInsensitiveContainsString:q] || [entry.pid.stringValue containsString:q]) [matches addObject:entry];
    return matches;
}

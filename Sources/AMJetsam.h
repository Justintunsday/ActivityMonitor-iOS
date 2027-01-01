#import <Foundation/Foundation.h>

extern const NSUInteger AMJetsamMaxBytes;
@interface AMJetsamEntry : NSObject
@property(nonatomic,copy) NSString *name;
@property(nonatomic,strong) NSNumber *pid, *pages, *bytes; // nil means absent
@end
@interface AMJetsamReport : NSObject
@property(nonatomic,copy) NSString *recordedTime;
@property(nonatomic,strong) NSNumber *pageSize; // nil means unknown
@property(nonatomic,copy) NSArray<AMJetsamEntry *> *entries;
@property(nonatomic) NSUInteger skipped, omitted;
@end
// Pure parser, called only for the file the user selects. Never sends or stores the report.
AMJetsamReport *AMParseJetsam(NSData *data,NSError **error);
AMJetsamReport *AMLoadJetsam(NSURL *file,NSError **error);
NSArray<AMJetsamEntry *> *AMFilterJetsam(NSArray<AMJetsamEntry *> *entries,NSString *query);

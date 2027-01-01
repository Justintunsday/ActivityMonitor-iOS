#import <UIKit/UIKit.h>
#import "AMJetsam.h"
@interface AMSnapshotController : UITableViewController <UISearchResultsUpdating>
- (instancetype)initWithFile:(NSURL *)file;
@property(nonatomic,readonly) AMJetsamReport *report;
@property(nonatomic,readonly) NSArray<AMJetsamEntry *> *visibleRows;
@property(nonatomic,readonly) BOOL loading;
@property(nonatomic,copy) void (^onExit)(void);
@end

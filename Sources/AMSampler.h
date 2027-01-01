#import <Foundation/Foundation.h>
#import "AMMetrics.h"
#import "AMProcessList.h"

typedef NS_ENUM(NSInteger, AMResourceState) {
    AMResourceUnavailable, AMResourceRead, AMResourceOwn, AMResourceDenied, AMResourceGone, AMResourceError
};

// Immutable after delivery to the main queue. NAN denotes missing numeric data.
@interface AMProcess : NSObject
@property(nonatomic,copy) NSString *name;
@property(nonatomic) int pid;
@property(nonatomic) uint64_t birth, listBirth; // Mach counter start; BSD wall-clock start are kept separate.
@property(nonatomic) AMResourceState resourceState;
@property(nonatomic) int resourceError;
@property(nonatomic) BOOL nameKnown;
@property(nonatomic) double cpu, footprint, readRate, writeRate, wakeRate;
@property(nonatomic) BOOL own;
@end

@interface AMFrame : NSObject
@property(nonatomic,copy) NSArray<AMProcess *> *processes;
@property(nonatomic,strong) AMProcess *own;
@property(nonatomic,copy) NSString *scope;
@property(nonatomic) AMLoad load;
@property(nonatomic) double freePagesBytes, physicalMemory, networkIn, networkOut, battery, timestamp;
@property(nonatomic,copy) NSArray<NSNumber *> *coreBusy;
@property(nonatomic) NSInteger batteryState;
@property(nonatomic) BOOL limited, truncated;
@property(nonatomic) NSUInteger named, resources, deniedResources, goneResources;
@property(nonatomic,copy) NSString *listDiagnostics;
@end

NSString *AMResourceDescription(AMProcess *row);
BOOL AMSameProcess(AMProcess *a, AMProcess *b);
// Union the two permitted snapshots without reintroducing PID 0 or duplicates.
NSArray<AMProcess *> *AMMergeProcesses(AMProcess *own, NSArray<AMProcess *> *bsd,
                                     NSArray<NSNumber *> *listed, BOOL *truncated);

@interface AMSampler : NSObject
// Confine these calls to one serial queue.
- (AMFrame *)sample;
- (void)reset;
@end

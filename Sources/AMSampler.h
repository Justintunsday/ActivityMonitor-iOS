#import <Foundation/Foundation.h>
#import "AMMetrics.h"

// Immutable after delivery to the main queue. NAN denotes missing numeric data.
@interface AMProcess : NSObject
@property(nonatomic,copy) NSString *name;
@property(nonatomic) int pid;
@property(nonatomic) uint64_t birth;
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
@property(nonatomic) BOOL limited;
@end

@interface AMSampler : NSObject
// Confine these calls to one serial queue.
- (AMFrame *)sample;
- (void)reset;
@end

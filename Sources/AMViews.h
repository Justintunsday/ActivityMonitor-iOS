#import <UIKit/UIKit.h>
#import "AMSampler.h"

typedef NS_ENUM(NSInteger, AMPage) { AMCPU, AMMemory, AMEnergy, AMDisk, AMNetwork };
NSString *AMBytes(double value);
NSString *AMPercent(double value);
NSString *AMSpeed(double value);
NSString *AMWakeups(double value);
NSString *AMScope(AMFrame *frame, AMPage page);
NSString *AMThermal(void);

@interface AMDashboard : UIView
@property(nonatomic,readonly) UISegmentedControl *tabs;
@property(nonatomic,readonly) UIButton *coreToggle;
@property(nonatomic,readonly) CGFloat preferredHeight;
@property(nonatomic,readonly) BOOL coresExpanded;
- (void)toggleCores;
- (void)append:(AMFrame *)frame;
- (void)markGap;
- (void)display:(AMFrame *)frame paused:(BOOL)paused interval:(double)seconds;
@end

@interface AMProcessCell : UITableViewCell
- (void)display:(AMProcess *)row page:(AMPage)page;
@end

@interface AMDetails : UITableViewController
@property(nonatomic, strong) AMProcess *process;
- (void)receiveFrame:(AMFrame *)frame;
@end

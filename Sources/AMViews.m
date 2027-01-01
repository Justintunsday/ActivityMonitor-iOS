#import "AMViews.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <TargetConditionals.h>

NSString *AMBytes(double value) {
    if (!isfinite(value) || value<0) return @"—";
    static const char *units[] = {"B","KB","MB","GB","TB"};
    unsigned index = 0;
    while (value >= 1000 && index < 4) { value /= 1000; index++; }
    return [NSString stringWithFormat:(index && value<100) ? @"%.1f %s" : @"%.0f %s",value,units[index]];
}
NSString *AMSpeed(double v) {
    return isfinite(v) ? [AMBytes(v) stringByAppendingString:@"/s"] : @"—";
}
NSString *AMPercent(double v) {
    return isfinite(v) ? [NSString stringWithFormat:@"%.1f%%",v] : @"—";
}
NSString *AMWakeups(double v) {
    return isfinite(v) ? [NSString stringWithFormat:@"%.1f/s",v] : @"—";
}
NSString *AMThermal(void) {
    switch (NSProcessInfo.processInfo.thermalState) {
        case NSProcessInfoThermalStateNominal: return @"正常";
        case NSProcessInfoThermalStateFair: return @"温热";
        case NSProcessInfoThermalStateSerious: return @"较高";
        case NSProcessInfoThermalStateCritical: return @"过高";
        default: return @"未知";
    }
}
NSString *AMScope(AMFrame *frame, AMPage page) {
    if (!frame) return @"正在采样…";
    switch (page) {
        case AMCPU:
#if TARGET_OS_SIMULATOR
            return @"模拟器宿主 CPU";
#else
            return frame.coreBusy.count ? [NSString stringWithFormat:@"整机 CPU · %lu 核",(unsigned long)frame.coreBusy.count] : @"整机 CPU 不可用";
#endif
        case AMMemory: return @"本应用内存占用";
        case AMEnergy: return @"设备电量";
        case AMDisk: return @"本应用磁盘读取";
        case AMNetwork:
#if TARGET_OS_SIMULATOR
            return @"模拟器宿主接口接收";
#else
            return @"设备网络接收";
#endif
    }
    return @"";
}

static UIColor *AMTeal(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:0.20 green:0.84 blue:0.74 alpha:1]
            : [UIColor colorWithRed:0.01 green:0.47 blue:0.42 alpha:1];
    }];
}

static UILabel *AMLabel(CGFloat size, UIFontWeight weight, UIColor *color, BOOL figures) {
    UILabel *label = [UILabel new];
    label.font = figures ? [UIFont monospacedDigitSystemFontOfSize:size weight:weight] :
                          [UIFont systemFontOfSize:size weight:weight];
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = .72;
    label.textColor = color;
    return label;
}

enum { AMHistory = 60 };
typedef struct { double first[5], second[5]; } AMPoint;
@interface AMChart : UIView
@property(nonatomic) AMPage page;
- (void)append:(AMPoint)point;
@end

@implementation AMChart {
    AMPoint _points[AMHistory];
    NSUInteger _count, _head;
}
- (void)append:(AMPoint)p {
    _points[_head] = p;
    _head = (_head + 1) % AMHistory;
    _count = MIN(_count+1,(NSUInteger)AMHistory);
    [self setNeedsDisplay];
}
- (double)value:(NSUInteger)index secondary:(BOOL)second {
    const AMPoint *p = &_points[(_head + AMHistory - _count + index) % AMHistory];
    return second ? p->second[_page] : p->first[_page];
}
- (void)drawRect:(CGRect)rect {
    CGRect box = CGRectInset(self.bounds, 4, 4);
    CGFloat w = box.size.width, h = box.size.height;
    if (w<1 || h<1) return;
    UIBezierPath *grid = [UIBezierPath bezierPath];
    grid.lineWidth = .5;
    for (int i=0; i<=3; i++) {
        CGFloat y = box.origin.y + i*h/3;
        [grid moveToPoint:CGPointMake(box.origin.x, y)];
        [grid addLineToPoint:CGPointMake(CGRectGetMaxX(box), y)];
    }
    [UIColor.separatorColor setStroke]; [grid stroke];
    BOOL percentage = _page==AMCPU || _page==AMEnergy;
    double maxValue = percentage ? 100 : 1;
    if (!percentage) {
        for (NSUInteger i=0; i<_count; i++)
            maxValue = fmax(maxValue, fmax([self value:i secondary:NO], [self value:i secondary:YES]));
        maxValue *= 1.10;
    }
    for (int series=1; series>=0; series--) {
        UIColor *color = series ? UIColor.systemOrangeColor : AMTeal();
        BOOL active = NO;
        UIBezierPath *path = [UIBezierPath bezierPath];
        path.lineWidth = 2;
        path.lineJoinStyle = kCGLineJoinRound;
        path.lineCapStyle = kCGLineCapRound;
        CGPoint last = CGPointZero;
        for (NSUInteger i=0; i<_count; i++) {
            double value = [self value:i secondary:series];
            if (!isfinite(value)) { active=NO; continue; }
            CGFloat x = CGRectGetMaxX(box) - (_count-1-i)*w/(AMHistory-1);
            CGFloat y = CGRectGetMaxY(box) - h*fmin(1,fmax(0,value/maxValue));
            last = CGPointMake(x,y);
            if (active) [path addLineToPoint:last]; else [path moveToPoint:last];
            active = YES;
        }
        [color setStroke]; [path stroke];
        if (active) {
            [color setFill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(last.x-2.8,last.y-2.8,5.6,5.6)] fill];
        }
    }
}
@end

// Logical indices only: do not infer capacity or efficiency clusters from their order.
@interface AMCoreMeter : UIView
- (void)showIndex:(NSUInteger)index busy:(double)value;
@end
@implementation AMCoreMeter {
    UILabel *_index, *_reading;
    UIProgressView *_bar;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self=[super initWithFrame:frame])) {
        _index = AMLabel(12,UIFontWeightMedium,UIColor.secondaryLabelColor,NO);
        _reading = AMLabel(12,UIFontWeightMedium,UIColor.labelColor,YES);
        _reading.textAlignment = NSTextAlignmentRight;
        _bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        _bar.progressTintColor = AMTeal();
        _bar.trackTintColor = UIColor.tertiarySystemFillColor;
        [self addSubview:_index]; [self addSubview:_bar]; [self addSubview:_reading];
        self.isAccessibilityElement = YES;
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width;
    _index.frame = CGRectMake(0,0,42,30);
    _bar.frame = CGRectMake(44,13,MAX(1,width-97),4);
    _reading.frame = CGRectMake(width-50,0,50,30);
}
- (void)showIndex:(NSUInteger)index busy:(double)value {
    _index.text = [NSString stringWithFormat:@"核心 %lu",(unsigned long)index+1];
    _reading.text = AMPercent(value);
    _bar.hidden = !isfinite(value);
    _bar.progress = isfinite(value) ? (float)(value/100.0) : 0;
    self.accessibilityLabel = _index.text;
    self.accessibilityValue = isfinite(value) ? _reading.text : @"样本不足";
}
@end

@implementation AMDashboard {
    UIView *_card;
    UILabel *_title, *_rate, *_value, *_left, *_right, *_caption;
    AMChart *_chart;
    UIView *_corePanel;
    UIImageView *_coreChevron;
    NSMutableArray<AMCoreMeter *> *_meters;
    NSArray<NSNumber *> *_busy;
    BOOL _chosen, _open;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self=[super initWithFrame:frame])) {
        self.backgroundColor = UIColor.systemGroupedBackgroundColor;
        _tabs = [[UISegmentedControl alloc] initWithItems:@[@"CPU",@"内存",@"能耗",@"磁盘",@"网络"]];
        _tabs.selectedSegmentIndex = 0;
        _tabs.accessibilityIdentifier = @"metrics";
        [self addSubview:_tabs];
        _card = [UIView new];
        _card.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
        _card.layer.cornerRadius = 17;
        _card.layer.cornerCurve = kCACornerCurveContinuous;
        [self addSubview:_card];
        _title = AMLabel(13,UIFontWeightMedium,UIColor.secondaryLabelColor,NO);
        _rate = AMLabel(12,UIFontWeightMedium,UIColor.secondaryLabelColor,NO);
        _rate.textAlignment = NSTextAlignmentRight;
        _value = AMLabel(31,UIFontWeightSemibold,UIColor.labelColor,YES);
        _value.accessibilityIdentifier = @"metric.value";
        _chart = [AMChart new];
        _chart.backgroundColor = UIColor.clearColor;
        _chart.opaque = NO;
        _chart.contentMode = UIViewContentModeRedraw;
        _left = AMLabel(13,UIFontWeightMedium,AMTeal(),YES);
        _right = AMLabel(13,UIFontWeightMedium,UIColor.secondaryLabelColor,YES);
        _right.textAlignment = NSTextAlignmentRight;
        for (UIView *v in @[_title,_rate,_value,_chart,_left,_right]) [_card addSubview:v];
        _caption = AMLabel(12,UIFontWeightRegular,UIColor.secondaryLabelColor,NO);
        _caption.numberOfLines = 2;
        [self addSubview:_caption];
        _meters = [NSMutableArray array];
        _corePanel = [UIView new];
        _corePanel.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
        _corePanel.layer.cornerRadius = 15;
        _corePanel.layer.cornerCurve = kCACornerCurveContinuous;
        _corePanel.hidden = YES;
        _coreToggle = [UIButton buttonWithType:UIButtonTypeSystem];
        _coreToggle.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        _coreToggle.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        _coreToggle.accessibilityIdentifier = @"cores.toggle";
        [_corePanel addSubview:_coreToggle];
        _coreChevron = [UIImageView new];
        _coreChevron.contentMode = UIViewContentModeScaleAspectFit;
        _coreChevron.tintColor = AMTeal();
        [_corePanel addSubview:_coreChevron];
        [self addSubview:_corePanel];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat full = self.bounds.size.width - 32, w = full - 28;
    _tabs.frame = CGRectMake(16,8,full,32);
    _card.frame = CGRectMake(16,52,full,135);
    _title.frame = CGRectMake(14,10,w*.54,20);
    _rate.frame = CGRectMake(14+w*.54,10,w*.46,20);
    _value.frame = CGRectMake(14,36,w*.45,60);
    _chart.frame = CGRectMake(18+w*.45,35,w*.55-4,61);
    _left.frame = CGRectMake(14,102,w*.53,22);
    _right.frame = CGRectMake(14+w*.53,102,w*.47,22);
    _caption.frame = CGRectMake(19,192,full-6,36);
    _corePanel.frame = CGRectMake(16,232,full,self.preferredHeight-232);
    _coreToggle.frame = CGRectMake(14,0,w,44);
    _coreChevron.frame = CGRectMake(full-30,14,16,16);
    CGFloat cellWidth = (w-18)/2;
    for (NSUInteger i=0; i<_meters.count; ++i) {
        _meters[i].frame = CGRectMake(14+(i%2)*(cellWidth+18),41+30*(i/2),cellWidth,30);
    }
}
- (BOOL)coresExpanded {
    return !_corePanel.hidden && (_chosen ? _open : _busy.count <= 8);
}
- (CGFloat)preferredHeight {
    if (_corePanel.hidden) return 232;
    return 232 + 44 + (self.coresExpanded ? 9 + ((_busy.count+1)/2)*30 : 0);
}
- (void)toggleCores {
    if (_corePanel.hidden) return;
    _open = !self.coresExpanded;
    _chosen = YES;
    [self updateCores];
}
- (void)updateCores {
    _corePanel.hidden = _tabs.selectedSegmentIndex != AMCPU || !_busy.count;
    if (_corePanel.hidden) return;
    BOOL open = self.coresExpanded;
    NSString *title = [NSString stringWithFormat:@"各核心负载 · %lu 核",(unsigned long)_busy.count];
    [_coreToggle setTitle:title forState:UIControlStateNormal];
    _coreToggle.accessibilityValue = open ? @"已展开" : @"已收起";
    _coreChevron.image = [UIImage systemImageNamed:open ? @"chevron.up" : @"chevron.down"];
    NSUInteger count = open ? _busy.count : 0;
    while (_meters.count < count) {
        AMCoreMeter *meter = [[AMCoreMeter alloc] initWithFrame:CGRectZero];
        [_meters addObject:meter];
        [_corePanel addSubview:meter];
    }
    for (NSUInteger i=0; i<_meters.count; ++i) {
        _meters[i].hidden = i>=count;
        if (i<count) [_meters[i] showIndex:i busy:_busy[i].doubleValue];
    }
    [self setNeedsLayout];
}
- (void)append:(AMFrame *)frame {
    AMPoint p = {{frame.load.user, frame.own.footprint, frame.battery, frame.own.readRate, frame.networkIn},
                 {frame.load.system, NAN, NAN, frame.own.writeRate, frame.networkOut}};
    [_chart append:p];
}
- (void)markGap {
    AMPoint p = {{NAN,NAN,NAN,NAN,NAN},{NAN,NAN,NAN,NAN,NAN}};
    [_chart append:p];
}
- (void)display:(AMFrame *)frame paused:(BOOL)paused interval:(double)seconds {
    AMPage page = (AMPage)_tabs.selectedSegmentIndex;
    _busy = frame.coreBusy;
    [self updateCores];
    _chart.page = page;
    [_chart setNeedsDisplay];
    _rate.text = paused ? @"已暂停" : [NSString stringWithFormat:@"每 %.0f 秒 · 最近 60 次",seconds];
    _title.text = AMScope(frame,page);
    _value.text = @"—"; _left.text = @""; _right.text = @""; _caption.text = @"";
    _right.textColor = (page==AMCPU || page==AMDisk || page==AMNetwork) ? UIColor.systemOrangeColor : UIColor.secondaryLabelColor;
    if (!frame) return;
    switch (page) {
        case AMCPU:
            _value.text = AMPercent(frame.load.busy);
            _left.text = [@"用户 " stringByAppendingString:AMPercent(frame.load.user)];
            _right.text = [@"系统 " stringByAppendingString:AMPercent(frame.load.system)];
            _caption.text = @"上图按所有核心合计 100% 计算。下方进程每占满一核计 100%，多线程可能超过 100%。";
            break;
        case AMMemory:
            _value.text = AMBytes(frame.own.footprint);
            _left.text = [@"物理内存 " stringByAppendingString:AMBytes(frame.physicalMemory)];
            _right.text = [@"空闲页 " stringByAppendingString:AMBytes(frame.freePagesBytes)];
            _caption.text = @"曲线只显示本应用的物理内存占用。空闲页不是全部可用内存，不含可回收缓存的估算。";
            break;
        case AMEnergy: {
            _value.text = isfinite(frame.battery) ? [NSString stringWithFormat:@"%.0f%%",frame.battery] : @"—";
            NSString *state = @"电池状态未知";
            if (frame.batteryState == UIDeviceBatteryStateCharging) state = @"正在充电";
            if (frame.batteryState == UIDeviceBatteryStateFull) state = @"已充满";
            if (frame.batteryState == UIDeviceBatteryStateUnplugged) state = @"使用电池";
            _left.text = NSProcessInfo.processInfo.lowPowerModeEnabled ? @"低电量模式" : state;
            _right.text = [@"温度状态 · " stringByAppendingString:AMThermal()];
            _caption.text = @"中断唤醒次数和 CPU 占用可供排查耗电，不是功率或系统给出的能耗评分。";
            break;
        }
        case AMDisk:
            _value.text = AMSpeed(frame.own.readRate);
            _left.text = [@"读取 " stringByAppendingString:AMSpeed(frame.own.readRate)];
            _right.text = [@"写入 " stringByAppendingString:AMSpeed(frame.own.writeRate)];
            _caption.text = @"曲线为本应用的磁盘读写速率，不是整机吞吐量。权限不足或刚开始采样时不显示数值。";
            break;
        case AMNetwork:
            _value.text = AMSpeed(frame.networkIn);
            _left.text = [@"接收 " stringByAppendingString:AMSpeed(frame.networkIn)];
            _right.text = [@"发送 " stringByAppendingString:AMSpeed(frame.networkOut)];
            _caption.text = @"统计可见的 en 和 pdp_ip 接口，不含隧道接口，不等于运营商计费。下表仍显示进程 CPU 和内存。";
            break;
    }
}
@end

@implementation AMProcessCell {
    UILabel *_name, *_pid, *_first, *_second;
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self=[super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        _name = AMLabel(15,UIFontWeightMedium,UIColor.labelColor,NO);
        _pid = AMLabel(11,UIFontWeightRegular,UIColor.secondaryLabelColor,YES);
        _first = AMLabel(14,UIFontWeightMedium,UIColor.labelColor,YES);
        _second = AMLabel(14,UIFontWeightMedium,UIColor.labelColor,YES);
        _first.textAlignment = _second.textAlignment = NSTextAlignmentRight;
        for (UILabel *v in @[_name,_pid,_first,_second]) [self.contentView addSubview:v];
        self.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
        self.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width-19;
    _name.frame = CGRectMake(18,6,w*.46,22);
    _pid.frame = CGRectMake(18,29,w*.46,16);
    _first.frame = CGRectMake(18+w*.46,8,w*.25,36);
    _second.frame = CGRectMake(18+w*.72,8,w*.28,36);
}
- (void)display:(AMProcess *)row page:(AMPage)page {
    _name.text = row.name;
    _name.textColor = row.own ? AMTeal() : row.nameKnown?UIColor.labelColor:UIColor.secondaryLabelColor;
    NSString *tag=row.own?@"  ·  本应用":row.resourceState==AMResourceDenied?@"  ·  指标被拒":
                  row.resourceState==AMResourceRead?@"":@"  ·  指标不可用";
    _pid.text = [NSString stringWithFormat:@"PID %d%@",row.pid,tag];
    _first.text = page==AMDisk ? AMSpeed(row.readRate) : AMPercent(row.cpu);
    _second.text = page==AMDisk ? AMSpeed(row.writeRate) : page==AMEnergy ? AMWakeups(row.wakeRate) : AMBytes(row.footprint);
    self.accessibilityLabel = [NSString stringWithFormat:@"%@，%@，%@ %@，%@ %@",row.name,_pid.text,
        page==AMDisk ? @"读取" : @"CPU",_first.text,
        page==AMDisk ? @"写入" : page==AMEnergy ? @"中断唤醒" : @"内存",_second.text];
}
@end

@implementation AMDetails {
    BOOL _missing, _identityUnknown;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = _process.name;
    self.view.accessibilityIdentifier = @"process.detail";
}
- (void)receiveFrame:(AMFrame *)frame {
    AMProcess *fresh = nil;
    _identityUnknown=NO;
    for (AMProcess *row in frame.processes) {
        if(row.pid!=_process.pid) continue;
        if(AMSameProcess(row,_process)) fresh=row;
        else _identityUnknown=YES;
        break;
    }
    _missing = fresh==nil;
    if (fresh) _process = fresh;
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section ? 5 : 2; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)section {
    return section ? (_missing ? (_identityUnknown?@"PID 身份无法再次确认":@"进程已退出或不再可见") : @"进程资源") : @"标识";
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)section {
    return section ? @"— 表示还没有足够的样本，或当前系统没有提供该指标。此监视器只读取统计信息，不能结束进程。" :
        [NSString stringWithFormat:@"资源状态：%@",_missing?@"无法确认当前进程":AMResourceDescription(_process)];
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"detail"];
    if (!c) c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"detail"];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    if (!ip.section) {
        c.textLabel.text = ip.row ? @"PID" : @"名称";
        c.detailTextLabel.text = ip.row ? @(_process.pid).stringValue : _process.name;
    } else {
        c.textLabel.text = @[@"CPU 占用",@"物理内存占用",@"中断唤醒",@"磁盘读取",@"磁盘写入"][ip.row];
        c.detailTextLabel.text = _missing ? @"—" : @[AMPercent(_process.cpu),AMBytes(_process.footprint),
            AMWakeups(_process.wakeRate),AMSpeed(_process.readRate),AMSpeed(_process.writeRate)][ip.row];
    }
    return c;
}
@end

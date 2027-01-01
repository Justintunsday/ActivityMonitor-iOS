#import "AMViews.h"
#import "AMSnapshot.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <TargetConditionals.h>
#import <math.h>

#if TARGET_OS_SIMULATOR && defined(AM_UI_TEST)
#define AM_SMOKE 1
#else
#define AM_SMOKE 0
#endif

@interface AMList : UITableViewController <UISearchBarDelegate, UIDocumentPickerDelegate, UINavigationControllerDelegate>
- (void)setForeground:(BOOL)value;
@end

@implementation AMList {
    AMDashboard *_dashboard;
    UISearchBar *_search;
    UIBarButtonItem *_pause, *_showSearch, *_options;
    AMFrame *_frame;
    AMSampler *_sampler;
    dispatch_queue_t _queue;
    NSTimer *_timer;
    NSArray<AMProcess *> *_rows;
    __weak AMDetails *_detail;
    BOOL _foreground, _paused, _ascending, _searching, _snapshotOpen;
    NSInteger _column;
    double _interval;
    NSUInteger _generation;
    UILabel *_count, *_foot;
    UIView *_headers, *_footer;
    UIButton *_snapshotButton;
    NSArray<UIButton *> *_buttons;
#if AM_SMOKE
    NSUInteger _received;
    BOOL _testing;
#endif
}

- (instancetype)init {
    if ((self=[super initWithStyle:UITableViewStylePlain])) {
        _queue = dispatch_queue_create("activity.metrics", dispatch_queue_attr_make_with_qos_class(
                                        DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
        _sampler = [AMSampler new];
        _interval = 2;
        _column = 1;
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"活动监视器";
    self.tableView.accessibilityIdentifier = @"activity.table";
    self.tableView.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.tableView.sectionHeaderTopPadding = 0;
    self.tableView.rowHeight = 52;
    self.tableView.estimatedRowHeight = 52;
    self.tableView.separatorInset = UIEdgeInsetsMake(0,18,0,0);
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self.tableView registerClass:AMProcessCell.class forCellReuseIdentifier:@"process"];
    _dashboard = [[AMDashboard alloc] initWithFrame:CGRectMake(0,0,self.tableView.bounds.size.width,232)];
    [_dashboard.tabs addTarget:self action:@selector(selectTab) forControlEvents:UIControlEventValueChanged];
    [_dashboard.coreToggle addTarget:self action:@selector(toggleCores) forControlEvents:UIControlEventTouchUpInside];
    self.tableView.tableHeaderView = _dashboard;
    _foot = [[UILabel alloc] initWithFrame:CGRectMake(0,0,self.tableView.bounds.size.width,63)];
    _foot.textAlignment = NSTextAlignmentCenter;
    _foot.numberOfLines = 3;
    _foot.font = [UIFont systemFontOfSize:12];
    _foot.textColor = UIColor.secondaryLabelColor;
    _foot.adjustsFontSizeToFitWidth = YES;
    _foot.minimumScaleFactor = .82;
    _foot.accessibilityIdentifier = @"scope.note";
    _footer=[[UIView alloc] initWithFrame:CGRectMake(0,0,self.tableView.bounds.size.width,112)];
    [_footer addSubview:_foot];
    _snapshotButton=[UIButton buttonWithType:UIButtonTypeSystem];
    _snapshotButton.titleLabel.font=[UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [_snapshotButton setTitle:@"导入离线 JetsamEvent…" forState:UIControlStateNormal];
    [_snapshotButton addTarget:self action:@selector(chooseSnapshot) forControlEvents:UIControlEventTouchUpInside];
    _snapshotButton.accessibilityIdentifier=@"jetsam.import";
    [_footer addSubview:_snapshotButton];
    self.tableView.tableFooterView = _footer;
    _search = [UISearchBar new];
    _search.delegate = self;
    _search.placeholder = @"进程名或 PID";
    _search.searchTextField.autocorrectionType = UITextAutocorrectionTypeNo;
    _search.searchTextField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _search.accessibilityIdentifier = @"process.search";
    _pause = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"pause.circle"]
              style:UIBarButtonItemStylePlain target:self action:@selector(togglePause)];
    _pause.accessibilityIdentifier = @"pause";
    _pause.accessibilityLabel = @"暂停采样";
    _showSearch = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"magnifyingglass"]
                   style:UIBarButtonItemStylePlain target:self action:@selector(toggleSearch)];
    _showSearch.accessibilityLabel = @"搜索进程";
    _options = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"] menu:nil];
    _options.accessibilityLabel = @"刷新频率和说明";
    self.navigationItem.leftBarButtonItem = _pause;
    self.navigationItem.rightBarButtonItems = @[_options,_showSearch];
    _headers = [UIView new];
    _headers.backgroundColor = UIColor.systemGroupedBackgroundColor;
    _count = [UILabel new];
    _count.textColor = UIColor.secondaryLabelColor;
    _count.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    _count.adjustsFontSizeToFitWidth = YES;
    _count.minimumScaleFactor = .7;
    [_headers addSubview:_count];
    NSMutableArray *buttons = [NSMutableArray array];
    for (int i=0; i<3; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.tag = i;
        b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
        b.titleLabel.minimumScaleFactor = .75;
        b.contentHorizontalAlignment = i ? UIControlContentHorizontalAlignmentRight : UIControlContentHorizontalAlignmentLeft;
        [b addTarget:self action:@selector(sort:) forControlEvents:UIControlEventTouchUpInside];
        [buttons addObject:b];
        [_headers addSubview:b];
    }
    _buttons = buttons;
    [self updateMenu];
    [self refresh];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSString *name in @[NSProcessInfoPowerStateDidChangeNotification,NSProcessInfoThermalStateDidChangeNotification]) {
        [center addObserver:self selector:@selector(powerChanged:) name:name object:nil];
    }
}
- (void)fitDashboard {
    CGFloat width = self.tableView.bounds.size.width, height = _dashboard.preferredHeight;
    if (width > 0 && (fabs(_dashboard.bounds.size.width - width)>.5 || fabs(_dashboard.bounds.size.height-height)>.5)) {
        _dashboard.frame = CGRectMake(0,0,width,height);
        self.tableView.tableHeaderView = _dashboard;
    }
}
- (void)toggleCores {
    [_dashboard toggleCores];
    [self fitDashboard];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self fitDashboard];
    CGFloat width = self.tableView.bounds.size.width;
    if(fabs(_footer.bounds.size.width-width)>.5) {
        _footer.frame=CGRectMake(0,0,width,112);
        self.tableView.tableFooterView=_footer;
    }
    _foot.frame=CGRectMake(14,0,MAX(1,width-28),66);
    _snapshotButton.frame=CGRectMake(14,66,MAX(1,width-28),44);
    CGFloat w = width - 51;
    _count.frame = CGRectMake(18,2,width-36,19);
    _buttons[0].frame = CGRectMake(18,18,w*.46,32);
    _buttons[1].frame = CGRectMake(18+w*.46,18,w*.25,32);
    _buttons[2].frame = CGRectMake(18+w*.72,18,w*.28,32);
}
- (void)powerChanged:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_foreground && !self->_paused) [self restart];
    });
}
- (double)effectiveInterval {
    return AMEffectiveInterval(_interval,NSProcessInfo.processInfo.lowPowerModeEnabled,
                               NSProcessInfo.processInfo.thermalState >= NSProcessInfoThermalStateSerious);
}
- (void)setIntervalChoice:(double)seconds {
    _interval = seconds;
    [self updateMenu];
    [self restart];
}
- (void)updateMenu {
    __weak AMList *weak = self;
    NSMutableArray *choices = [NSMutableArray array];
    for (NSNumber *n in @[@1,@2,@5,@10]) {
        UIAction *a = [UIAction actionWithTitle:[NSString stringWithFormat:@"每 %@ 秒",n] image:nil identifier:nil handler:^(UIAction *a) {
            [weak setIntervalChoice:n.doubleValue];
        }];
        a.state = n.doubleValue == _interval ? UIMenuElementStateOn : UIMenuElementStateOff;
        [choices addObject:a];
    }
    UIAction *about = [UIAction actionWithTitle:@"数据范围与节能" image:[UIImage systemImageNamed:@"info.circle"]
                       identifier:nil handler:^(UIAction *a) { [weak showAbout]; }];
    UIAction *diagnostic=[UIAction actionWithTitle:@"实时访问诊断" image:[UIImage systemImageNamed:@"checklist"]
        identifier:nil handler:^(UIAction *a){ [weak showDiagnostics]; }];
    UIAction *snapshot=[UIAction actionWithTitle:@"导入离线快照" image:[UIImage systemImageNamed:@"doc.text.magnifyingglass"]
        identifier:nil handler:^(UIAction *a){ [weak chooseSnapshot]; }];
    _options.menu = [UIMenu menuWithTitle:@"监视器" children:[choices arrayByAddingObjectsFromArray:@[diagnostic,snapshot,about]]];
}
- (void)showAbout {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"关于采样"
        message:@"只显示系统允许本应用读取的数据。安装方式不代表可以查看其他进程。进程名可能被系统截短。\n\n速率取前后两次有效样本的变化量，计数重置或数据缺失时显示 —。电池电量不是能耗评分。\n\n低电量模式最短 5 秒，设备过热最短 10 秒。离开前台立即停采。历史仅保存在内存中，不上传。" preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)showDiagnostics {
    AMFrame *frame=_frame;
    NSString *message=frame?[NSString stringWithFormat:@"%@\n\n显示 %lu 个进程（含自身）\n已读取名称 %lu；资源计数 %lu\n资源被拒 %lu；退出或不可见 %lu；其他缺失 %lu\n\n列表与各项资源权限独立。无权读取时保留 PID 和允许显示的短名，不伪造统计。",
        frame.listDiagnostics?:@"列表状态未知",(unsigned long)frame.processes.count,(unsigned long)frame.named,
        (unsigned long)frame.resources,(unsigned long)frame.deniedResources,(unsigned long)frame.goneResources,
        (unsigned long)(frame.processes.count-MIN(frame.processes.count,frame.resources+frame.deniedResources+frame.goneResources))]:
        @"尚未收到采样。请等待一次刷新。";
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"实时访问诊断" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)chooseSnapshot {
    if(_snapshotOpen || self.presentedViewController) return;
    UTType *ips=[UTType typeWithFilenameExtension:@"ips"];
    NSArray<UTType *> *types=ips?@[ips,UTTypeJSON,UTTypeData]:@[UTTypeJSON,UTTypeData];
    UIDocumentPickerViewController *picker=[[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:NO];
    picker.allowsMultipleSelection=NO; picker.delegate=self;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)resumeLiveIfReturned {
    if(!_snapshotOpen || self.navigationController.topViewController!=self) return;
    _snapshotOpen=NO;
    [self restart];   // also honors pause and foreground state; idempotent on multiple UIKit callbacks.
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self resumeLiveIfReturned];
}
- (void)navigationController:(UINavigationController *)navigationController
       didShowViewController:(UIViewController *)viewController animated:(BOOL)animated {
    // The navigation transition has committed, including after an interactive pop.
    // A cancelled swipe leaves the snapshot on top and does not resume live reads.
    if(viewController==self) [self resumeLiveIfReturned];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if(_snapshotOpen || !urls.firstObject) return;
    _snapshotOpen=YES;
    [self restart]; // No live background sampling while browsing an offline report.
    AMSnapshotController *snapshot=[[AMSnapshotController alloc] initWithFile:urls.firstObject];
    __weak AMList *weak=self;
    snapshot.onExit=^{ [weak resumeLiveIfReturned]; };
    [self.navigationController pushViewController:snapshot animated:!AM_SMOKE];
}
- (void)setForeground:(BOOL)value {
    if (_foreground == value) return;
    _foreground = value;
    [self loadViewIfNeeded];
    [self restart];
}
- (void)restart {
    _generation++;
    [_timer invalidate]; _timer = nil;
    BOOL running = _foreground && !_paused && !_snapshotOpen;
    UIDevice.currentDevice.batteryMonitoringEnabled = running;
    AMSampler *sampler = _sampler;
    dispatch_async(_queue, ^{ [sampler reset]; });
    [_dashboard markGap];
    [_dashboard display:_frame paused:(_paused || _snapshotOpen) interval:[self effectiveInterval]];
    if (running) [self poll];
}
// A one-shot timer scheduled after each response prevents a queue of stale samples.
- (void)poll {
    if (!_foreground || _paused || _snapshotOpen) return;
    NSUInteger token = _generation;
    AMSampler *sampler = _sampler;
    __weak AMList *weak = self;
    dispatch_async(_queue, ^{
        @autoreleasepool {
            AMFrame *frame = [sampler sample];
            dispatch_async(dispatch_get_main_queue(), ^{
                AMList *owner = weak;
                if (!owner || token != owner->_generation || owner->_paused || owner->_snapshotOpen || !owner->_foreground) return;
                float level = UIDevice.currentDevice.batteryLevel;
                frame.battery = level >= 0 && level <= 1 ? level*100.0 : NAN;
                frame.batteryState = UIDevice.currentDevice.batteryState;
                [owner deliver:frame];
                if (token != owner->_generation) return;
                double interval = [owner effectiveInterval];
                owner->_timer = [NSTimer timerWithTimeInterval:interval repeats:NO block:^(NSTimer *t) {
                    AMList *current = weak;
                    if (current && current->_generation == token) [current poll];
                }];
                owner->_timer.tolerance = interval*.15;
                [NSRunLoop.mainRunLoop addTimer:owner->_timer forMode:NSRunLoopCommonModes];
            });
        }
    });
}
- (void)deliver:(AMFrame *)frame {
    _frame = frame;
    [_dashboard append:frame];
    [_detail receiveFrame:frame];
    // Do not move the row under a finger while a user is interacting with the list.
    if (!self.tableView.tracking && !self.tableView.decelerating && !self.tableView.indexPathForSelectedRow) [self refresh];
#if AM_SMOKE
    if (++_received == 2 && [NSProcessInfo.processInfo.arguments containsObject:@"-AMSmoke"]) [self runSmoke];
#endif
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView { [self refresh]; }
- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    if (!decelerate) [self refresh];
}
- (void)togglePause {
    _paused = !_paused;
    _pause.image = [UIImage systemImageNamed:_paused ? @"play.circle" : @"pause.circle"];
    _pause.accessibilityLabel = _paused ? @"继续采样" : @"暂停采样";
    [self restart];
}
- (void)toggleSearch {
    _searching = !_searching;
    self.navigationItem.titleView = _searching ? _search : nil;
    if (_searching) {
        self.navigationItem.rightBarButtonItems = @[[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                     target:self action:@selector(toggleSearch)]];
        [_search becomeFirstResponder];
    } else {
        [_search resignFirstResponder];
        _search.text = @"";
        self.navigationItem.rightBarButtonItems = @[_options,_showSearch];
    }
    [self refresh];
}
- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText { [self refresh]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar { [searchBar resignFirstResponder]; }
- (void)selectTab {
    _column = _dashboard.tabs.selectedSegmentIndex == AMMemory ? 2 : 1;
    _ascending = NO;
    [self refresh];
}
- (void)sort:(UIButton *)b {
    _ascending = b.tag == _column ? !_ascending : b.tag==0;
    _column = b.tag;
    [self refresh];
}
- (void)refresh {
    if (!_dashboard) return;
    AMPage page = (AMPage)_dashboard.tabs.selectedSegmentIndex;
    [_dashboard display:_frame paused:(_paused || _snapshotOpen) interval:[self effectiveInterval]];
    [self fitDashboard];
    NSString *query = [_search.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableArray<AMProcess *> *filtered = [NSMutableArray array];
    for (AMProcess *p in _frame.processes) {
        if (!query.length || [p.name localizedCaseInsensitiveContainsString:query] || [@(p.pid).stringValue containsString:query])
            [filtered addObject:p];
    }
    NSInteger col = _column;
    BOOL ascending = _ascending;
    [filtered sortUsingComparator:^NSComparisonResult(AMProcess *a, AMProcess *b) {
        NSInteger cmp;
        if (!col) {
            cmp = [a.name localizedCaseInsensitiveCompare:b.name];
            if (!ascending) cmp = -cmp;
        } else if (col==1) cmp = page==AMDisk ? AMCompare(a.readRate,b.readRate,ascending) : AMCompare(a.cpu,b.cpu,ascending);
        else if (page==AMEnergy) cmp = AMCompare(a.wakeRate,b.wakeRate,ascending);
        else cmp = page==AMDisk ? AMCompare(a.writeRate,b.writeRate,ascending) : AMCompare(a.footprint,b.footprint,ascending);
        if (!cmp) cmp = (a.pid>b.pid)-(a.pid<b.pid);
        return (NSComparisonResult)cmp;
    }];
    _rows = filtered;
    _count.text = _frame ? [NSString stringWithFormat:@"%@  ·  %lu 个进程%@",_frame.scope,
                  (unsigned long)_rows.count,query.length ? @"匹配" : @""] : @"正在获取进程…";
    NSArray *names = @[@"进程名称",page==AMDisk ? @"读取" : @"CPU",page==AMDisk ? @"写入" : page==AMEnergy ? @"唤醒" : @"内存"];
    for (UIButton *b in _buttons) {
        NSString *suffix = b.tag==col ? (ascending?@" ↑":@" ↓") : @"";
        [b setTitle:[names[b.tag] stringByAppendingString:suffix] forState:UIControlStateNormal];
        b.tintColor = b.tag==col ? self.view.tintColor : UIColor.secondaryLabelColor;
    }
    if (!_frame) _foot.text = @"";
    else if (!_rows.count) _foot.text = @"没有匹配的进程，可尝试名称或 PID。";
    else if (_frame.limited) _foot.text = @"当前只显示活动监视器自身。\n打开 ⋯ → 实时访问诊断查看来源状态。";
    else _foot.text = [NSString stringWithFormat:@"实时：%lu 项有资源计数，%lu 项资源被拒。\n— 表示权限受限、样本不足或不可用。",
                     (unsigned long)_frame.resources,(unsigned long)_frame.deniedResources];
    [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section { return _rows.count; }
- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)section { return 52; }
- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)section { return _headers; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    AMProcessCell *cell = [tv dequeueReusableCellWithIdentifier:@"process" forIndexPath:ip];
    [cell display:_rows[ip.row] page:(AMPage)_dashboard.tabs.selectedSegmentIndex];
    return cell;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if ((NSUInteger)ip.row>=_rows.count) return;
    AMDetails *detail = [AMDetails new];
    detail.process = _rows[ip.row];
    _detail = detail;
    [self.navigationController pushViewController:detail animated:!AM_SMOKE];
}
#if AM_SMOKE
#include "../Tests/Smoke.inc"
#endif
@end

@interface AMScene : UIResponder <UIWindowSceneDelegate>
@property(nonatomic,strong) UIWindow *window;
@property(nonatomic,strong) AMList *root;
@end
@implementation AMScene
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.root = [AMList new];
    UINavigationController *navigation=[[UINavigationController alloc] initWithRootViewController:self.root];
    navigation.delegate=self.root;
    self.window.rootViewController=navigation;
    self.window.tintColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:0.36 green:0.89 blue:0.78 alpha:1]
            : [UIColor colorWithRed:0.01 green:0.43 blue:0.39 alpha:1];
    }];
    [self.window makeKeyAndVisible];
}
- (void)sceneDidBecomeActive:(UIScene *)scene { [self.root setForeground:YES]; }
- (void)sceneWillResignActive:(UIScene *)scene { [self.root setForeground:NO]; }
- (void)sceneDidDisconnect:(UIScene *)scene { [self.root setForeground:NO]; }
@end

@interface AMApplication : UIResponder <UIApplicationDelegate>
@end
@implementation AMApplication
@end

int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc,argv,nil,NSStringFromClass(AMApplication.class)); }
}

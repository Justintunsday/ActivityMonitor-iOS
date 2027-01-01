#import "AMSnapshot.h"
#import "AMViews.h"
#import <math.h>

@implementation AMSnapshotController {
    NSURL *_file;
    UILabel *_summary;
    UIView *_header;
    UISearchController *_search;
}
- (instancetype)initWithFile:(NSURL *)file {
    if((self=[super initWithStyle:UITableViewStyleInsetGrouped])) { _file=file; _loading=YES; }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title=@"离线进程快照";
    self.view.accessibilityIdentifier=@"jetsam.snapshot";
    self.tableView.rowHeight=62;
    _summary=[UILabel new];
    _summary.numberOfLines=0;
    _summary.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _summary.adjustsFontForContentSizeCategory=YES;
    _summary.textColor=UIColor.secondaryLabelColor;
    _summary.text=@"正在读取用户选取的文件…";
    _header=[UIView new];
    [_header addSubview:_summary];
    self.tableView.tableHeaderView=_header;
    _search=[[UISearchController alloc] initWithSearchResultsController:nil];
    _search.obscuresBackgroundDuringPresentation=NO;
    _search.searchResultsUpdater=self;
    _search.searchBar.placeholder=@"搜索快照名称或 PID";
    _search.searchBar.accessibilityIdentifier=@"jetsam.search";
    self.navigationItem.searchController=_search;
    self.navigationItem.hidesSearchBarWhenScrolling=NO;
    self.definesPresentationContext=YES;
    [self fitHeader];
    NSURL *file=_file; _file=nil;
    __weak AMSnapshotController *owner=self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
        @autoreleasepool {
            NSError *error=nil;
            AMJetsamReport *result=AMLoadJetsam(file,&error);
            dispatch_async(dispatch_get_main_queue(),^{ [owner loaded:result error:error]; });
        }
    });
}
- (void)fitHeader {
    CGFloat width=self.tableView.bounds.size.width;
    if(width<32) return;
    CGSize size=[_summary sizeThatFits:CGSizeMake(width-36,CGFLOAT_MAX)];
    CGFloat height=MAX(74,size.height+30);
    _summary.frame=CGRectMake(18,12,width-36,height-24);
    if(fabs(_header.bounds.size.height-height)>.5 || fabs(_header.bounds.size.width-width)>.5) {
        _header.frame=CGRectMake(0,0,width,height);
        self.tableView.tableHeaderView=_header;
    }
}
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; [self fitHeader]; }
- (void)loaded:(AMJetsamReport *)report error:(NSError *)error {
    _loading=NO; _report=report;
    if(report) {
        NSString *page=report.pageSize?[NSString stringWithFormat:@"页大小：%@ B",report.pageSize]:@"页大小未知，未换算字节";
        NSString *omissions=(report.skipped||report.omitted)?
          [NSString stringWithFormat:@" · 跳过 %lu / 截断 %lu",(unsigned long)report.skipped,(unsigned long)report.omitted]:@"";
        _summary.text=[NSString stringWithFormat:@"JetsamEvent · 非实时、离线记录\n报告时间：%@\n%lu 条进程%@\n%@ · 按记录页数降序\n无实时 CPU 数据。报告不会上传或保存副本。",
           report.recordedTime,(unsigned long)report.entries.count,omissions,page];
    } else {
        _summary.text=[NSString stringWithFormat:@"未能导入离线快照\n%@\n请返回重选 JetsamEvent .ips。",error.localizedDescription?:@"未知读取错误"];
    }
    [self fitHeader];
    [self updateSearchResultsForSearchController:_search];
}
- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    _visibleRows=AMFilterJetsam(_report.entries,searchController.searchBar.text);
    [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return _visibleRows.count; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)section {
    return _report ? [NSString stringWithFormat:@"记录中的进程 · %lu",(unsigned long)_visibleRows.count]:nil;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell=[tv dequeueReusableCellWithIdentifier:@"historical"];
    if(!cell) {
        cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"historical"];
        UILabel *value=[[UILabel alloc] initWithFrame:CGRectMake(0,0,105,40)];
        value.textAlignment=NSTextAlignmentRight;
        value.font=[UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightMedium];
        value.textColor=UIColor.labelColor;
        value.adjustsFontSizeToFitWidth=YES;
        cell.accessoryView=value;
        cell.textLabel.lineBreakMode=NSLineBreakByTruncatingTail;
        cell.selectionStyle=UITableViewCellSelectionStyleNone;
    }
    AMJetsamEntry *entry=_visibleRows[ip.row];
    cell.textLabel.text=entry.name;
    cell.detailTextLabel.text=entry.pid?[NSString stringWithFormat:@"PID %@",entry.pid]:@"PID 未记录";
    ((UILabel *)cell.accessoryView).text=entry.bytes?AMBytes(entry.bytes.doubleValue):
        entry.pages?[NSString stringWithFormat:@"%@ 页",entry.pages]:@"—";
    cell.accessibilityLabel=[NSString stringWithFormat:@"%@，%@，记录内存 %@",entry.name,cell.detailTextLabel.text,((UILabel *)cell.accessoryView).text];
    return cell;
}
- (void)didMoveToParentViewController:(UIViewController *)parent {
    [super didMoveToParentViewController:parent];
    if(!parent) {
        if(self.onExit) self.onExit();
        self.onExit=nil;
    }
}
@end

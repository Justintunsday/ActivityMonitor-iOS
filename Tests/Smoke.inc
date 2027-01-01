// Compiled only into the simulator target and entered through a launch argument.
// A real UIKit scene must already have produced two live samples.
- (void)writeSmoke:(NSMutableDictionary *)checks {
    for(NSString *key in checks.allKeys) checks[key]=[checks[key] boolValue]?@YES:@NO;
    NSString *folder=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    [[NSJSONSerialization dataWithJSONObject:checks options:0 error:NULL]
        writeToFile:[folder stringByAppendingPathComponent:@"AMSmoke.json"] atomically:YES];
}
- (void)writeBatteryEvidence:(NSDictionary *)evidence {
    NSString *folder=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    [[NSJSONSerialization dataWithJSONObject:evidence options:0 error:NULL]
        writeToFile:[folder stringByAppendingPathComponent:@"AMSmoke-Battery.json"] atomically:YES];
}
- (void)waitForReturnedLiveSamples:(NSMutableDictionary *)checks
                              since:(NSUInteger)count stamp:(double)stamp batteryBaseline:(BOOL)baseline remaining:(int)remaining {
    // A navigation pop may complete its lifecycle later than the next main-queue block.
    // Confirm both the committed screen and actual new sampler deliveries; no test hook forces a resume.
    BOOL top=self.navigationController.topViewController==self;
    BOOL resumed=top && !_snapshotOpen && _foreground && !_paused;
    BOOL fresh=_received>=count+2 && _frame.timestamp>stamp && isfinite(_frame.own.cpu);
    BOOL timerValid=_timer.valid;
    NSUInteger newSamples=_received>=count?_received-count:0;
    BOOL cadence=timerValid || (newSamples>=3 && _frame.timestamp>stamp);
    BOOL batteryNow=UIDevice.currentDevice.batteryMonitoringEnabled;
    // Some simulator runtimes cannot actually enable battery monitoring. Require the
    // same behavior as the initial running screen; don't conflate it with sample cadence.
    BOOL batteryRestored=batteryNow==baseline;
    if(!(resumed && fresh && cadence && batteryRestored) && remaining>0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.2*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            [self waitForReturnedLiveSamples:checks since:count stamp:stamp batteryBaseline:baseline remaining:remaining-1];
        });
        return;
    }
    checks[@"offlineRootReturned"]=@(top);
    checks[@"offlineReturnLive"]=@(resumed);
    checks[@"offlineFreshSamples"]=@(fresh);
    checks[@"offlineCadence"]=@(cadence);
    checks[@"offlineBatteryRestored"]=@(batteryRestored);
    [self writeBatteryEvidence:@{@"baseline":baseline?@YES:@NO,@"afterReturn":batteryNow?@YES:@NO,
        @"nextTimerValid":timerValid?@YES:@NO,@"newDeliveredSamples":@(newSamples)}];
    [self writeSmoke:checks];
}
- (void)waitSnapshotSmoke:(AMSnapshotController *)snapshot checks:(NSMutableDictionary *)checks batteryBaseline:(BOOL)baseline remaining:(int)remaining {
    if(snapshot.loading && remaining>0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.2*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            [self waitSnapshotSmoke:snapshot checks:checks batteryBaseline:baseline remaining:remaining-1];
        });
        return;
    }
    checks[@"offlineRead"]=@(!snapshot.loading && snapshot.report.entries.count==3 &&
                            snapshot.report.entries.firstObject.bytes.unsignedLongLongValue==163840);
    checks[@"offlineDate"]=@([snapshot.report.recordedTime isEqualToString:@"2027-01-01T00:00:00+08:00"]);
    checks[@"offlineSeparate"]=@(self.navigationController.topViewController==snapshot &&
                                  _snapshotOpen && !_timer && !UIDevice.currentDevice.batteryMonitoringEnabled);
    UISearchController *search=snapshot.navigationItem.searchController;
    search.searchBar.text=@"22";
    [snapshot updateSearchResultsForSearchController:search];
    checks[@"offlineSearch"]=@(snapshot.visibleRows.count==1 && snapshot.visibleRows.firstObject.pid.intValue==22);
    search.searchBar.text=@"";
    [snapshot updateSearchResultsForSearchController:search];
    [snapshot.view layoutIfNeeded];
    UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc] initWithSize:snapshot.view.bounds.size];
    UIImage *image=[renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [snapshot.view drawViewHierarchyInRect:snapshot.view.bounds afterScreenUpdates:YES];
    }];
    NSString *folder=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    [UIImagePNGRepresentation(image) writeToFile:[folder stringByAppendingPathComponent:@"Offline-Jetsam.png"] atomically:YES];
    NSUInteger receivedBeforePop=_received;
    double stampBeforePop=_frame.timestamp;
    [self.navigationController popViewControllerAnimated:NO];
    [self waitForReturnedLiveSamples:checks since:receivedBeforePop stamp:stampBeforePop batteryBaseline:baseline remaining:75];
}
- (void)runSmoke {
    if (_testing) return;
    _testing = YES;
    BOOL batteryBaseline=UIDevice.currentDevice.batteryMonitoringEnabled;
    [self writeBatteryEvidence:@{@"baseline":batteryBaseline?@YES:@NO}];
    NSMutableDictionary *checks = [NSMutableDictionary dictionary];
    checks[@"twoSamples"] = @(_frame.timestamp > 0 && _received >= 2);
    checks[@"realOwnRow"] = @(_frame.own.pid == NSProcessInfo.processInfo.processIdentifier &&
                             _frame.own.footprint > 0 && isfinite(_frame.own.cpu));
    checks[@"simulatorBounds"] = @(_rows.count == 1 && _frame.limited);
    checks[@"sourceDiagnostic"] = @(_frame.listDiagnostics.length>0 && _frame.named==1 && _frame.resources==1);
    [self.tableView layoutIfNeeded];
    checks[@"visibleRow"] = @([self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]] != nil);
    BOOL hasCoreSample = NO;
    for (NSNumber *sample in _frame.coreBusy) {
        if (isfinite(sample.doubleValue) && sample.doubleValue>=0 && sample.doubleValue<=100) hasCoreSample = YES;
    }
    checks[@"liveCores"] = @(hasCoreSample && _frame.coreBusy.count <= AMMaxCores);
    if (_dashboard.coresExpanded) [_dashboard.coreToggle sendActionsForControlEvents:UIControlEventTouchUpInside];
    CGFloat collapsedHeight = self.tableView.tableHeaderView.bounds.size.height;
    checks[@"collapseCores"] = @(!_dashboard.coresExpanded && collapsedHeight==276);
    [_dashboard.coreToggle sendActionsForControlEvents:UIControlEventTouchUpInside];
    CGFloat expandedHeight = self.tableView.tableHeaderView.bounds.size.height;
    checks[@"expandCores"] = @(_dashboard.coresExpanded && expandedHeight>collapsedHeight &&
        fabs(expandedHeight - (285 + ((_frame.coreBusy.count+1)/2)*30))<1);
    // Also exercise the 375 pt viewport if this runner only ships larger devices.
    AMDashboard *compact = [[AMDashboard alloc] initWithFrame:CGRectMake(0,0,375,232)];
    [compact display:_frame paused:NO interval:2];
    if (!compact.coresExpanded) [compact toggleCores];
    compact.frame = CGRectMake(0,0,375,compact.preferredHeight);
    [compact layoutIfNeeded];
    CGRect button = [compact.coreToggle convertRect:compact.coreToggle.bounds toView:compact];
    checks[@"SELayout"] = @(CGRectContainsRect(compact.bounds,button) &&
        button.size.height>=44 && compact.preferredHeight==expandedHeight);
    for (NSInteger i = 0; i<5; ++i) {
        _dashboard.tabs.selectedSegmentIndex = i;
        [_dashboard.tabs sendActionsForControlEvents:UIControlEventValueChanged];
        checks[[NSString stringWithFormat:@"tab%ld",(long)i]] =
             @(_dashboard.tabs.selectedSegmentIndex == i && _column == (i==AMMemory ? 2:1) &&
               [_buttons[1].currentTitle containsString:i==AMDisk ? @"读取":@"CPU"] &&
               _dashboard.coresExpanded == (i==AMCPU));
    }
    [UIApplication.sharedApplication sendAction:_showSearch.action to:_showSearch.target from:_showSearch forEvent:nil];
    _search.text = @"no-match-9835";
    [self searchBar:_search textDidChange:_search.text];
    checks[@"filterEmpty"] = @(_searching && _rows.count==0);
    _search.text = @(_frame.own.pid).stringValue;
    [self searchBar:_search textDidChange:_search.text];
    checks[@"filterPID"] = @(_rows.count==1);
    _search.text = @"监视";
    [self searchBar:_search textDidChange:_search.text];
    checks[@"filterName"] = @(_rows.count==1);
    [self toggleSearch];
    checks[@"clearSearch"] = @(!_searching && !_search.text.length && _rows.count==_frame.processes.count);
    AMFrame *live = _frame;
    // Exercise the same sorting code with deliberately shuffled test values.
    AMFrame *test = [AMFrame new];
    AMProcess *little=[AMProcess new], *large=[AMProcess new], *missing=[AMProcess new];
    little.name=@"A"; large.name=@"B"; missing.name=@"C";
    little.pid=101; large.pid=202; missing.pid=303;
    little.cpu=2; large.cpu=77;
    test.own=large;
    test.processes = @[missing,little,large];
    _frame = test;
    _dashboard.tabs.selectedSegmentIndex = AMCPU;
    [_dashboard.tabs sendActionsForControlEvents:UIControlEventValueChanged];
    checks[@"descending"] = @(_rows.firstObject==large && _rows.lastObject==missing);
    [_buttons[1] sendActionsForControlEvents:UIControlEventTouchUpInside];
    checks[@"ascending"] = @(_rows.firstObject==little && _rows.lastObject==missing);
    _frame = live;
    [_dashboard.tabs sendActionsForControlEvents:UIControlEventValueChanged];
    [self tableView:self.tableView didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
    checks[@"detail"] = @(self.navigationController.topViewController==_detail && _detail.process.pid==_frame.own.pid);
    [self.navigationController popViewControllerAnimated:NO];
    [UIApplication.sharedApplication sendAction:_pause.action to:_pause.target from:_pause forEvent:nil];
    checks[@"pause"] = @(_paused && !_timer && !UIDevice.currentDevice.batteryMonitoringEnabled);
    [self setIntervalChoice:1];
    checks[@"pausedInterval"] = @(_paused && !_timer && _interval==1);
    [UIApplication.sharedApplication sendAction:_pause.action to:_pause.target from:_pause forEvent:nil];
    checks[@"resume"] = @(!_paused && _foreground);
    [self setForeground:NO];
    checks[@"suspend"] = @(!_foreground && !_timer && !UIDevice.currentDevice.batteryMonitoringEnabled);
    [self setForeground:YES];
    checks[@"lowPower"] = @(AMEffectiveInterval(1,YES,NO)==5 && AMEffectiveInterval(1,YES,YES)==10);
    NSString *folder=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    NSURL *fixture=[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:@"fixture-jetsam.ips"]];
    NSString *payload=@"{\"bug_type\":\"298\"}\n{\"date\":\"2027-01-01T00:00:00+08:00\","
        "\"memoryStatus\":{\"pageSize\":16384},\"processes\":[{\"name\":\"fixture-a\",\"pid\":11,\"rpages\":5},"
        "{\"name\":\"fixture-b\",\"pid\":22,\"rpages\":10},{\"name\":\"no PID\"}]}";
    BOOL stored=[[payload dataUsingEncoding:NSUTF8StringEncoding] writeToURL:fixture options:NSDataWritingAtomic error:NULL];
    if(!stored) { checks[@"fixtureFile"]=@NO; [self writeSmoke:checks]; return; }
    // Same chosen-document path used by the actual Files picker delegate.
    [self documentPicker:nil didPickDocumentsAtURLs:@[fixture]];
    UIViewController *top=self.navigationController.topViewController;
    if(![top isKindOfClass:AMSnapshotController.class]) {
        checks[@"offlineNavigation"]=@NO; [self writeSmoke:checks]; return;
    }
    checks[@"offlineNavigation"]=@YES;
    [self waitSnapshotSmoke:(AMSnapshotController *)top checks:checks batteryBaseline:batteryBaseline remaining:20];
}

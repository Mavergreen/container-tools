#import "MDContainersPane.h"
#import "MDContainers.h"
#import "MDController.h"
#import "MDOverview.h"
#import "MDPaneKit.h"
#import "AppDelegate.h"

static const NSTimeInterval kRefreshSecs = 3;
static const CGFloat kSidebarMin = 140, kSidebarMax = 320;

@interface MDContainersPane () <NSOutlineViewDataSource, NSOutlineViewDelegate, NSTableViewDataSource,
                                NSTableViewDelegate, NSSplitViewDelegate, NSMenuDelegate>
@property (readwrite, strong) NSView *view;
@property (strong) NSOutlineView *sidebar;
@property (strong) NSTableView *table;
@property (strong) NSTextField *empty;
@property (strong) NSString *allItem, *projectsItem;   // the source list's fixed rows
@property (copy) NSArray *all, *projects, *shown;      // containers; project names; the table's rows
@property (strong) NSTimer *timer;
@property (assign) BOOL listing;
@property (strong) NSMutableDictionary *logWindows;   // cid -> NSWindow
@end

// The user's default terminal: the shell-role handler for executables, which iTerm's "Make iTerm2
// Default Term" sets (and Terminal is otherwise). A .command file ignores it and opens in Terminal.
static NSString *MDTerminalPath(void) {
  NSString *b = CFBridgingRelease(LSCopyDefaultRoleHandlerForContentType(CFSTR("public.unix-executable"), kLSRolesShell));
  NSWorkspace *ws = [NSWorkspace sharedWorkspace];
  return (b ? [ws absolutePathForAppBundleWithIdentifier:b] : nil) ?: [ws absolutePathForAppBundleWithIdentifier:@"com.apple.Terminal"];
}
static NSString *MDTerminalName(void) {
  NSString *path = MDTerminalPath();
  NSDictionary *info = [NSBundle bundleWithPath:path].localizedInfoDictionary ?: [NSBundle bundleWithPath:path].infoDictionary;
  return info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"] ?: [[path lastPathComponent] stringByDeletingPathExtension] ?: @"Terminal";
}

@implementation MDContainersPane

- (AppDelegate *)app { return (AppDelegate *)[NSApp delegate]; }
- (NSView *)initialFirstResponder { return self.table; }

+ (NSArray *)commandItems {
  NSMutableArray *a = [NSMutableArray array];
  NSArray *spec = @[@[@"Start", @"startContainer:"], @[@"Stop", @"stopContainer:"],
                    @[@"Restart", @"restartContainer:"], @[@""],
                    @[@"Show Logs", @"showContainerLogs:"], @[@"Open in Browser", @"openContainerInBrowser:"],
                    @[@"Open in Terminal", @"openContainerInTerminal:"], @[@""],
                    @[@"Remove…", @"removeContainer:"]];
  for (NSArray *s in spec) {
    if (![s[0] length]) { [a addObject:[NSMenuItem separatorItem]]; continue; }
    [a addObject:[[NSMenuItem alloc] initWithTitle:s[0] action:NSSelectorFromString(s[1]) keyEquivalent:@""]];
  }
  return a;
}

- (instancetype)init {
  if (!(self = [super init])) return nil;
  self.logWindows = [NSMutableDictionary dictionary];
  self.allItem = [NSString stringWithFormat:@"%@", @"All Containers"];
  self.projectsItem = [NSString stringWithFormat:@"%@", @"Projects"];
  self.projects = @[];

  NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 800, 460)];
  split.vertical = YES;
  split.dividerStyle = NSSplitViewDividerStyleThin;
  split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  split.delegate = self;
  self.view = split;

  // The source list.
  NSScrollView *ss = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 180, 460)];
  ss.hasVerticalScroller = YES; ss.borderType = NSNoBorder; ss.drawsBackground = NO;
  NSOutlineView *o = [[NSOutlineView alloc] initWithFrame:ss.bounds];
  NSTableColumn *oc = [[NSTableColumn alloc] initWithIdentifier:@"source"];
  oc.editable = NO; oc.resizingMask = NSTableColumnAutoresizingMask;
  oc.width = NSWidth(ss.bounds) - 4;   // the column fills the sidebar, and follows its divider
  [o addTableColumn:oc];
  o.outlineTableColumn = oc;
  o.headerView = nil;
  o.selectionHighlightStyle = NSTableViewSelectionHighlightStyleSourceList;
  o.rowSizeStyle = NSTableViewRowSizeStyleDefault;   // follows the sidebar size the user chose
  o.floatsGroupRows = NO;
  o.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
  o.dataSource = self; o.delegate = self;
  ss.documentView = o;
  self.sidebar = o;
  [split addSubview:ss];

  // The containers.
  NSView *right = [[NSView alloc] initWithFrame:NSMakeRect(181, 0, 619, 460)];
  NSScrollView *ts = [[NSScrollView alloc] initWithFrame:right.bounds];
  ts.hasVerticalScroller = YES; ts.borderType = NSNoBorder;
  ts.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  NSTableView *t = [[NSTableView alloc] initWithFrame:ts.bounds];
  NSArray *cols = @[@[@"name", @"Name", @170, @"name"], @[@"project", @"Project", @110, @"project"],
                    @[@"image", @"Image", @150, @"image"], @[@"status", @"Status", @130, @"state"],
                    @[@"port", @"Port", @60, @"portNumber"]];
  for (NSArray *c in cols) {
    NSTableColumn *tc = [[NSTableColumn alloc] initWithIdentifier:c[0]];
    [tc.headerCell setStringValue:c[1]];
    tc.width = [c[2] doubleValue];
    tc.editable = NO;
    tc.sortDescriptorPrototype = [c[3] isEqualToString:@"portNumber"]
      ? [NSSortDescriptor sortDescriptorWithKey:c[3] ascending:YES]
      : [NSSortDescriptor sortDescriptorWithKey:c[3] ascending:YES selector:@selector(localizedCaseInsensitiveCompare:)];
    [t addTableColumn:tc];
  }
  t.sortDescriptors = @[[t.tableColumns[0] sortDescriptorPrototype]];
  t.autosaveName = @"MDContainersTable";
  t.autosaveTableColumns = YES;   // order, widths and sort, as the user left them
  t.usesAlternatingRowBackgroundColors = YES;
  t.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;
  t.allowsMultipleSelection = YES;
  t.dataSource = self; t.delegate = self;
  t.target = self; t.doubleAction = @selector(showContainerLogs:);
  NSMenu *ctx = [[NSMenu alloc] initWithTitle:@""];
  for (NSMenuItem *i in [MDContainersPane commandItems]) [ctx addItem:i];
  ctx.delegate = self;
  t.menu = ctx;
  ts.documentView = t;
  self.table = t;
  [right addSubview:ts];

  self.empty = MDLabel(@"", NSMakeRect(20, 200, 579, 24));
  self.empty.font = [NSFont systemFontOfSize:15];
  self.empty.textColor = [NSColor disabledControlTextColor];
  self.empty.alignment = NSCenterTextAlignment;
  self.empty.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin | NSViewMaxYMargin;
  self.empty.hidden = YES;
  [right addSubview:self.empty];
  [split addSubview:right];
  split.autosaveName = @"MDMainSplit";   // after the subviews: it restores the divider

  [self reloadSidebarKeeping:self.allItem];
  return self;
}

#pragma mark split view

- (CGFloat)splitView:(NSSplitView *)s constrainMinCoordinate:(CGFloat)p ofSubviewAt:(NSInteger)i { return kSidebarMin; }
- (CGFloat)splitView:(NSSplitView *)s constrainMaxCoordinate:(CGFloat)p ofSubviewAt:(NSInteger)i { return kSidebarMax; }
- (BOOL)splitView:(NSSplitView *)s shouldAdjustSizeOfSubview:(NSView *)v { return v != s.subviews[0]; }

#pragma mark refresh

- (void)paneDidAppear {
  [self refresh];
  [self.timer invalidate];
  self.timer = [NSTimer scheduledTimerWithTimeInterval:kRefreshSecs target:self selector:@selector(tick:)
                                              userInfo:nil repeats:YES];
}
- (void)paneDidDisappear { [self.timer invalidate]; self.timer = nil; }
- (void)overviewChanged { if (self.timer) [self refresh]; }
- (void)tick:(NSTimer *)t { [self refresh]; }

- (void)refresh {
  if (self.listing) return;
  if (!MDStateIsUp(self.app.overview.state)) { [self show:nil reason:[self.app humanState:self.app.overview.state]]; return; }
  self.listing = YES;
  [self.app.controller runVerb:@"containers" completion:^(NSString *out, int code) {
    self.listing = NO;
    [self show:(code == 0 ? [MDContainers containersFromOutput:out] : nil) reason:@"Docker Isn't Answering"];
  }];
}

- (void)show:(NSArray *)containers reason:(NSString *)reason {
  self.all = containers ?: @[];
  NSArray *projects = [MDContainers projectsOf:self.all];
  // No answer (Docker stopped or slow) keeps the source list as it was, so a blip loses no selection.
  if (containers && ![projects isEqualToArray:self.projects]) {
    id keep = [self sidebarSelection];
    self.projects = projects;
    [self reloadSidebarKeeping:keep];
  }
  self.empty.stringValue = containers ? @"No Containers" : (reason ?: @"");
  [self reloadTable];
}

#pragma mark source list

- (id)sidebarSelection {
  id it = [self.sidebar itemAtRow:self.sidebar.selectedRow];
  return it ?: self.allItem;
}
- (void)reloadSidebarKeeping:(id)keep {
  [self.sidebar reloadData];
  [self.sidebar expandItem:self.projectsItem];
  NSInteger row = 0;   // All Containers, when what was selected is gone
  for (NSInteger r = 0; r < self.sidebar.numberOfRows; r++)
    if ([[self.sidebar itemAtRow:r] isEqual:keep] && [self.sidebar itemAtRow:r] != self.projectsItem) row = r;
  [self.sidebar selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
}
- (NSInteger)outlineView:(NSOutlineView *)ov numberOfChildrenOfItem:(id)item {
  if (!item) return self.projects.count ? 2 : 1;
  return item == self.projectsItem ? self.projects.count : 0;
}
- (id)outlineView:(NSOutlineView *)ov child:(NSInteger)i ofItem:(id)item {
  if (!item) return i == 0 ? self.allItem : self.projectsItem;
  return self.projects[i];
}
- (BOOL)outlineView:(NSOutlineView *)ov isItemExpandable:(id)item { return item == self.projectsItem; }
- (BOOL)outlineView:(NSOutlineView *)ov isGroupItem:(id)item { return item == self.projectsItem; }
- (BOOL)outlineView:(NSOutlineView *)ov shouldSelectItem:(id)item { return item != self.projectsItem; }
- (BOOL)outlineView:(NSOutlineView *)ov shouldShowOutlineCellForItem:(id)item { return NO; }
- (NSView *)outlineView:(NSOutlineView *)ov viewForTableColumn:(NSTableColumn *)col item:(id)item {
  BOOL header = (item == self.projectsItem);
  NSString *ident = header ? @"HeaderCell" : @"DataCell";
  NSTableCellView *v = [ov makeViewWithIdentifier:ident owner:self];
  if (!v) {
    v = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 160, 20)];
    v.identifier = ident;
    CGFloat x = 2;
    if (!header) {
      NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(3, 2, 16, 16)];
      iv.autoresizingMask = NSViewMinYMargin | NSViewMaxYMargin;
      [v addSubview:iv];
      v.imageView = iv;
      x = 25;
    }
    NSTextField *t = MDLabel(@"", NSMakeRect(x, 2, 160 - x, 17));
    t.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin | NSViewMaxYMargin;
    [t.cell setLineBreakMode:NSLineBreakByTruncatingTail];
    if (header) { t.font = [NSFont boldSystemFontOfSize:11]; t.textColor = [NSColor disabledControlTextColor]; }
    [v addSubview:t];
    v.textField = t;
  }
  v.textField.stringValue = header ? [item uppercaseString] : item;
  if (!header) v.imageView.image = [NSImage imageNamed:(item == self.allItem ? NSImageNameIconViewTemplate : NSImageNameFolder)];
  return v;
}
- (void)outlineViewSelectionDidChange:(NSNotification *)n { [self reloadTable]; }

#pragma mark table

- (void)reloadTable {
  NSMutableSet *keep = [NSMutableSet set];
  for (MDContainer *c in [self selected]) [keep addObject:c.cid];
  id src = [self sidebarSelection];
  NSArray *rows = self.all;
  if (src != self.allItem) rows = [rows filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"project == %@", src]];
  // Ties broken by name, then ID, so rows hold still across refreshes.
  NSArray *by = [self.table.sortDescriptors arrayByAddingObjectsFromArray:@[
    [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES selector:@selector(localizedCaseInsensitiveCompare:)],
    [NSSortDescriptor sortDescriptorWithKey:@"cid" ascending:YES]]];
  self.shown = [rows sortedArrayUsingDescriptors:by];
  [self.table reloadData];
  NSMutableIndexSet *sel = [NSMutableIndexSet indexSet];
  [self.shown enumerateObjectsUsingBlock:^(MDContainer *c, NSUInteger i, BOOL *stop) {
    if ([keep containsObject:c.cid]) [sel addIndex:i];
  }];
  [self.table selectRowIndexes:sel byExtendingSelection:NO];
  self.empty.hidden = (self.shown.count > 0);
  [self.view.window.toolbar validateVisibleItems];   // a refresh is no user event: the toolbar wouldn't look
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { return self.shown.count; }
- (id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)r {
  MDContainer *c = self.shown[r];
  NSString *k = col.identifier;
  if ([k isEqualToString:@"name"])    return c.name;
  if ([k isEqualToString:@"project"]) return c.project;
  if ([k isEqualToString:@"image"])   return c.image;
  if ([k isEqualToString:@"status"])  return c.status;
  if ([k isEqualToString:@"port"])    return c.port;
  return @"";
}
- (void)tableView:(NSTableView *)t willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)col row:(NSInteger)r {
  if (![cell isKindOfClass:[NSTextFieldCell class]]) return;
  BOOL dim = ![(MDContainer *)self.shown[r] running];
  [cell setTextColor:(dim ? [NSColor disabledControlTextColor] : [NSColor controlTextColor])];
}
- (void)tableView:(NSTableView *)t sortDescriptorsDidChange:(NSArray *)old { [self reloadTable]; }

// A right-click on a row outside the selection acts on that row, as in the Finder.
- (void)menuNeedsUpdate:(NSMenu *)m {
  NSInteger r = self.table.clickedRow;
  if (r >= 0 && ![self.table.selectedRowIndexes containsIndex:r])
    [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:r] byExtendingSelection:NO];
}

#pragma mark commands

- (NSArray *)selected {
  NSIndexSet *s = self.table.selectedRowIndexes;
  NSMutableArray *a = [NSMutableArray array];
  [s enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { if (i < self.shown.count) [a addObject:self.shown[i]]; }];
  return a;
}
- (MDContainer *)one { NSArray *s = [self selected]; return s.count == 1 ? s[0] : nil; }

- (BOOL)canPerform:(SEL)a {
  NSArray *cs = [self selected];
  BOOL anyUp = NO, anyDown = NO;
  for (MDContainer *c in cs) { if (c.running) anyUp = YES; else anyDown = YES; }
  MDContainer *one = [self one];
  if (a == @selector(startContainer:))          return anyDown;
  if (a == @selector(stopContainer:))           return anyUp;
  if (a == @selector(restartContainer:))        return cs.count > 0;
  if (a == @selector(removeContainer:))         return cs.count > 0;
  if (a == @selector(showContainerLogs:))       return one != nil;
  if (a == @selector(openContainerInBrowser:))  return one.running && one.url.length > 0;
  if (a == @selector(openContainerInTerminal:)) return one.execable;
  return [self respondsToSelector:a];
}
- (BOOL)validateMenuItem:(NSMenuItem *)i {
  if (i.action == @selector(openContainerInTerminal:)) i.title = [@"Open in " stringByAppendingString:MDTerminalName()];
  return [self canPerform:i.action];
}
- (BOOL)validateToolbarItem:(NSToolbarItem *)i {
  if (i.action == @selector(openContainerInTerminal:)) {
    i.label = MDTerminalName();
    i.toolTip = [NSString stringWithFormat:@"Open a shell in the selected container, in %@", i.label];
  }
  return [self canPerform:i.action];
}

- (void)run:(NSString *)action on:(NSArray *)containers {
  for (MDContainer *c in containers) {
    [self.app.controller runArgs:@[@"container", action, c.cid] completion:^(NSString *out, int code) {
      if (code != 0) {
        NSAlert *a = [[NSAlert alloc] init];
        a.messageText = [NSString stringWithFormat:@"Couldn't %@ “%@”.", action, c.name];
        a.informativeText = out.length ? out : @"Docker gave no reason.";
        [a addButtonWithTitle:@"OK"];
        MDPresentAlert(a, self.view.window, nil);
      }
      [self refresh];
    }];
  }
}
- (void)startContainer:(id)s {
  [self run:@"start" on:[[self selected] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"running == NO"]]];
}
- (void)stopContainer:(id)s {
  [self run:@"stop" on:[[self selected] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"running == YES"]]];
}
- (void)restartContainer:(id)s { [self run:@"restart" on:[self selected]]; }

// Like Docker Desktop's Delete, even of a running container. Its volumes stay.
- (void)removeContainer:(id)s {
  NSArray *cs = [self selected];
  if (!cs.count) return;
  NSAlert *a = [[NSAlert alloc] init];
  a.alertStyle = NSCriticalAlertStyle;
  if (cs.count == 1) {
    a.messageText = [NSString stringWithFormat:@"Remove “%@”?", [(MDContainer *)cs[0] name]];
    a.informativeText = @"Its volumes are kept. You can't undo this action.";
  } else {
    a.messageText = [NSString stringWithFormat:@"Remove %lu containers?", (unsigned long)cs.count];
    a.informativeText = @"Their volumes are kept. You can't undo this action.";
  }
  NSButton *remove = [a addButtonWithTitle:@"Remove"];
  NSButton *cancel = [a addButtonWithTitle:@"Cancel"];
  remove.keyEquivalent = @"";        // Return cancels: removing loses data
  cancel.keyEquivalent = @"\r";
  // NSAlert gives Escape to a "Cancel" button, but Return took its place: give Escape back.
  id esc = [NSEvent addLocalMonitorForEventsMatchingMask:NSKeyDownMask handler:^NSEvent *(NSEvent *e) {
    if (e.keyCode == 53 && e.window == a.window) { [cancel performClick:nil]; return nil; }
    return e;
  }];
  MDPresentAlert(a, self.view.window, ^(NSModalResponse r) {
    [NSEvent removeMonitor:esc];
    if (r == NSAlertFirstButtonReturn) [self run:@"remove" on:cs];
  });
}

- (void)openContainerInBrowser:(id)s {
  MDContainer *c = [self one];
  NSURL *u = c.url.length ? [NSURL URLWithString:c.url] : nil;
  if (u) [[NSWorkspace sharedWorkspace] openURL:u];
}

// A shell in the container, in a new window of the default terminal: a small executable that runs
// ctl and deletes itself. No extension, so it is opened as an executable, which the terminal runs.
- (void)openContainerInTerminal:(id)s {
  MDContainer *c = [self one];
  if (!c) return;
  NSString *ctl = [MDToolPath(@"docker-machine-ctl") stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"];
  NSString *name = [c.name stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"];
  NSString *script = [NSString stringWithFormat:@"#!/bin/sh\nrm -rf \"$(dirname \"$0\")\"\nprintf '\\033]0;%%s\\007' '%@'\nexec '%@' container-shell %@\n",
                      name, ctl, c.cid];
  // In a private folder under /tmp: the VM shares /Users and $TMPDIR, so a container could rewrite
  // a script left there before the terminal runs it.
  char dir[] = "/tmp/container-shell.XXXXXX";
  if (!mkdtemp(dir)) { NSLog(@"Container Tools: could not make a folder for the shell script"); return; }
  NSString *path = [@(dir) stringByAppendingPathComponent:[NSString stringWithFormat:@"container-shell-%@", c.cid]];
  NSError *e = nil;
  if (![script writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&e]) {
    NSLog(@"Container Tools: could not write %@: %@", path, e);
    return;
  }
  [[NSFileManager defaultManager] setAttributes:@{NSFilePosixPermissions: @0700} ofItemAtPath:path error:NULL];
  [[NSWorkspace sharedWorkspace] openFile:path withApplication:MDTerminalPath()];
}

#pragma mark logs

- (void)showContainerLogs:(id)s {
  MDContainer *c = [self one];
  if (!c) return;
  NSWindow *w = self.logWindows[c.cid];
  if (!w) {
    w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 720, 440)
                                    styleMask:NSTitledWindowMask | NSClosableWindowMask | NSResizableWindowMask | NSMiniaturizableWindowMask
                                      backing:NSBackingStoreBuffered defer:NO];
    w.title = [NSString stringWithFormat:@"%@ — Logs", c.name];
    w.releasedWhenClosed = NO;
    w.minSize = NSMakeSize(420, 220);
    NSView *cv = w.contentView;
    NSTextView *tv = nil;
    [cv addSubview:MDTextScroll(NSMakeRect(20, 60, 680, 360), &tv)];
    NSButton *b = MDButton(@"Refresh", self, @selector(refreshLogs:), NSMakeRect(606, 12, 100, 32));
    b.autoresizingMask = NSViewMinXMargin;
    b.identifier = c.cid;
    b.keyEquivalent = @"r"; b.keyEquivalentModifierMask = NSCommandKeyMask;
    [cv addSubview:b];
    // The first one opens where the last was left; later ones cascade from the front one.
    NSWindow *front = nil;
    for (NSWindow *x in self.logWindows.allValues) if (x.isVisible) front = x;
    if (front) [w cascadeTopLeftFromPoint:NSMakePoint(NSMinX(front.frame) + 22, NSMaxY(front.frame) - 22)];
    else if (![w setFrameUsingName:@"MDContainerLogs"]) [w center];
    __weak MDContainersPane *weak = self;
    NSString *cid = c.cid;
    __block id token = [[NSNotificationCenter defaultCenter] addObserverForName:NSWindowWillCloseNotification object:w
        queue:nil usingBlock:^(NSNotification *n) {
      [n.object saveFrameUsingName:@"MDContainerLogs"];
      [[NSNotificationCenter defaultCenter] removeObserver:token];
      token = nil;
      // Let go of it once it has finished closing, not while it is.
      dispatch_async(dispatch_get_main_queue(), ^{ [weak.logWindows removeObjectForKey:cid]; });
    }];
    self.logWindows[c.cid] = w;
  }
  [w makeKeyAndOrderFront:nil];
  [self loadLogsFor:c.cid into:w];
}
- (void)refreshLogs:(NSButton *)b { [self loadLogsFor:b.identifier into:b.window]; }
- (void)loadLogsFor:(NSString *)cid into:(NSWindow *)w {
  NSScrollView *sv = nil;
  for (NSView *v in [w.contentView subviews]) if ([v isKindOfClass:[NSScrollView class]]) sv = (NSScrollView *)v;
  NSTextView *tv = sv.documentView;
  [self.app.controller runArgs:@[@"container-logs", cid] completion:^(NSString *out, int code) {
    tv.string = out.length ? out : (code == 0 ? @"(No output yet.)" : @"(Docker couldn't show the logs.)");
    [tv scrollToEndOfDocument:nil];
  }];
}

@end

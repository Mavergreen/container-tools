#import "MDMainWindow.h"
#import "MDPaneKit.h"
#import "MDContainersPane.h"
#import "MDController.h"
#import "MDOverview.h"
#import "AppDelegate.h"

// What a toolbar button would reach, starting where a menu command would: the window's first
// responder, up its chain, then the window's delegate and the app's.
static id MDTargetFor(SEL a, NSWindow *w) {
  for (NSResponder *r = w.firstResponder; r; r = r.nextResponder) if ([r respondsToSelector:a]) return r;
  if ([w.delegate respondsToSelector:a]) return w.delegate;
  if ([[NSApp delegate] respondsToSelector:a]) return [NSApp delegate];
  return nil;
}

// A toolbar item whose view is a button: NSToolbar validates only image items by itself.
@interface MDToolbarItem : NSToolbarItem
@end
@implementation MDToolbarItem
- (void)validate {
  if (![self.view isKindOfClass:[NSButton class]] || [self.view isKindOfClass:[NSPopUpButton class]]) return;
  NSButton *b = (NSButton *)self.view;
  id t = MDTargetFor(b.action, b.window ?: [NSApp mainWindow]);
  BOOL ok = t && (![t respondsToSelector:@selector(validateToolbarItem:)] || [t validateToolbarItem:self]);
  b.target = t;
  b.enabled = ok;
  self.enabled = ok;
}
- (SEL)action { return [(NSButton *)self.view action]; }
@end

static NSString * const kStart = @"start", * const kStop = @"stop", * const kRestart = @"restart",
  * const kRemove = @"remove", * const kLogs = @"logs", * const kBrowser = @"browser",
  * const kTerminal = @"terminal", * const kAction = @"action", * const kDocker = @"docker";

@interface MDMainWindow () <NSWindowDelegate, NSToolbarDelegate>
@property (readwrite, strong) NSWindow *window;
@property (strong) MDContainersPane *pane;
@property (strong) NSDrawer *drawer;
@property (strong) NSTextView *diagnostics;
@property (strong) NSButton *dockerButton;
@end

@implementation MDMainWindow

- (AppDelegate *)app { return (AppDelegate *)[NSApp delegate]; }

- (instancetype)init {
  if (!(self = [super init])) return nil;
  NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 820, 480)
      styleMask:NSTitledWindowMask | NSClosableWindowMask | NSMiniaturizableWindowMask | NSResizableWindowMask
        backing:NSBackingStoreBuffered defer:NO];
  win.title = @"Mavericks Container Tools";
  win.minSize = NSMakeSize(600, 320);
  win.releasedWhenClosed = NO;
  win.delegate = self;
  self.window = win;

  self.pane = [[MDContainersPane alloc] init];
  win.contentView = self.pane.view;
  // The pane takes the container commands: between the content view and the window.
  self.pane.nextResponder = self.pane.view.nextResponder;
  self.pane.view.nextResponder = self.pane;
  win.initialFirstResponder = self.pane.initialFirstResponder;   // so the pane is in the chain from the start

  NSToolbar *tb = [[NSToolbar alloc] initWithIdentifier:@"MDMainToolbar"];
  tb.delegate = self;
  tb.displayMode = NSToolbarDisplayModeIconAndLabel;
  tb.allowsUserCustomization = YES;
  tb.autosavesConfiguration = YES;
  win.toolbar = tb;

  [self makeDrawer];
  if (![win setFrameUsingName:@"MDMainWindow"]) [win center];
  win.frameAutosaveName = @"MDMainWindow";
  return self;
}

- (void)show {
  [self.app comeForward];
  [self.window makeKeyAndOrderFront:nil];
  [self overviewChanged];
  [self.pane paneDidAppear];
}
- (void)windowWillClose:(NSNotification *)n { [self.pane paneDidDisappear]; [self.drawer close]; }

- (void)overviewChanged {
  BOOL up = MDStateIsUp(self.app.overview.state);
  self.dockerButton.title = up ? @"Stop Docker" : @"Start Docker";
  [self.pane overviewChanged];
  [self.window.toolbar validateVisibleItems];
}

#pragma mark Docker

- (void)startOrStopDocker:(id)s {
  if (MDStateIsUp(self.app.overview.state)) [self.app doStop:s];
  else [self.app doStart:s];
}
- (BOOL)canPerform:(SEL)a {
  if (a == @selector(startOrStopDocker:)) {
    SEL which = MDStateIsUp(self.app.overview.state) ? @selector(doStop:) : @selector(doStart:);
    return [self.app canPerform:which];
  }
  if (a == @selector(toggleDiagnostics:)) return YES;
  return [self respondsToSelector:a];
}
- (BOOL)validateToolbarItem:(NSToolbarItem *)i { return [self canPerform:i.action]; }
- (BOOL)validateMenuItem:(NSMenuItem *)i {
  if (i.action == @selector(toggleDiagnostics:)) {
    BOOL open = (self.drawer.state == NSDrawerOpenState || self.drawer.state == NSDrawerOpeningState);
    i.title = open ? @"Hide Diagnostics" : @"Show Diagnostics";
  }
  return [self canPerform:i.action];
}

#pragma mark toolbar

- (NSToolbarItem *)item:(NSString *)ident label:(NSString *)label image:(NSString *)image action:(SEL)action
                tooltip:(NSString *)tip {
  MDToolbarItem *it = [[MDToolbarItem alloc] initWithItemIdentifier:ident];
  it.label = it.paletteLabel = label;
  it.toolTip = tip;
  NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 38, 25)];
  b.bezelStyle = NSTexturedRoundedBezelStyle;
  b.image = [NSImage imageNamed:image];
  b.imagePosition = NSImageOnly;
  b.action = action;
  it.view = b;
  it.minSize = it.maxSize = b.frame.size;
  return it;
}
- (NSToolbarItem *)toolbar:(NSToolbar *)tb itemForItemIdentifier:(NSString *)ident willBeInsertedIntoToolbar:(BOOL)flag {
  if ([ident isEqualToString:kStart])
    return [self item:ident label:@"Start" image:NSImageNameGoRightTemplate action:@selector(startContainer:) tooltip:@"Start the selected containers"];
  if ([ident isEqualToString:kStop])
    return [self item:ident label:@"Stop" image:NSImageNameStopProgressTemplate action:@selector(stopContainer:) tooltip:@"Stop the selected containers"];
  if ([ident isEqualToString:kRestart])
    return [self item:ident label:@"Restart" image:NSImageNameRefreshTemplate action:@selector(restartContainer:) tooltip:@"Restart the selected containers"];
  if ([ident isEqualToString:kRemove])
    return [self item:ident label:@"Remove" image:NSImageNameRemoveTemplate action:@selector(removeContainer:) tooltip:@"Remove the selected containers"];
  if ([ident isEqualToString:kLogs])
    return [self item:ident label:@"Logs" image:NSImageNameListViewTemplate action:@selector(showContainerLogs:) tooltip:@"Show the selected container's logs"];
  if ([ident isEqualToString:kBrowser])
    return [self item:ident label:@"Browser" image:NSImageNameFollowLinkFreestandingTemplate action:@selector(openContainerInBrowser:) tooltip:@"Open the selected container's port in your browser"];
  if ([ident isEqualToString:kTerminal]) {
    NSToolbarItem *it = [self item:ident label:@"Terminal" image:nil action:@selector(openContainerInTerminal:) tooltip:@"Open a shell in the selected container"];
    NSButton *b = (NSButton *)it.view;
    b.imagePosition = NSNoImage;
    b.title = @">_";
    b.font = [NSFont userFixedPitchFontOfSize:12];
    return it;
  }
  if ([ident isEqualToString:kAction]) {
    NSToolbarItem *it = [[NSToolbarItem alloc] initWithItemIdentifier:ident];
    it.label = it.paletteLabel = @"Action";
    it.toolTip = @"Container commands";
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 46, 25) pullsDown:YES];
    p.bezelStyle = NSTexturedRoundedBezelStyle;
    NSMenuItem *gear = [[NSMenuItem alloc] initWithTitle:@"" action:NULL keyEquivalent:@""];
    gear.image = [NSImage imageNamed:NSImageNameActionTemplate];
    [p.menu addItem:gear];
    for (NSMenuItem *i in [MDContainersPane commandItems]) [p.menu addItem:i];
    it.view = p;
    it.minSize = it.maxSize = p.frame.size;
    return it;
  }
  if ([ident isEqualToString:kDocker]) {
    MDToolbarItem *it = [[MDToolbarItem alloc] initWithItemIdentifier:ident];
    it.label = it.paletteLabel = @"Docker";
    it.toolTip = @"Start or stop the Docker VM";
    NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 100, 25)];
    b.bezelStyle = NSTexturedRoundedBezelStyle;
    b.font = [NSFont systemFontOfSize:13];
    b.title = MDStateIsUp(self.app.overview.state) ? @"Stop Docker" : @"Start Docker";
    b.action = @selector(startOrStopDocker:);
    it.view = b;
    it.minSize = it.maxSize = b.frame.size;
    if (flag) self.dockerButton = b;
    return it;
  }
  return nil;
}
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)tb {
  return @[kStart, kStop, kRestart, kRemove, NSToolbarSpaceItemIdentifier, kLogs, kAction,
           NSToolbarFlexibleSpaceItemIdentifier, kDocker];
}
- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)tb {
  return @[kStart, kStop, kRestart, kRemove, kLogs, kBrowser, kTerminal, kAction, kDocker,
           NSToolbarSpaceItemIdentifier, NSToolbarFlexibleSpaceItemIdentifier, NSToolbarSeparatorItemIdentifier];
}

#pragma mark diagnostics drawer

- (void)makeDrawer {
  NSDrawer *d = [[NSDrawer alloc] initWithContentSize:NSMakeSize(640, 200) preferredEdge:NSMinYEdge];
  d.parentWindow = self.window;
  d.leadingOffset = d.trailingOffset = 16;
  d.minContentSize = NSMakeSize(300, 120);
  NSView *v = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 640, 200)];
  NSTextView *tv = nil;
  NSScrollView *sv = MDTextScroll(NSMakeRect(8, 44, 624, 148), &tv);
  [v addSubview:sv];
  self.diagnostics = tv;
  NSButton *refresh = MDButton(@"Refresh", self, @selector(loadDiagnostics:), NSMakeRect(426, 4, 100, 32));
  NSButton *copy = MDButton(@"Copy All", self, @selector(copyDiagnostics:), NSMakeRect(532, 4, 104, 32));
  refresh.autoresizingMask = copy.autoresizingMask = NSViewMinXMargin;
  [v addSubview:refresh];
  [v addSubview:copy];
  d.contentView = v;
  self.drawer = d;
}
- (void)toggleDiagnostics:(id)s {
  if (self.drawer.state == NSDrawerClosedState) [self showDiagnostics];
  else [self.drawer close];
}
- (void)showDiagnostics {
  [self.drawer open];
  [self loadDiagnostics:nil];
}
// What docker-machine-ctl diagnostics says (no key material).
- (void)loadDiagnostics:(id)s {
  self.diagnostics.string = @"Asking…";
  [self.app.controller runVerb:@"diagnostics" completion:^(NSString *out, int code) {
    self.diagnostics.string = out.length ? out : @"(No diagnostics. Docker > Show Log has more.)";
  }];
}
- (void)copyDiagnostics:(id)s {
  [[NSPasteboard generalPasteboard] clearContents];
  [[NSPasteboard generalPasteboard] setString:self.diagnostics.string forType:NSPasteboardTypeString];
}

@end

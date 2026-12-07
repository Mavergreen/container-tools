#import "MDPreferences.h"
#import "MDPaneKit.h"
#import "MDController.h"
#import "MDOverview.h"
#import "AppDelegate.h"
#include <sys/sysctl.h>

static const CGFloat kLabelW = 120, kGap = 8;   // the label column, right-aligned

@interface MDPreferences () <NSWindowDelegate>
@property (readwrite, strong) NSWindow *window;
@property (strong) NSPopUpButton *memory, *cpus;
@property (strong) NSButton *apply, *autosize, *login;
@property (strong) NSTextField *problem, *held;
@property (strong) NSProgressIndicator *spinner;
@property (assign) NSInteger curMB, curCPUs;   // what resource-status last said; 0 = unknown
@end

static long long hostMemoryMB(void) {   // hw.memsize is a 64-bit byte count
  uint64_t b = 0; size_t n = sizeof b;
  return sysctlbyname("hw.memsize", &b, &n, NULL, 0) == 0 ? (long long)(b / 1048576) : 0;
}
static long long hostCPUCount(void) {   // hw.logicalcpu is a 32-bit int
  int c = 0; size_t n = sizeof c;
  return sysctlbyname("hw.logicalcpu", &c, &n, NULL, 0) == 0 ? c : 0;
}

@implementation MDPreferences

- (AppDelegate *)app { return (AppDelegate *)[NSApp delegate]; }

- (NSTextField *)labelAt:(CGFloat)y text:(NSString *)t {
  NSTextField *l = MDLabel(t, NSMakeRect(20, y, kLabelW, 17));
  l.alignment = NSRightTextAlignment;
  return l;
}

- (instancetype)init {
  if (!(self = [super init])) return nil;
  CGFloat W = 460, H = 230, x = 20 + kLabelW + kGap;
  NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, W, H)
      styleMask:NSTitledWindowMask | NSClosableWindowMask backing:NSBackingStoreBuffered defer:NO];
  w.title = @"Preferences";
  w.releasedWhenClosed = NO;
  w.delegate = self;
  NSView *v = w.contentView;
  self.window = w;

  CGFloat y = H - 44;
  [v addSubview:[self labelAt:y + 3 text:@"Memory:"]];
  self.memory = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(x - 3, y - 2, 110, 26) pullsDown:NO];
  self.memory.target = self; self.memory.action = @selector(choiceChanged:);
  [v addSubview:self.memory];
  y -= 32;
  [v addSubview:[self labelAt:y + 3 text:@"CPUs:"]];
  self.cpus = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(x - 3, y - 2, 80, 26) pullsDown:NO];
  self.cpus.target = self; self.cpus.action = @selector(choiceChanged:);
  [v addSubview:self.cpus];
  y -= 38;
  self.apply = MDButton(@"Apply", self, @selector(applySize:), NSMakeRect(x - 6, y - 4, 90, 32));
  [v addSubview:self.apply];
  self.spinner = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(x + 92, y + 4, 16, 16)];
  self.spinner.style = NSProgressIndicatorSpinningStyle; self.spinner.controlSize = NSSmallControlSize;
  self.spinner.displayedWhenStopped = NO;
  [v addSubview:self.spinner];
  self.problem = MDNote(@"", NSMakeRect(x + 116, y + 2, W - x - 136, 17));
  [v addSubview:self.problem];

  y -= 36;
  [v addSubview:[self labelAt:y + 1 text:@"Size:"]];
  self.autosize = MDCheckbox(@"Size automatically", self, @selector(toggleAutosize:), NSMakeRect(x, y, 260, 20));
  [v addSubview:self.autosize];
  y -= 18;
  self.held = MDNote(@"", NSMakeRect(x + 18, y, W - x - 38, 16));
  [v addSubview:self.held];

  y -= 34;
  [v addSubview:[self labelAt:y + 1 text:@"Startup:"]];
  self.login = MDCheckbox(@"Start Docker when I log in", self, @selector(toggleLogin:), NSMakeRect(x, y, 260, 20));
  [v addSubview:self.login];

  if (![w setFrameUsingName:@"MDPreferences"]) [w center];
  w.frameAutosaveName = @"MDPreferences";
  return self;
}

- (void)show {
  [self.app comeForward];
  [self.window makeKeyAndOrderFront:nil];
  [self overviewChanged];
  [self loadSize];
}

- (void)overviewChanged {
  MDOverview *o = self.app.overview;
  self.autosize.enabled = (o.autosize != nil);   // an older ctl says nothing about self-sizing
  self.autosize.state = [o.autosize isEqualToString:@"on"] ? NSOnState : NSOffState;
  self.login.state = [o.login isEqualToString:@"on"] ? NSOnState : NSOffState;
  self.held.stringValue = [self.app heldResizeLine] ?: @"";
}

// The choices: whole GB up to this Mac's memory (ctl refuses more), and 1 to its CPU count.
- (void)loadSize {
  [self.app.controller runVerb:@"resource-status" completion:^(NSString *out, int code) {
    self.curMB = 0; self.curCPUs = 0;
    for (NSString *l in [out componentsSeparatedByString:@"\n"]) {
      if ([l hasPrefix:@"memory_mib="]) self.curMB = [[l substringFromIndex:11] integerValue];
      if ([l hasPrefix:@"vcpus="]) self.curCPUs = [[l substringFromIndex:6] integerValue];
    }
    [self fillChoices];
  }];
}
- (void)fillChoices {
  long long hostMB = hostMemoryMB(), hostCPUs = hostCPUCount();
  NSMutableArray *mbs = [NSMutableArray array];
  for (NSNumber *g in @[@1, @2, @3, @4, @6, @8, @12, @16, @24, @32, @48, @64, @96, @128])
    if (hostMB <= 0 || g.longLongValue * 1024 <= hostMB) [mbs addObject:@(g.integerValue * 1024)];
  if (self.curMB > 0 && ![mbs containsObject:@(self.curMB)]) {
    [mbs addObject:@(self.curMB)];
    [mbs sortUsingSelector:@selector(compare:)];
  }
  [self.memory removeAllItems];
  for (NSNumber *mb in mbs) {
    NSString *t = (mb.integerValue % 1024 == 0) ? [NSString stringWithFormat:@"%ld GB", (long)(mb.integerValue / 1024)]
                                                : [NSString stringWithFormat:@"%ld MB", (long)mb.integerValue];
    [self.memory addItemWithTitle:t];
    self.memory.lastItem.tag = mb.integerValue;
  }
  [self.cpus removeAllItems];
  for (long long n = 1; n <= MAX(hostCPUs, self.curCPUs); n++) {
    [self.cpus addItemWithTitle:[NSString stringWithFormat:@"%lld", n]];
    self.cpus.lastItem.tag = (NSInteger)n;
  }
  if (self.curMB) [self.memory selectItemWithTag:self.curMB];
  if (self.curCPUs) [self.cpus selectItemWithTag:self.curCPUs];
  BOOL known = self.curMB > 0 && self.curCPUs > 0;
  self.memory.enabled = self.cpus.enabled = known;
  self.problem.stringValue = known ? @"" : @"Can't read the VM's size.";
  [self choiceChanged:nil];
}
- (void)choiceChanged:(id)s {   // Apply only when there is something to apply
  self.apply.enabled = self.curMB > 0 && (self.memory.selectedItem.tag != self.curMB ||
                                          self.cpus.selectedItem.tag != self.curCPUs);
}

// The shell decides whether a change can happen live or needs a restart; a restart is confirmed first.
- (void)applySize:(id)s {
  [self resizeTo:self.memory.selectedItem.tag cpus:self.cpus.selectedItem.tag restart:NO];
}
- (void)resizeTo:(NSInteger)mb cpus:(NSInteger)n restart:(BOOL)restart {
  NSMutableArray *args = [@[@"resize", @"--memory", [@(mb) stringValue], @"--cpus", [@(n) stringValue]] mutableCopy];
  if (restart) [args addObject:@"--restart"];
  self.apply.enabled = NO;
  [self.spinner startAnimation:nil];
  [self.app.controller runArgs:args completion:^(NSString *out, int code) {
    [self.spinner stopAnimation:nil];
    NSString *again = @"; run again with --restart.";
    NSAlert *a = [[NSAlert alloc] init];
    if (code != 0 && !restart && [out hasSuffix:again]) {
      a.messageText = @"Restart Docker to apply this size?";
      a.informativeText = @"Running containers stop. Ones set to restart come back by themselves.";
      [a addButtonWithTitle:@"Restart Docker"];
      [a addButtonWithTitle:@"Cancel"];
      [a beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse r) {
        if (r == NSAlertFirstButtonReturn) [self resizeTo:mb cpus:n restart:YES];
        else [self fillChoices];
      }];
      return;
    }
    if (code != 0) {
      a.messageText = @"The VM's size wasn't changed.";
      a.informativeText = out.length ? out : @"No reason given; Docker > Show Log has more.";
      [a addButtonWithTitle:@"OK"];
      [a beginSheetModalForWindow:self.window completionHandler:nil];
    }
    [self loadSize];
    [self.app requestOverview];   // self-sizing is now off
  }];
}

- (void)toggleAutosize:(id)s { [self.app toggleAutosize:s]; }
- (void)toggleLogin:(id)s { [self.app toggleVMLogin:s]; }

@end

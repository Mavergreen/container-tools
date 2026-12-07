#import <Cocoa/Cocoa.h>

@class MDController, MDOverview;

// Posted on the main thread each time a new overview has been rendered.
extern NSString * const MDOverviewDidChangeNotification;

@interface AppDelegate : NSObject <NSApplicationDelegate>
@property (readonly, strong) MDController *controller;
@property (readonly, strong) MDOverview *overview;   // nil until the first answer

- (void)showMainWindow:(id)sender;
- (void)showPreferences:(id)sender;
- (void)comeForward;                      // into the Dock, with a menu bar, in front
- (BOOL)canPerform:(SEL)action;            // whether a Docker command applies now
- (void)requestOverview;
// Both the menu and the window use these. They return immediately; each asks for confirmation where needed.
- (void)doStart:(id)s;
- (void)doStop:(id)s;
- (void)doRestart:(id)s;
- (void)doRepair:(id)s;
- (void)doImageUpgrade:(id)s;
- (void)doFreeSpace:(id)s;
- (void)doEnlargeDisk:(id)s;
- (void)showLog:(id)s;
- (void)checkForUpdates:(id)s;
- (void)toggleAutosize:(id)s;
- (void)toggleVMLogin:(id)s;

- (NSString *)humanState:(NSString *)s;   // "Docker: Running", "Stopping Docker…"
- (NSString *)diskLineForState:(NSString *)s;
- (NSString *)heldResizeLine;               // nil when self-sizing holds no resize
- (void)notifyTitle:(NSString *)title text:(NSString *)text;
@end

BOOL MDStateIsUp(NSString *state);         // the VM is powered on, whatever Docker's readiness

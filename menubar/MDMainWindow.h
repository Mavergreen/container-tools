#import <Cocoa/Cocoa.h>

// The Mavericks Container Tools window: a toolbar of container and Docker commands over the
// containers (MDContainersPane), and a drawer with ctl's diagnostics.
@interface MDMainWindow : NSObject
@property (readonly, strong) NSWindow *window;
- (void)show;
- (void)showDiagnostics;
- (void)overviewChanged;
@end

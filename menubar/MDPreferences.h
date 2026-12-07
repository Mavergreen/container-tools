#import <Cocoa/Cocoa.h>

// Preferences: the VM's memory and CPUs, self-sizing, and starting Docker at login.
@interface MDPreferences : NSObject
@property (readonly, strong) NSWindow *window;
- (void)show;
- (void)overviewChanged;
@end

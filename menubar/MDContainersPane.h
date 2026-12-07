#import <Cocoa/Cocoa.h>

// The main window's content: a source list (All Containers, then each Compose project) beside a
// sortable table of the containers it selects. It sits in the window's responder chain, so the
// Container menu, the toolbar and the table's contextual menu all reach its commands.
@interface MDContainersPane : NSResponder
@property (readonly, strong) NSView *view;
@property (readonly, strong) NSView *initialFirstResponder;   // the table
- (void)paneDidAppear;      // on screen: refresh, start the timer
- (void)paneDidDisappear;   // window closed: stop the timer
- (void)overviewChanged;    // a new overview arrived
// The container commands, as menu items with no target (the responder chain finds this pane).
+ (NSArray *)commandItems;
@end

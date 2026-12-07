#import <Foundation/Foundation.h>

// One line of `docker-machine-ctl containers`. The shell decides every field; the window renders them.
@interface MDContainer : NSObject
@property (readonly, copy) NSString *cid, *name, *image, *state, *status, *ports, *project, *url;
@property (readonly) BOOL running;   // state is running (or restarting/paused: it holds resources)
@property (readonly, copy) NSString *port;   // the published host port of url, or ""
@property (readonly) NSInteger portNumber;   // the same as a number, 0 for none (to sort by)
@property (readonly) BOOL execable;          // running, so a shell can start in it (not paused)
@end

@interface MDContainers : NSObject
// nil unless the first line is "version 1".
+ (NSArray *)containersFromOutput:(NSString *)out;   // MDContainer, in ctl's order
// The Compose projects named among them, sorted, each once.
+ (NSArray *)projectsOf:(NSArray *)containers;
@end

#import "MDContainers.h"

@interface MDContainer ()
@property (readwrite, copy) NSString *cid, *name, *image, *state, *status, *ports, *project, *url;
@end
@implementation MDContainer
- (BOOL)running {
  return [self.state isEqualToString:@"running"] || [self.state isEqualToString:@"restarting"] ||
         [self.state isEqualToString:@"paused"];
}
- (NSInteger)portNumber { return self.port.integerValue; }
- (BOOL)execable { return [self.state isEqualToString:@"running"]; }
- (NSString *)port { return self.url.length ? [[self.url componentsSeparatedByString:@":"] lastObject] : @""; }
@end

@implementation MDContainers

+ (NSArray *)containersFromOutput:(NSString *)out {
  NSArray *lines = [out componentsSeparatedByString:@"\n"];
  if (lines.count == 0 || ![lines[0] isEqualToString:@"version 1"]) return nil;
  NSMutableArray *all = [NSMutableArray array];
  for (NSUInteger i = 1; i < lines.count; i++) {
    NSMutableArray *f = [[lines[i] componentsSeparatedByString:@"\t"] mutableCopy];
    if (f.count < 2 || ![f[0] length]) continue;
    // Trailing empty fields can be gone: MDController trims the output's end, tabs included.
    while (f.count < 8) [f addObject:@""];
    MDContainer *c = [[MDContainer alloc] init];
    c.cid = f[0]; c.name = f[1]; c.image = f[2]; c.state = f[3]; c.status = f[4];
    c.ports = f[5]; c.project = f[6]; c.url = f[7];
    [all addObject:c];
  }
  return all;
}

+ (NSArray *)projectsOf:(NSArray *)containers {
  NSMutableSet *s = [NSMutableSet set];
  for (MDContainer *c in containers) if (c.project.length) [s addObject:c.project];
  return [[s allObjects] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

@end

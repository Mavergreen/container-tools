#import "MDMainMenu.h"
#import "MDContainersPane.h"

static NSMenuItem *add(NSMenu *m, NSString *title, SEL a, NSString *key, NSUInteger mods, id target) {
  NSMenuItem *i = [m addItemWithTitle:title action:a keyEquivalent:key ?: @""];
  if (mods) i.keyEquivalentModifierMask = mods;
  i.target = target;
  return i;
}
static NSMenu *top(NSMenu *bar, NSString *title) {
  NSMenu *m = [[NSMenu alloc] initWithTitle:title];
  NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:title action:NULL keyEquivalent:@""];
  it.submenu = m;
  [bar addItem:it];
  return m;
}
static void sep(NSMenu *m) { [m addItem:[NSMenuItem separatorItem]]; }

NSMenu *MDBuildMainMenu(id app) {
  NSString *name = @"Mavericks Container Tools";
  NSUInteger cmd = NSCommandKeyMask, opt = NSAlternateKeyMask, shift = NSShiftKeyMask;
  NSMenu *bar = [[NSMenu alloc] initWithTitle:@""];

  NSMenu *a = top(bar, name);
  add(a, [@"About " stringByAppendingString:name], @selector(orderFrontStandardAboutPanel:), nil, 0, NSApp);
  sep(a);
  add(a, @"Preferences…", @selector(showPreferences:), @",", 0, app);
  add(a, @"Check for Updates…", @selector(checkForUpdates:), nil, 0, app);
  sep(a);
  NSMenu *services = [[NSMenu alloc] initWithTitle:@"Services"];
  add(a, @"Services", NULL, nil, 0, nil).submenu = services;
  [NSApp setServicesMenu:services];
  sep(a);
  add(a, [@"Hide " stringByAppendingString:name], @selector(hide:), @"h", 0, NSApp);
  add(a, @"Hide Others", @selector(hideOtherApplications:), @"h", cmd | opt, NSApp);
  add(a, @"Show All", @selector(unhideAllApplications:), nil, 0, NSApp);
  sep(a);
  add(a, [@"Quit " stringByAppendingString:name], @selector(terminate:), @"q", 0, NSApp);

  NSMenu *f = top(bar, @"File");
  add(f, @"Close", @selector(performClose:), @"w", 0, nil);

  NSMenu *e = top(bar, @"Edit");
  add(e, @"Undo", @selector(undo:), @"z", 0, nil);
  add(e, @"Redo", @selector(redo:), @"Z", cmd | shift, nil);
  sep(e);
  add(e, @"Cut", @selector(cut:), @"x", 0, nil);
  add(e, @"Copy", @selector(copy:), @"c", 0, nil);
  add(e, @"Paste", @selector(paste:), @"v", 0, nil);
  add(e, @"Delete", @selector(delete:), nil, 0, nil);
  add(e, @"Select All", @selector(selectAll:), @"a", 0, nil);

  NSMenu *v = top(bar, @"View");
  add(v, @"Show Toolbar", @selector(toggleToolbarShown:), @"t", cmd | opt, nil);
  add(v, @"Customize Toolbar…", @selector(runToolbarCustomizationPalette:), nil, 0, nil);
  sep(v);
  add(v, @"Show Diagnostics", @selector(toggleDiagnostics:), nil, 0, nil);

  NSMenu *c = top(bar, @"Container");
  for (NSMenuItem *i in [MDContainersPane commandItems]) [c addItem:i];
  [[c itemWithTitle:@"Remove…"] setKeyEquivalent:[NSString stringWithFormat:@"%C", (unichar)NSBackspaceCharacter]];

  NSMenu *d = top(bar, @"Docker");
  add(d, @"Start Docker", @selector(doStart:), nil, 0, app);
  add(d, @"Stop Docker", @selector(doStop:), nil, 0, app);
  add(d, @"Restart Docker", @selector(doRestart:), nil, 0, app);
  add(d, @"Repair Docker", @selector(doRepair:), nil, 0, app);
  sep(d);
  add(d, @"Free Up Space…", @selector(doFreeSpace:), nil, 0, app);
  add(d, @"Enlarge Disk…", @selector(doEnlargeDisk:), nil, 0, app);
  add(d, @"Update VM Image", @selector(doImageUpgrade:), nil, 0, app);
  sep(d);
  add(d, @"Show Log", @selector(showLog:), nil, 0, app);

  NSMenu *w = top(bar, @"Window");
  add(w, @"Minimize", @selector(performMiniaturize:), @"m", 0, nil);
  add(w, @"Zoom", @selector(performZoom:), nil, 0, nil);
  sep(w);
  add(w, name, @selector(showMainWindow:), @"0", 0, app);
  sep(w);
  add(w, @"Bring All to Front", @selector(arrangeInFront:), nil, 0, NSApp);
  [NSApp setWindowsMenu:w];
  return bar;
}

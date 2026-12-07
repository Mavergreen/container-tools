#import <Cocoa/Cocoa.h>

// Small builders for the windows' controls, laid out by frame (no nibs). Controls get 13-point text,
// as Interface Builder would give them.

static inline NSTextField *MDLabel(NSString *text, NSRect frame) {
  NSTextField *t = [[NSTextField alloc] initWithFrame:frame];
  t.stringValue = text ?: @"";
  t.bezeled = NO; t.drawsBackground = NO; t.editable = NO; t.selectable = NO;
  t.font = [NSFont systemFontOfSize:13];
  return t;
}
static inline NSTextField *MDNote(NSString *text, NSRect frame) {   // small grey text, wraps
  NSTextField *t = MDLabel(text, frame);
  t.font = [NSFont systemFontOfSize:11];
  t.textColor = [NSColor disabledControlTextColor];   // secondaryLabelColor is 10.10+
  [t.cell setWraps:YES];
  return t;
}
static inline NSButton *MDButton(NSString *title, id target, SEL action, NSRect frame) {
  NSButton *b = [[NSButton alloc] initWithFrame:frame];
  b.title = title; b.bezelStyle = NSRoundedBezelStyle; b.target = target; b.action = action;
  b.font = [NSFont systemFontOfSize:13];
  return b;
}
static inline NSButton *MDCheckbox(NSString *title, id target, SEL action, NSRect frame) {
  NSButton *b = [[NSButton alloc] initWithFrame:frame];
  [b setButtonType:NSSwitchButton]; b.title = title; b.target = target; b.action = action;
  b.font = [NSFont systemFontOfSize:13];
  return b;
}
// A read-only, monospaced, scrolling text view.
static inline NSScrollView *MDTextScroll(NSRect frame, NSTextView **textOut) {
  NSScrollView *sv = [[NSScrollView alloc] initWithFrame:frame];
  sv.hasVerticalScroller = YES; sv.borderType = NSBezelBorder;
  sv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  NSTextView *tv = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, frame.size.width, frame.size.height)];
  tv.editable = NO; tv.selectable = YES; tv.richText = NO;
  tv.font = [NSFont userFixedPitchFontOfSize:11];
  tv.autoresizingMask = NSViewWidthSizable;
  tv.textContainerInset = NSMakeSize(4, 4);
  sv.documentView = tv;
  if (textOut) *textOut = tv;
  return sv;
}
// An alert as a sheet on `w` when there is one on screen, else app-modal (from the menu-bar icon).
static inline void MDPresentAlert(NSAlert *a, NSWindow *w, void (^done)(NSModalResponse)) {
  if (w.isVisible) { [a beginSheetModalForWindow:w completionHandler:done]; return; }
  [NSApp activateIgnoringOtherApps:YES];   // a menu-bar extra's alert must come to the front
  NSModalResponse r = [a runModal];
  if (done) done(r);
}

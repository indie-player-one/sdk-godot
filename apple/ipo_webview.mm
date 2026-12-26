// One ephemeral first-party page per interactive device flow. No JS bridge.
#import <TargetConditionals.h>
#import <WebKit/WebKit.h>
#include <cstdlib>
#if TARGET_OS_OSX
#import <Cocoa/Cocoa.h>
#include "gdextension_interface.h"
#define IPOView NSView
#else
#import <UIKit/UIKit.h>
#define IPOView UIView
#endif

@interface IPOPage : NSObject <WKNavigationDelegate>
@property(nonatomic,strong) IPOView *panel;
@property(nonatomic,strong) WKWebView *web;
@end

@implementation IPOPage
- (void)close {
    self.web.navigationDelegate = nil;
    [self.web stopLoading];
    [self.panel removeFromSuperview];
    self.web = nil;
    self.panel = nil;
}
- (void)cancel {
    unsetenv("IPO_VIEW_REQUEST");
    [self close];
}
- (void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action
 decisionHandler:(void (^)(WKNavigationActionPolicy))answer {
    NSURL *url = action.request.URL;
    BOOL allowed = [url.scheme isEqual:@"https"] && [url.host isEqual:@"indieplayerone.com"]
        && (!url.port || url.port.intValue == 443) && !url.user && !url.password;
    answer(allowed ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}
- (void)webView:(WKWebView *)web didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (error.code != NSURLErrorCancelled) [self cancel];
}
- (void)open:(NSString *)request {
    NSArray *parts = [request componentsSeparatedByString:@":"];
    if (parts.count != 2) return;
    NSString *code = parts.lastObject;
    if ([code rangeOfString:@"^[A-Z0-9]{4}-[A-Z0-9]{4}$" options:NSRegularExpressionSearch].location == NSNotFound) return;
    BOOL registration = [parts.firstObject isEqual:@"register"];
    NSString *path = registration ? @"/player/register#ipo-device=" :
        ([parts.firstObject isEqual:@"login"] ? @"/player#ipo-device=" : @"/oidc/device?user_code=");
    NSURL *url = [NSURL URLWithString:[[@"https://indieplayerone.com" stringByAppendingString:path] stringByAppendingString:code]];
    NSString *title = [@"indieplayerone.com   ·   " stringByAppendingString:code];
#if TARGET_OS_OSX
    NSWindow *window = NSApp.keyWindow ?: NSApp.mainWindow;
    NSView *host = window.contentView;
    if (!host) return;
    NSView *panel = [[NSView alloc] initWithFrame:host.bounds];
    panel.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    panel.wantsLayer = YES;
    panel.layer.backgroundColor = NSColor.windowBackgroundColor.CGColor;
    NSTextField *label = [NSTextField labelWithString:title];
    NSButton *close = [NSButton buttonWithTitle:@"✕" target:self action:@selector(cancel)];
    NSLayoutYAxisAnchor *top = panel.topAnchor;
#else
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) if (candidate.isKeyWindow) window = candidate;
    }
    UIView *host = window.rootViewController.view;
    if (!host) return;
    UIView *panel = [[UIView alloc] initWithFrame:host.bounds];
    panel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    panel.backgroundColor = UIColor.systemBackgroundColor;
    UILabel *label = [UILabel new];
    label.text = title;
    label.adjustsFontSizeToFitWidth = YES;
    UIButton *close = [UIButton buttonWithType:UIButtonTypeClose];
    [close addTarget:self action:@selector(cancel) forControlEvents:UIControlEventTouchUpInside];
    NSLayoutYAxisAnchor *top = panel.safeAreaLayoutGuide.topAnchor;
#endif
    WKWebViewConfiguration *config = [WKWebViewConfiguration new];
    config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
    self.web = [[WKWebView alloc] initWithFrame:CGRectZero configuration:config];
    self.web.navigationDelegate = self;
    self.panel = panel;
    [host addSubview:panel];
    for (IPOView *item in @[label, close, self.web]) {
        item.translatesAutoresizingMaskIntoConstraints = NO;
        [panel addSubview:item];
    }
    [NSLayoutConstraint activateConstraints:@[
        [close.topAnchor constraintEqualToAnchor:top],
        [close.trailingAnchor constraintEqualToAnchor:panel.safeAreaLayoutGuide.trailingAnchor constant:-8],
        [close.widthAnchor constraintEqualToConstant:44],
        [close.heightAnchor constraintEqualToConstant:44],
        [label.centerYAnchor constraintEqualToAnchor:close.centerYAnchor],
        [label.centerXAnchor constraintEqualToAnchor:panel.centerXAnchor],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:close.leadingAnchor],
        [self.web.topAnchor constraintEqualToAnchor:close.bottomAnchor],
        [self.web.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor],
        [self.web.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor],
        [self.web.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor]
    ]];
    [self.web loadRequest:[NSURLRequest requestWithURL:url]];
}
@end

// The adapter only receives the public comparison code and requested screen.
static NSTimer *ipoTimer;
static IPOPage *ipoPage;
static void ipoInstall(void) {
    if (ipoTimer) return;
    ipoPage = [IPOPage new];
    setenv("IPO_VIEW_AVAILABLE","1",1);
    ipoTimer = [NSTimer scheduledTimerWithTimeInterval:0.15 repeats:YES block:^(NSTimer *timer) {
        const char *value = getenv("IPO_VIEW_REQUEST");
        if (!value) {
            if (ipoPage.panel) [ipoPage close];
            unsetenv("IPO_VIEW_ACTIVE");
            return;
        }
        NSString *request = [NSString stringWithUTF8String:value];
        const char *active = getenv("IPO_VIEW_ACTIVE");
        if (active && [request isEqual:[NSString stringWithUTF8String:active]]) return;
        [ipoPage close];
        [ipoPage open:request];
        if (ipoPage.panel) setenv("IPO_VIEW_ACTIVE",request.UTF8String,1);
        else unsetenv("IPO_VIEW_REQUEST");
    }];
}
#if TARGET_OS_OSX
extern "C" GDExtensionBool ipo_init(GDExtensionInterfaceGetProcAddress, GDExtensionClassLibraryPtr, GDExtensionInitialization *init) {
    init->minimum_initialization_level = GDEXTENSION_INITIALIZATION_SCENE;
    init->userdata = nullptr;
    init->initialize = [](void *, GDExtensionInitializationLevel level) {
        if (level == GDEXTENSION_INITIALIZATION_SCENE) ipoInstall();
    };
    init->deinitialize = [](void *, GDExtensionInitializationLevel level) {
        if (level != GDEXTENSION_INITIALIZATION_SCENE) return;
        [ipoTimer invalidate];
        ipoTimer = nil;
        [ipoPage cancel];
        ipoPage = nil;
        unsetenv("IPO_VIEW_AVAILABLE");
    };
    return 1;
}
#else
__attribute__((constructor)) static void ipoStart(void) {
    dispatch_async(dispatch_get_main_queue(), ^{ ipoInstall(); });
}
#endif

// ACscript.mm — scout dylib avec overlay de log a l'ecran.
// Panneau noir en haut affiche les logs en direct, pas besoin de fouiller.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <mach-o/dyld.h>

static NSMutableArray<NSString*>* g_lines = nil;
static UILabel*                    g_label = nil;
static UIWindow*                   g_win   = nil;

static void ACLog(NSString* fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString* msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);

    NSString* line = [NSString stringWithFormat:@"%@", msg];

    @synchronized([ACLog class]) {
        if (!g_lines) g_lines = [NSMutableArray array];
        [g_lines addObject:line];
        while (g_lines.count > 25) [g_lines removeObjectAtIndex:0];
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_label) {
            NSString* joined;
            @synchronized([ACLog class]) {
                joined = [g_lines componentsJoinedByString:@"\n"];
            }
            g_label.text = joined;
        }
    });

    NSLog(@"[ACscript] %@", msg);
}

static void ACMakeOverlay(void) {
    UIScene* scene = [[UIApplication sharedApplication].connectedScenes anyObject];
    if (![scene isKindOfClass:[UIWindowScene class]]) return;
    UIWindowScene* ws = (UIWindowScene*)scene;

    g_win = [[UIWindow alloc] initWithWindowScene:ws];
    g_win.frame = ws.coordinateSpace.bounds;
    g_win.windowLevel = UIWindowLevelAlert + 100;
    g_win.backgroundColor = UIColor.clearColor;
    g_win.userInteractionEnabled = NO;
    g_win.hidden = NO;

    UIViewController* vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.clearColor;
    g_win.rootViewController = vc;

    CGFloat w = g_win.bounds.size.width - 20;
    g_label = [[UILabel alloc] initWithFrame:CGRectMake(10, 60, w, 500)];
    g_label.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
    g_label.textColor = [UIColor colorWithRed:1.0 green:0.4 blue:0.8 alpha:1.0];
    g_label.font = [UIFont fontWithName:@"Menlo" size:9];
    g_label.numberOfLines = 0;
    g_label.lineBreakMode = NSLineBreakByCharWrapping;
    g_label.text = @"[ACscript overlay]\n";
    [vc.view addSubview:g_label];

    ACLog(@"overlay affiche");
}

__attribute__((constructor))
static void ACInit(void) {
    @autoreleasepool {
        ACLog(@"=== ACscript chargee ===");
        ACLog(@"bundle = %@", [NSBundle mainBundle].bundleIdentifier);
        ACLog(@"version = %@",
              [[NSBundle mainBundle].infoDictionary
               objectForKey:@"CFBundleShortVersionString"]);
        ACLog(@"images chargees = %u", _dyld_image_count());

        dispatch_async(dispatch_get_main_queue(), ^{
            __block NSTimer* t = nil;
            t = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                repeats:YES
                                                  block:^(NSTimer* timer) {
                if (g_win) { [timer invalidate]; return; }
                UIScene* s = [[UIApplication sharedApplication].connectedScenes anyObject];
                if (s && s.activationState == UISceneActivationStateForegroundActive) {
                    ACMakeOverlay();
                    [timer invalidate];
                }
            }];
            (void)t;
        });
    }
}
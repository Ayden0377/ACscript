// ACscript.mm — v3 : overlay + bouton SCAN + inspecteur memoire.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <mach-o/dyld.h>
#import <mach/mach.h>
#import <mach/vm_region.h>

static NSMutableArray<NSString*>* g_lines = nil;
static UILabel*                    g_label = nil;
static UIWindow*                   g_win   = nil;
static NSLock*                     g_lock  = nil;

static void ACLog(NSString* fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString* msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);

    static dispatch_once_t once;
    dispatch_once(&once, ^{
        g_lock = [NSLock new];
        g_lines = [NSMutableArray array];
    });

    [g_lock lock];
    [g_lines addObject:msg];
    while (g_lines.count > 25) [g_lines removeObjectAtIndex:0];
    [g_lock unlock];

    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_label) {
            [g_lock lock];
            NSString* joined = [g_lines componentsJoinedByString:@"\n"];
            [g_lock unlock];
            g_label.text = joined;
        }
    });

    NSLog(@"[ACscript] %@", msg);
}

// Scanne les pages memoire writable du process.
static void ACScanMemory(void) {
    ACLog(@"=== SCAN MEMOIRE ===");

    mach_port_t task = mach_task_self();
    vm_address_t addr = 0;
    vm_size_t size = 0;
    natural_t depth = 0;
    vm_region_submap_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_SUBMAP_INFO_COUNT_64;

    uint64_t total_writable = 0;
    uint32_t n_writable = 0;
    uint32_t n_total = 0;

    while (true) {
        depth = 0;
        kern_return_t kr = vm_region_recurse_64(
            task, &addr, &size, &depth,
            (vm_region_recurse_info_t)&info, &count);
        if (kr != KERN_SUCCESS) break;
        n_total++;

        if (info.protection & VM_PROT_WRITE) {
            n_writable++;
            total_writable += size;
        }
        addr += size;
        if (n_total > 50000) break;
    }

    ACLog(@"pages totales = %u", n_total);
    ACLog(@"pages writable = %u", n_writable);
    ACLog(@"octets writable = %llu Mo", total_writable / (1024*1024));
}

@interface ACButton : NSObject
+ (void)tap;
@end
@implementation ACButton
+ (void)tap { ACScanMemory(); }
@end

static void ACMakeOverlay(void) {
    UIScene* scene = [[UIApplication sharedApplication].connectedScenes anyObject];
    if (![scene isKindOfClass:[UIWindowScene class]]) return;
    UIWindowScene* ws = (UIWindowScene*)scene;

    g_win = [[UIWindow alloc] initWithWindowScene:ws];
    g_win.frame = ws.coordinateSpace.bounds;
    g_win.windowLevel = UIWindowLevelAlert + 100;
    g_win.backgroundColor = UIColor.clearColor;
    g_win.hidden = NO;

    UIViewController* vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.clearColor;
    g_win.rootViewController = vc;

    CGFloat w = g_win.bounds.size.width - 20;
    CGFloat h = g_win.bounds.size.height;

    g_label = [[UILabel alloc] initWithFrame:CGRectMake(10, 60, w, h - 200)];
    g_label.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
    g_label.textColor = [UIColor colorWithRed:1.0 green:0.4 blue:0.8 alpha:1.0];
    g_label.font = [UIFont fontWithName:@"Menlo" size:10];
    g_label.numberOfLines = 0;
    g_label.lineBreakMode = NSLineBreakByCharWrapping;
    g_label.userInteractionEnabled = NO;
    g_label.text = @"[ACscript v3]\n";
    [vc.view addSubview:g_label];

    UIButton* btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.frame = CGRectMake(20, h - 120, 120, 60);
    btn.backgroundColor = [UIColor colorWithRed:1.0 green:0.2 blue:0.6 alpha:0.95];
    [btn setTitle:@"SCAN" forState:UIControlStateNormal];
    [btn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont boldSystemFontOfSize:18];
    btn.layer.cornerRadius = 12;
    [btn addTarget:[ACButton class]
             action:@selector(tap)
   forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:btn];

    ACLog(@"overlay v3 pret, tape SCAN");
}

__attribute__((constructor))
static void ACInit(void) {
    @autoreleasepool {
        ACLog(@"=== ACscript v3 chargee ===");
        ACLog(@"bundle = %@", [NSBundle mainBundle].bundleIdentifier);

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
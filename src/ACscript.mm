// ACscript.mm — v4 : scanner Vec3 candidats dans la memoire.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <mach-o/dyld.h>
#import <mach/mach.h>
#import <mach/vm_region.h>
#include <math.h>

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

// Verifie qu'un float ressemble a une coordonnee monde plausible.
static BOOL isPlausibleCoord(float v) {
    if (isnan(v) || isinf(v)) return NO;
    if (v == 0.0f) return NO;
    float a = fabsf(v);
    return a >= 0.1f && a <= 5000.0f;
}

static void ACScanMemory(void) {
    ACLog(@"=== SCAN MEMOIRE ===");
    mach_port_t task = mach_task_self();
    vm_address_t addr = 0;
    vm_size_t size = 0;
    natural_t depth = 0;
    vm_region_submap_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_SUBMAP_INFO_COUNT_64;

    uint64_t total_writable = 0;
    uint32_t n_writable = 0, n_total = 0;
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
    ACLog(@"pages tot=%u writ=%u (%llu Mo)",
          n_total, n_writable, total_writable / (1024*1024));
}

static void ACFindVec3(void) {
    ACLog(@"=== SCAN VEC3 (patience 10-30s) ===");
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{

        mach_port_t task = mach_task_self();
        vm_address_t addr = 0;
        vm_size_t size = 0;
        natural_t depth = 0;
        vm_region_submap_info_data_64_t info;
        mach_msg_type_number_t count = VM_REGION_SUBMAP_INFO_COUNT_64;

        uint64_t n_candidates = 0;
        uint32_t n_pages_scanned = 0;
        NSMutableArray<NSString*>* samples = [NSMutableArray array];

        while (true) {
            depth = 0;
            kern_return_t kr = vm_region_recurse_64(
                task, &addr, &size, &depth,
                (vm_region_recurse_info_t)&info, &count);
            if (kr != KERN_SUCCESS) break;

            BOOL readwrite = (info.protection & (VM_PROT_READ|VM_PROT_WRITE))
                             == (VM_PROT_READ|VM_PROT_WRITE);
            // Skip les trop gros (gpu/textures) pour aller vite.
            if (readwrite && size < (64ull * 1024 * 1024)) {
                n_pages_scanned++;
                const uint8_t* ptr = (const uint8_t*)addr;
                size_t limit = size >= 12 ? size - 12 : 0;
                for (size_t i = 0; i < limit; i += 4) {
                    float x = *(const float*)(ptr + i);
                    float y = *(const float*)(ptr + i + 4);
                    float z = *(const float*)(ptr + i + 8);
                    if (isPlausibleCoord(x) && isPlausibleCoord(y)
                        && isPlausibleCoord(z)) {
                        n_candidates++;
                        if (samples.count < 5) {
                            [samples addObject:
                                [NSString stringWithFormat:@"%p: %.1f %.1f %.1f",
                                 (void*)(addr + i), x, y, z]];
                        }
                    }
                }
            }
            addr += size;
            if (n_pages_scanned > 1000) break;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            ACLog(@"pages scanees = %u", n_pages_scanned);
            ACLog(@"candidats Vec3 = %llu", n_candidates);
            for (NSString* s in samples) {
                ACLog(@"%@", s);
            }
            ACLog(@"=== FIN SCAN VEC3 ===");
        });
    });
}

@interface ACButton : NSObject
+ (void)tapScan;
+ (void)tapVec3;
@end
@implementation ACButton
+ (void)tapScan { ACScanMemory(); }
+ (void)tapVec3 { ACFindVec3(); }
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

    CGFloat W = g_win.bounds.size.width - 20;
    CGFloat H = g_win.bounds.size.height;

    g_label = [[UILabel alloc] initWithFrame:CGRectMake(10, 60, W, H - 200)];
    g_label.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
    g_label.textColor = [UIColor colorWithRed:1.0 green:0.4 blue:0.8 alpha:1.0];
    g_label.font = [UIFont fontWithName:@"Menlo" size:10];
    g_label.numberOfLines = 0;
    g_label.lineBreakMode = NSLineBreakByCharWrapping;
    g_label.userInteractionEnabled = NO;
    g_label.text = @"[ACscript v4]\n";
    [vc.view addSubview:g_label];

    UIButton* btn1 = [UIButton buttonWithType:UIButtonTypeSystem];
    btn1.frame = CGRectMake(20, H - 120, 120, 60);
    btn1.backgroundColor = [UIColor colorWithRed:1.0 green:0.2 blue:0.6 alpha:0.95];
    [btn1 setTitle:@"SCAN" forState:UIControlStateNormal];
    [btn1 setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    btn1.titleLabel.font = [UIFont boldSystemFontOfSize:18];
    btn1.layer.cornerRadius = 12;
    [btn1 addTarget:[ACButton class] action:@selector(tapScan)
   forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:btn1];

    UIButton* btn2 = [UIButton buttonWithType:UIButtonTypeSystem];
    btn2.frame = CGRectMake(160, H - 120, 120, 60);
    btn2.backgroundColor = [UIColor colorWithRed:0.4 green:0.2 blue:0.8 alpha:0.95];
    [btn2 setTitle:@"VEC3" forState:UIControlStateNormal];
    [btn2 setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    btn2.titleLabel.font = [UIFont boldSystemFontOfSize:18];
    btn2.layer.cornerRadius = 12;
    [btn2 addTarget:[ACButton class] action:@selector(tapVec3)
   forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:btn2];

    ACLog(@"overlay v4 pret: SCAN + VEC3");
}

__attribute__((constructor))
static void ACInit(void) {
    @autoreleasepool {
        ACLog(@"=== ACscript v4 chargee ===");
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
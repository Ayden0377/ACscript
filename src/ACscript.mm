// ACscript.mm — v6 : SNAP + DIFF pour isoler la position joueur.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <mach-o/dyld.h>
#import <mach/mach.h>
#import <mach/vm_region.h>
#include <math.h>

@interface ACPassWindow : UIWindow
@end
@implementation ACPassWindow
- (UIView*)hitTest:(CGPoint)point withEvent:(UIEvent*)event {
    UIView* hit = [super hitTest:point withEvent:event];
    if (hit == self || hit == self.rootViewController.view) return nil;
    return hit;
}
@end

typedef struct { uintptr_t addr; float x, y, z; } Vec3Cand;

static NSMutableArray<NSString*>* g_lines = nil;
static UILabel*                    g_label = nil;
static UIWindow*                   g_win   = nil;
static NSLock*                     g_lock  = nil;

static Vec3Cand* g_snap = NULL;
static size_t    g_snap_count = 0;
static size_t    g_snap_cap = 0;

static void ACLog(NSString* fmt, ...) {
    va_list args; va_start(args, fmt);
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
            NSString* j = [g_lines componentsJoinedByString:@"\n"];
            [g_lock unlock];
            g_label.text = j;
        }
    });
    NSLog(@"[ACscript] %@", msg);
}

// Filtre strict : chaque coord entre 0.5 et 20000 en abs, au moins une > 50.
static BOOL isPosCandidate(float x, float y, float z) {
    if (isnan(x)||isnan(y)||isnan(z)) return NO;
    if (isinf(x)||isinf(y)||isinf(z)) return NO;
    float ax = fabsf(x), ay = fabsf(y), az = fabsf(z);
    if (ax < 0.5f || ay < 0.5f || az < 0.5f) return NO;
    if (ax > 20000.0f || ay > 20000.0f || az > 20000.0f) return NO;
    if (ax < 50.0f && ay < 50.0f && az < 50.0f) return NO;
    return YES;
}

static void ACSnap(void) {
    ACLog(@"=== SNAP (patience) ===");
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (g_snap) { free(g_snap); g_snap = NULL; }
        g_snap_cap = 500000;
        g_snap = (Vec3Cand*)malloc(sizeof(Vec3Cand) * g_snap_cap);
        g_snap_count = 0;

        mach_port_t task = mach_task_self();
        vm_address_t addr = 0; vm_size_t size = 0; natural_t depth = 0;
        vm_region_submap_info_data_64_t info;
        mach_msg_type_number_t count = VM_REGION_SUBMAP_INFO_COUNT_64;
        uint32_t pages = 0;

        while (true) {
            depth = 0;
            kern_return_t kr = vm_region_recurse_64(task, &addr, &size, &depth,
                (vm_region_recurse_info_t)&info, &count);
            if (kr != KERN_SUCCESS) break;
            BOOL rw = (info.protection & (VM_PROT_READ|VM_PROT_WRITE))
                      == (VM_PROT_READ|VM_PROT_WRITE);
            if (rw && size < (64ull*1024*1024)) {
                pages++;
                const uint8_t* ptr = (const uint8_t*)addr;
                size_t limit = size >= 12 ? size - 12 : 0;
                for (size_t i = 0; i < limit; i += 4) {
                    float x = *(const float*)(ptr+i);
                    float y = *(const float*)(ptr+i+4);
                    float z = *(const float*)(ptr+i+8);
                    if (isPosCandidate(x,y,z)) {
                        if (g_snap_count < g_snap_cap) {
                            g_snap[g_snap_count++] = (Vec3Cand){
                                (uintptr_t)(addr+i), x, y, z };
                        }
                    }
                }
            }
            addr += size;
            if (pages > 1000) break;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            ACLog(@"snap: %zu candidats", g_snap_count);
            size_t show = g_snap_count < 3 ? g_snap_count : 3;
            for (size_t i = 0; i < show; i++) {
                ACLog(@"%p %.1f %.1f %.1f",
                      (void*)g_snap[i].addr,
                      g_snap[i].x, g_snap[i].y, g_snap[i].z);
            }
            ACLog(@"=> bouge dans le jeu, puis DIFF");
        });
    });
}

// Garde uniquement les candidats dont au moins 1 coord a change de >1.0 et <500.
static void ACDiff(void) {
    if (g_snap_count == 0) { ACLog(@"faut faire SNAP d abord"); return; }
    ACLog(@"=== DIFF ===");
    size_t kept = 0;
    size_t show_limit = 5;
    NSMutableArray<NSString*>* samples = [NSMutableArray array];
    for (size_t i = 0; i < g_snap_count; i++) {
        uintptr_t a = g_snap[i].addr;
        float x = *(const float*)(a);
        float y = *(const float*)(a+4);
        float z = *(const float*)(a+8);
        if (!isPosCandidate(x,y,z)) continue;
        float dx = fabsf(x - g_snap[i].x);
        float dy = fabsf(y - g_snap[i].y);
        float dz = fabsf(z - g_snap[i].z);
        float maxd = fmaxf(dx, fmaxf(dy, dz));
        if (maxd > 1.0f && maxd < 500.0f) {
            // update snapshot pour prochaine iteration
            g_snap[kept] = (Vec3Cand){ a, x, y, z };
            if (samples.count < show_limit) {
                [samples addObject:
                    [NSString stringWithFormat:@"%p %.1f %.1f %.1f d=%.1f",
                     (void*)a, x, y, z, maxd]];
            }
            kept++;
        }
    }
    g_snap_count = kept;
    ACLog(@"restants = %zu", kept);
    for (NSString* s in samples) ACLog(@"%@", s);
    ACLog(@"=> bouge + DIFF encore");
}

@interface ACBtn : NSObject
+ (void)tapSnap; + (void)tapDiff; + (void)tapHide;
@end
@implementation ACBtn
+ (void)tapSnap { ACSnap(); }
+ (void)tapDiff { ACDiff(); }
+ (void)tapHide { if (g_label) g_label.hidden = !g_label.hidden; }
@end

static UIButton* mkBtn(NSString* title, UIColor* color, CGRect f, SEL sel) {
    UIButton* b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = f;
    b.backgroundColor = color;
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    b.layer.cornerRadius = 10;
    [b addTarget:[ACBtn class] action:sel
 forControlEvents:UIControlEventTouchUpInside];
    return b;
}

static void ACMakeOverlay(void) {
    UIScene* scene = [[UIApplication sharedApplication].connectedScenes anyObject];
    if (![scene isKindOfClass:[UIWindowScene class]]) return;
    UIWindowScene* ws = (UIWindowScene*)scene;

    g_win = [[ACPassWindow alloc] initWithWindowScene:ws];
    g_win.frame = ws.coordinateSpace.bounds;
    g_win.windowLevel = UIWindowLevelAlert + 100;
    g_win.backgroundColor = UIColor.clearColor;
    g_win.hidden = NO;
    UIViewController* vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.clearColor;
    g_win.rootViewController = vc;

    CGFloat W = g_win.bounds.size.width - 20;
    CGFloat H = g_win.bounds.size.height;

    g_label = [[UILabel alloc] initWithFrame:CGRectMake(10, 60, W, H - 240)];
    g_label.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
    g_label.textColor = [UIColor colorWithRed:1.0 green:0.4 blue:0.8 alpha:1.0];
    g_label.font = [UIFont fontWithName:@"Menlo" size:10];
    g_label.numberOfLines = 0;
    g_label.lineBreakMode = NSLineBreakByCharWrapping;
    g_label.userInteractionEnabled = NO;
    g_label.text = @"[ACscript v6]\nflow: SNAP -> bouge -> DIFF (x3)";
    [vc.view addSubview:g_label];

    [vc.view addSubview:mkBtn(@"SNAP",
        [UIColor colorWithRed:1 green:0.2 blue:0.6 alpha:0.95],
        CGRectMake(20,  H-140, 100, 50), @selector(tapSnap))];
    [vc.view addSubview:mkBtn(@"DIFF",
        [UIColor colorWithRed:0.4 green:0.2 blue:0.8 alpha:0.95],
        CGRectMake(140, H-140, 100, 50), @selector(tapDiff))];
    [vc.view addSubview:mkBtn(@"HIDE",
        [UIColor colorWithRed:0.2 green:0.6 blue:0.3 alpha:0.95],
        CGRectMake(260, H-140, 100, 50), @selector(tapHide))];

    ACLog(@"overlay v6 pret");
}

__attribute__((constructor))
static void ACInit(void) {
    @autoreleasepool {
        ACLog(@"=== ACscript v6 chargee ===");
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
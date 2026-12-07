// ACscript.mm — v9.0 : JS loader + Metal matrix hook.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <JavaScriptCore/JavaScriptCore.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <mach/mach.h>
#import <mach/vm_region.h>
#import <mach/vm_map.h>
#include <math.h>

static NSString* const JS_URL =
    @"https://raw.githubusercontent.com/Ayden0377/ACscript/main/js/ACscript.js";

@interface ACPassWindow : UIWindow
@end
@implementation ACPassWindow
- (UIView*)hitTest:(CGPoint)p withEvent:(UIEvent*)e {
    UIView* h = [super hitTest:p withEvent:e];
    if (h == self || h == self.rootViewController.view) return nil;
    return h;
}
@end

static NSMutableArray<NSString*>* g_lines = nil;
static UILabel*  g_label = nil;
static UIWindow* g_win   = nil;
static NSLock*   g_lock  = nil;
static JSContext* g_ctx  = nil;
static NSString* g_js_source = nil;
static NSMutableDictionary* g_storage = nil;
static NSMutableArray* g_mats = nil;
static NSLock* g_mats_lock = nil;
static NSUInteger g_mats_max = 2000;
static volatile BOOL g_mats_capturing = NO;

static void ACLog(NSString* fmt, ...) {
    va_list a; va_start(a, fmt);
    NSString* m = [[NSString alloc] initWithFormat:fmt arguments:a];
    va_end(a);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ g_lock = [NSLock new]; g_lines = [NSMutableArray array]; });
    [g_lock lock];
    [g_lines addObject:m];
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
    NSLog(@"[AC] %@", m);
}

static BOOL safeRead(uintptr_t a, void* buf, size_t n) {
    vm_size_t out = 0;
    return vm_read_overwrite(mach_task_self(),
        (vm_address_t)a, (vm_size_t)n, (vm_address_t)buf, &out) == KERN_SUCCESS && out == n;
}
static BOOL safeWrite(uintptr_t a, const void* buf, size_t n) {
    return vm_write(mach_task_self(),
        (vm_address_t)a, (vm_offset_t)buf, (mach_msg_type_number_t)n) == KERN_SUCCESS;
}

static void recordBytes(const void* bytes, NSUInteger len, NSUInteger idx, int kind) {
    if (!g_mats_capturing || !g_mats_lock) return;
    if (len < 64) return;
    const float* f = (const float*)bytes;
    NSUInteger n = len / 64;
    for (NSUInteger i = 0; i < n; i++) {
        const float* m = f + (i * 16);
        NSArray* arr = @[@(m[0]),@(m[1]),@(m[2]),@(m[3]),@(m[4]),@(m[5]),@(m[6]),@(m[7]),@(m[8]),@(m[9]),@(m[10]),@(m[11]),@(m[12]),@(m[13]),@(m[14]),@(m[15]),@(idx),@(kind)];
        [g_mats_lock lock];
        [g_mats addObject:arr];
        if (g_mats.count > g_mats_max) [g_mats removeObjectAtIndex:0];
        [g_mats_lock unlock];
    }
}

@interface AC_Hook : NSObject @end
@implementation AC_Hook
- (void)ac_setVertexBytes:(const void*)bytes length:(NSUInteger)len atIndex:(NSUInteger)idx {
    [(id)self ac_setVertexBytes:bytes length:len atIndex:idx];
    recordBytes(bytes, len, idx, 0);
}
- (void)ac_setFragmentBytes:(const void*)bytes length:(NSUInteger)len atIndex:(NSUInteger)idx {
    [(id)self ac_setFragmentBytes:bytes length:len atIndex:idx];
    recordBytes(bytes, len, idx, 1);
}
@end

static void hookInstance(Class target, SEL origSel, SEL swizSel) {
    Method origM = class_getInstanceMethod(target, origSel);
    if (!origM) return;
    Method swizM = class_getInstanceMethod([AC_Hook class], swizSel);
    if (!swizM) return;
    IMP swizIMP = method_getImplementation(swizM);
    const char* types = method_getTypeEncoding(swizM);
    if (!class_addMethod(target, swizSel, swizIMP, types)) return;
    Method newM = class_getInstanceMethod(target, swizSel);
    method_exchangeImplementations(origM, newM);
}

static void installMetalHook(void) {
    g_mats_lock = [NSLock new];
    g_mats = [NSMutableArray array];
    Protocol* p = @protocol(MTLRenderCommandEncoder);
    unsigned int count;
    Class* classes = objc_copyClassList(&count);
    int hooked = 0;
    for (unsigned int i = 0; i < count; i++) {
        Class c = classes[i];
        if (class_conformsToProtocol(c, p)) {
            hookInstance(c, @selector(setVertexBytes:length:atIndex:), @selector(ac_setVertexBytes:length:atIndex:));
            hookInstance(c, @selector(setFragmentBytes:length:atIndex:), @selector(ac_setFragmentBytes:length:atIndex:));
            hooked++;
        }
    }
    free(classes);
    ACLog(@"Metal hook: %d classes", hooked);
}

static void ACSetupJS(void) {
    g_ctx = [JSContext new];
    g_storage = [NSMutableDictionary dictionary];
    g_ctx[@"log"] = ^(NSString* s) { ACLog(@"%@", s); };
    g_ctx[@"readFloat"] = ^NSNumber*(JSValue* addr) {
        uintptr_t a = (uintptr_t)[addr toDouble];
        float v; return safeRead(a, &v, 4) ? @(v) : nil;
    };
    g_ctx[@"readFloat3"] = ^NSArray*(JSValue* addr) {
        uintptr_t a = (uintptr_t)[addr toDouble];
        float v[3]; return safeRead(a, v, 12) ? @[@(v[0]),@(v[1]),@(v[2])] : nil;
    };
    g_ctx[@"readInt"] = ^NSNumber*(JSValue* addr) {
        uintptr_t a = (uintptr_t)[addr toDouble];
        int32_t v; return safeRead(a, &v, 4) ? @(v) : nil;
    };
    g_ctx[@"writeFloat"] = ^(JSValue* addr, JSValue* val) {
        uintptr_t a = (uintptr_t)[addr toDouble];
        float v = (float)[val toDouble]; safeWrite(a, &v, 4);
    };
    g_ctx[@"scanVec3"] = ^NSArray*(JSValue* jmin, JSValue* jmax, JSValue* jneed, JSValue* jmaxPages) {
        float mn = (float)[jmin toDouble];
        float mx = (float)[jmax toDouble];
        float nd = (float)[jneed toDouble];
        int maxPages = [jmaxPages toInt32]; if (maxPages <= 0) maxPages = 1000;
        NSMutableArray* out = [NSMutableArray array];
        mach_port_t task = mach_task_self();
        vm_address_t addr = 0; vm_size_t size = 0; natural_t depth = 0;
        vm_region_submap_info_data_64_t info;
        mach_msg_type_number_t cnt = VM_REGION_SUBMAP_INFO_COUNT_64;
        int pages = 0;
        while (true) {
            depth = 0;
            if (vm_region_recurse_64(task, &addr, &size, &depth, (vm_region_recurse_info_t)&info, &cnt) != KERN_SUCCESS) break;
            BOOL rw = (info.protection & (VM_PROT_READ|VM_PROT_WRITE)) == (VM_PROT_READ|VM_PROT_WRITE);
            if (rw && size < (64ull*1024*1024)) {
                pages++;
                const uint8_t* p = (const uint8_t*)addr;
                size_t lim = size >= 12 ? size - 12 : 0;
                for (size_t i = 0; i < lim; i += 4) {
                    float x = *(const float*)(p+i);
                    float y = *(const float*)(p+i+4);
                    float z = *(const float*)(p+i+8);
                    if (isnan(x)||isnan(y)||isnan(z)) continue;
                    if (isinf(x)||isinf(y)||isinf(z)) continue;
                    float ax=fabsf(x), ay=fabsf(y), az=fabsf(z);
                    if (ax<mn||ay<mn||az<mn) continue;
                    if (ax>mx||ay>mx||az>mx) continue;
                    if (ax<nd && ay<nd && az<nd) continue;
                    [out addObject:@{@"addr":@((double)(addr+i)),@"x":@(x),@"y":@(y),@"z":@(z)}];
                    if (out.count >= 500000) return out;
                }
            }
            addr += size;
            if (pages >= maxPages) break;
        }
        return out;
    };
    g_ctx[@"matStart"] = ^() {
        [g_mats_lock lock]; [g_mats removeAllObjects]; [g_mats_lock unlock];
        g_mats_capturing = YES;
    };
    g_ctx[@"matStop"] = ^() { g_mats_capturing = NO; };
    g_ctx[@"matCount"] = ^NSNumber*() {
        [g_mats_lock lock]; NSUInteger c = g_mats.count; [g_mats_lock unlock]; return @(c);
    };
    g_ctx[@"matGet"] = ^NSArray*() {
        [g_mats_lock lock]; NSArray* c = [g_mats copy]; [g_mats_lock unlock]; return c;
    };
    g_ctx[@"setOverlayText"] = ^(NSString* t) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (g_label) g_label.text = t; });
    };
    g_ctx[@"storageSet"] = ^(NSString* k, JSValue* v) {
        g_storage[k] = [v toObject] ?: [NSNull null];
    };
    g_ctx[@"storageGet"] = ^id(NSString* k) { return g_storage[k]; };
    g_ctx[@"schedule"] = ^(JSValue* cb, JSValue* ms) {
        double delay = [ms toDouble] / 1000.0;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay*NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{ [cb callWithArguments:@[]]; });
    };
    g_ctx.exceptionHandler = ^(JSContext* c, JSValue* e) { ACLog(@"JS err: %@", e); };
    ACLog(@"JS bridges prets");
}

static void ACFetchJS(void) {
    ACLog(@"fetch JS...");
    NSString* bustUrl = [NSString stringWithFormat:@"%@?t=%ld", JS_URL, (long)[NSDate date].timeIntervalSince1970];
    NSURL* u = [NSURL URLWithString:bustUrl];
    NSURLRequest* req = [NSURLRequest requestWithURL:u cachePolicy:NSURLRequestReloadIgnoringLocalAndRemoteCacheData timeoutInterval:15];
    NSURLSessionDataTask* t = [[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData* d, NSURLResponse* r, NSError* e) {
        if (e || !d) { ACLog(@"fetch err: %@", e.localizedDescription); return; }
        g_js_source = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
        dispatch_async(dispatch_get_main_queue(), ^{
            ACLog(@"fetched %lu B", (unsigned long)d.length);
            [g_ctx evaluateScript:g_js_source];
        });
    }];
    [t resume];
}

static void ACRunJS(void) {
    if (!g_js_source) { ACLog(@"faut FETCH d abord"); return; }
    [g_ctx evaluateScript:g_js_source];
}

@interface ACBtn : NSObject
+ (void)tapFetch; + (void)tapRun; + (void)tapHide;
@end
@implementation ACBtn
+ (void)tapFetch { ACFetchJS(); }
+ (void)tapRun   { ACRunJS(); }
+ (void)tapHide  { if (g_label) g_label.hidden = !g_label.hidden; }
@end

static UIButton* mkBtn(NSString* title, UIColor* c, CGRect f, SEL sel) {
    UIButton* b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = f; b.backgroundColor = c;
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    b.layer.cornerRadius = 8;
    [b addTarget:[ACBtn class] action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

static void ACMakeOverlay(void) {
    UIScene* sc = [[UIApplication sharedApplication].connectedScenes anyObject];
    if (![sc isKindOfClass:[UIWindowScene class]]) return;
    UIWindowScene* ws = (UIWindowScene*)sc;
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
    g_label.textColor = [UIColor colorWithRed:1 green:0.4 blue:0.8 alpha:1];
    g_label.font = [UIFont fontWithName:@"Menlo" size:10];
    g_label.numberOfLines = 0;
    g_label.lineBreakMode = NSLineBreakByCharWrapping;
    g_label.userInteractionEnabled = NO;
    g_label.text = @"[ACscript v9.0 METAL]\ntape FETCH";
    [vc.view addSubview:g_label];
    [vc.view addSubview:mkBtn(@"FETCH", [UIColor colorWithRed:1 green:0.2 blue:0.6 alpha:0.95], CGRectMake(20, H-140, 90, 50), @selector(tapFetch))];
    [vc.view addSubview:mkBtn(@"RUN", [UIColor colorWithRed:0.4 green:0.2 blue:0.8 alpha:0.95], CGRectMake(130, H-140, 90, 50), @selector(tapRun))];
    [vc.view addSubview:mkBtn(@"HIDE", [UIColor colorWithRed:0.2 green:0.6 blue:0.3 alpha:0.95], CGRectMake(240, H-140, 90, 50), @selector(tapHide))];
    ACLog(@"overlay v9.0 pret");
    installMetalHook();
    ACSetupJS();
    ACFetchJS();
}

__attribute__((constructor))
static void ACInit(void) {
    @autoreleasepool {
        ACLog(@"=== ACscript v9.0 ===");
        dispatch_async(dispatch_get_main_queue(), ^{
            __block NSTimer* t = nil;
            t = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer* timer) {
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

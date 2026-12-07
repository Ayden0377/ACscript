// ACscript.mm — v10.0 : full native C++/ObjC++ menu, Metal hook, ESP debug, persistent settings.
// Built by Olivia — https://discord.gg/ojailbreaks
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <mach/mach.h>
#import <mach/vm_region.h>
#import <mach/vm_map.h>
#include <math.h>
#include <string>
#include <vector>
#include <atomic>

// ============================================================
// SETTINGS (persisted via NSUserDefaults)
// ============================================================
struct ACSettings {
    // Visuals/ESP
    bool esp_enable = true;
    bool draw_boxes = true;
    bool draw_health = true;
    bool draw_names = true;
    bool draw_server_id = false;
    bool draw_enemy_weapon = false;
    bool draw_distance = true;
    bool head_marker = false;
    bool foot_ring_3d = false;
    bool draw_skeleton = false;
    bool show_player_count = true;
    bool draw_snaplines = false;
    bool offscreen_arrows = false;
    bool vehicle_esp = false;
    bool threat_arc_360 = false;
    bool damage_numbers = false;
    // Crosshair
    bool draw_crosshair = true;
    int  crosshair_style = 0;
    bool reactive_crosshair = true;
    float crosshair_point_size = 3.5f;
    bool waypoint_3d = false;
    bool gps_ribbon = false;
    bool movement_trail = false;
    bool proximity_alert = false;
    float alert_distance = 65.0f;
    // Filter
    bool hide_dead = true;
    bool only_armed = false;
    bool highlight_tracked = true;
    float esp_range = 320.0f;
    bool threat_color_mode = true;
    bool custom_esp_colors = false;
    // Assistance
    bool infinite_clip = false;
    bool no_recoil = false;
    bool no_spread = false;
    bool fast_reload = false;
    bool rapid_fire = false;
    float fire_rate = 2.4f;
    bool extended_range = false;
    float weapon_range = 3.0f;
    // Player
    bool player_hack = false;
    float player_speed = 2.2f;
    bool fly_hack = false;
    float fly_speed = 45.0f;
    bool no_fall = false;
    bool super_jump = false;
    float jump_height = 6.0f;
    // Vehicle
    bool vehicle_hack = false;
    float vehicle_speed = 2.4f;
    float acceleration = 2.1f;
    bool instant_brake = false;
    bool super_grip = false;
    float downforce = 2.2f;
    // World
    bool sky_changer = false;
    bool sky_gradient = false;
    float sky_sensitivity = 0.72f;
    bool time_changer = false;
    float time_of_day = 23.0f;
    bool auto_time_cycle = false;
    bool night_vision = false;
    int  vision_mode = 0;
    float boost_strength = 0.62f;
    bool ambient_tint = false;
    float tint_strength = 0.28f;
    bool cinematic_vignette = false;
    bool sharpness_boost = false;
    bool view_distance_toggle = true;
    float render_distance = 450.0f;
    // Aimbot (own addition)
    bool aim_enable = false;
    bool aim_silent = true;
    float aim_fov = 120.0f;
    bool aim_target_head = true;
    // Misc / debug
    bool debug_mat_overlay = false;
    bool menu_visible = false;
    int  active_section = 0; // 0 Visuals, 1 Assist, 2 Player, 3 Teleport, 4 World, 5 Misc, 6 Customize
    int  active_tab = 0;
};

static ACSettings g_s;
static NSString* const AC_DEFAULTS_KEY = @"ACscript.v10.settings";

static void AC_saveSettings(void) {
    NSMutableData* d = [NSMutableData dataWithBytes:&g_s length:sizeof(ACSettings)];
    [[NSUserDefaults standardUserDefaults] setObject:d forKey:AC_DEFAULTS_KEY];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
static void AC_loadSettings(void) {
    NSData* d = [[NSUserDefaults standardUserDefaults] dataForKey:AC_DEFAULTS_KEY];
    if (d && d.length == sizeof(ACSettings)) memcpy(&g_s, d.bytes, sizeof(ACSettings));
}

// ============================================================
// LOGGER (small stderr + ring to on-screen label when debug)
// ============================================================
static NSMutableArray<NSString*>* g_log_lines = nil;
static NSLock* g_log_lock = nil;
static UILabel* g_log_label = nil;

static void ACLog(NSString* fmt, ...) {
    va_list a; va_start(a, fmt);
    NSString* m = [[NSString alloc] initWithFormat:fmt arguments:a];
    va_end(a);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ g_log_lock = [NSLock new]; g_log_lines = [NSMutableArray array]; });
    [g_log_lock lock];
    [g_log_lines addObject:m];
    while (g_log_lines.count > 16) [g_log_lines removeObjectAtIndex:0];
    NSString* j = [g_log_lines componentsJoinedByString:@"\n"];
    [g_log_lock unlock];
    dispatch_async(dispatch_get_main_queue(), ^{ if (g_log_label) g_log_label.text = j; });
    NSLog(@"[AC] %@", m);
}

// ============================================================
// MEMORY I/O (vm_read_overwrite / vm_write)
// ============================================================
static BOOL ACsafeRead(uintptr_t a, void* buf, size_t n) {
    vm_size_t out = 0;
    return vm_read_overwrite(mach_task_self(),
        (vm_address_t)a, (vm_size_t)n, (vm_address_t)buf, &out) == KERN_SUCCESS && out == n;
}
static BOOL ACsafeWrite(uintptr_t a, const void* buf, size_t n) {
    return vm_write(mach_task_self(),
        (vm_address_t)a, (vm_offset_t)buf, (mach_msg_type_number_t)n) == KERN_SUCCESS;
}

// ============================================================
// METAL HOOK — captures view/model matrices pushed as bytes
// ============================================================
struct ACMat { float m[16]; NSUInteger idx; int kind; };

static std::vector<ACMat>* g_mats = nullptr;
static NSLock* g_mats_lock = nil;
static std::atomic<bool> g_mats_capture{true};
static const size_t MATS_MAX = 4096;

// Last view matrix snapshot (16 floats) and last proj matrix snapshot
static float g_view_mat[16] = {0};
static float g_proj_mat[16] = {0};
static std::atomic<bool> g_have_view{false};
static std::atomic<bool> g_have_proj{false};

static inline bool isAffine(const float* m) {
    return fabsf(m[3]) < 0.001f && fabsf(m[7]) < 0.001f &&
           fabsf(m[11]) < 0.001f && fabsf(m[15] - 1.0f) < 0.001f;
}
static inline bool isProjection(const float* m) {
    // Typical perspective: m[11]==-1 or +-1 and m[15]==0
    return fabsf(m[15]) < 0.01f && (fabsf(fabsf(m[11]) - 1.0f) < 0.01f);
}

static void ACrecordMatrix(const float* m, NSUInteger idx, int kind) {
    if (!g_mats_capture.load()) return;
    if (!g_mats_lock || !g_mats) return;
    ACMat x; memcpy(x.m, m, sizeof(x.m)); x.idx = idx; x.kind = kind;
    [g_mats_lock lock];
    if (g_mats->size() >= MATS_MAX) g_mats->erase(g_mats->begin());
    g_mats->push_back(x);
    [g_mats_lock unlock];

    // Heuristic classification
    if (isAffine(m)) {
        // Stable view matrix candidate: same values pushed per-frame many times
        // For now assume the first affine with large translation is the view.
        memcpy(g_view_mat, m, sizeof(g_view_mat));
        g_have_view.store(true);
    } else if (isProjection(m)) {
        memcpy(g_proj_mat, m, sizeof(g_proj_mat));
        g_have_proj.store(true);
    }
}

static void ACrecordBytes(const void* bytes, NSUInteger len, NSUInteger idx, int kind) {
    if (len < 64) return;
    const float* f = (const float*)bytes;
    NSUInteger n = len / 64;
    for (NSUInteger i = 0; i < n; i++) ACrecordMatrix(f + i * 16, idx, kind);
}

@interface AC_Hook : NSObject @end
@implementation AC_Hook
- (void)ac_setVertexBytes:(const void*)bytes length:(NSUInteger)len atIndex:(NSUInteger)idx {
    [(id)self ac_setVertexBytes:bytes length:len atIndex:idx];
    ACrecordBytes(bytes, len, idx, 0);
}
- (void)ac_setFragmentBytes:(const void*)bytes length:(NSUInteger)len atIndex:(NSUInteger)idx {
    [(id)self ac_setFragmentBytes:bytes length:len atIndex:idx];
    ACrecordBytes(bytes, len, idx, 1);
}
@end

static void ACswizzle(Class target, SEL origSel, SEL swizSel) {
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

static void ACinstallMetalHook(void) {
    g_mats_lock = [NSLock new];
    g_mats = new std::vector<ACMat>();
    g_mats->reserve(MATS_MAX);
    Protocol* p = @protocol(MTLRenderCommandEncoder);
    unsigned int count = 0;
    Class* classes = objc_copyClassList(&count);
    int hooked = 0;
    for (unsigned int i = 0; i < count; i++) {
        Class c = classes[i];
        if (class_conformsToProtocol(c, p)) {
            ACswizzle(c, @selector(setVertexBytes:length:atIndex:),   @selector(ac_setVertexBytes:length:atIndex:));
            ACswizzle(c, @selector(setFragmentBytes:length:atIndex:), @selector(ac_setFragmentBytes:length:atIndex:));
            hooked++;
        }
    }
    free(classes);
    ACLog(@"Metal hook: %d classes", hooked);
}

// ============================================================
// WORLD -> SCREEN PROJECTION
// ============================================================
static inline void mat4_mul_vec4(const float* m, const float* v, float* o) {
    o[0] = m[0]*v[0] + m[4]*v[1] + m[8] *v[2] + m[12]*v[3];
    o[1] = m[1]*v[0] + m[5]*v[1] + m[9] *v[2] + m[13]*v[3];
    o[2] = m[2]*v[0] + m[6]*v[1] + m[10]*v[2] + m[14]*v[3];
    o[3] = m[3]*v[0] + m[7]*v[1] + m[11]*v[2] + m[15]*v[3];
}

static bool ACworldToScreen(const float world[3], CGFloat sw, CGFloat sh, CGPoint* out) {
    if (!g_have_view.load() || !g_have_proj.load()) return false;
    float v[4] = { world[0], world[1], world[2], 1.0f };
    float eye[4], clip[4];
    mat4_mul_vec4(g_view_mat, v, eye);
    mat4_mul_vec4(g_proj_mat, eye, clip);
    if (clip[3] <= 0.01f) return false;
    float ndc_x = clip[0] / clip[3];
    float ndc_y = clip[1] / clip[3];
    out->x = (ndc_x * 0.5f + 0.5f) * sw;
    out->y = (1.0f - (ndc_y * 0.5f + 0.5f)) * sh;
    return true;
}

// ============================================================
// ESP OVERLAY LAYER
// ============================================================
@interface ACESPView : UIView
@property (nonatomic, strong) CADisplayLink* link;
@end
@implementation ACESPView
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;
        self.opaque = NO;
        self.contentMode = UIViewContentModeRedraw;
        _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
        _link.preferredFramesPerSecond = 30;
        [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    return self;
}
- (void)tick { [self setNeedsDisplay]; }
- (void)dealloc { [_link invalidate]; }

- (void)drawRect:(CGRect)rect {
    if (!g_s.esp_enable) return;
    CGContextRef cx = UIGraphicsGetCurrentContext();
    if (!cx) return;
    CGFloat W = self.bounds.size.width;
    CGFloat H = self.bounds.size.height;

    // Crosshair
    if (g_s.draw_crosshair) {
        CGContextSetStrokeColorWithColor(cx, [UIColor colorWithRed:1 green:0.3 blue:0.9 alpha:0.9].CGColor);
        CGContextSetLineWidth(cx, 1.5);
        CGFloat r = g_s.crosshair_point_size * 2.0f;
        CGContextMoveToPoint(cx, W*0.5 - r, H*0.5);
        CGContextAddLineToPoint(cx, W*0.5 + r, H*0.5);
        CGContextMoveToPoint(cx, W*0.5, H*0.5 - r);
        CGContextAddLineToPoint(cx, W*0.5, H*0.5 + r);
        CGContextStrokePath(cx);
    }

    // FOV circle for aimbot
    if (g_s.aim_enable && g_s.aim_fov > 10.0f) {
        CGContextSetStrokeColorWithColor(cx, [UIColor colorWithRed:0.3 green:0.9 blue:1 alpha:0.35].CGColor);
        CGContextSetLineWidth(cx, 1.0);
        CGContextStrokeEllipseInRect(cx, CGRectMake(W*0.5 - g_s.aim_fov, H*0.5 - g_s.aim_fov, g_s.aim_fov*2, g_s.aim_fov*2));
    }

    // Debug: draw translations of unique affine matrices as pink dots
    if (g_s.debug_mat_overlay && g_mats_lock && g_mats) {
        [g_mats_lock lock];
        std::vector<ACMat> snap = *g_mats;
        [g_mats_lock unlock];
        int drawn = 0;
        CGContextSetFillColorWithColor(cx, [UIColor colorWithRed:0 green:1 blue:0.5 alpha:0.85].CGColor);
        for (size_t i = 0; i < snap.size() && drawn < 60; i++) {
            const ACMat& x = snap[i];
            if (!isAffine(x.m)) continue;
            // Display tx/ty at bottom
            CGFloat px = 20 + (fmodf(fabsf(x.m[12]), 300.0f));
            CGFloat py = H - 180 + (fmodf(fabsf(x.m[14]), 160.0f));
            CGContextFillEllipseInRect(cx, CGRectMake(px-2, py-2, 4, 4));
            drawn++;
        }

        // Status line
        NSString* info = [NSString stringWithFormat:@"view=%@ proj=%@ mats=%zu",
            g_have_view.load() ? @"Y" : @"N",
            g_have_proj.load() ? @"Y" : @"N",
            snap.size()];
        NSDictionary* attrs = @{NSFontAttributeName:[UIFont fontWithName:@"Menlo" size:11],
                                NSForegroundColorAttributeName:[UIColor colorWithRed:0 green:1 blue:0.5 alpha:1]};
        [info drawAtPoint:CGPointMake(10, H - 30) withAttributes:attrs];
    }

    // Placeholder entity list hook: currently empty because entity list offset unknown.
    // Once offsets are identified, iterate entities here and call ACworldToScreen.
}
@end

// ============================================================
// MENU UI — multi-section sidebar + tab + rows
// ============================================================
static UIWindow*   g_win    = nil;
static UIView*     g_menu_root = nil;
static ACESPView*  g_esp    = nil;
static UIView*     g_content_host = nil;

@interface ACPassWindow : UIWindow
@end
@implementation ACPassWindow
- (UIView*)hitTest:(CGPoint)p withEvent:(UIEvent*)e {
    UIView* h = [super hitTest:p withEvent:e];
    if (h == self || h == self.rootViewController.view) return nil;
    return h;
}
@end

static UIColor* COL_BG(void)        { return [UIColor colorWithWhite:0.05 alpha:0.96]; }
static UIColor* COL_PANEL(void)     { return [UIColor colorWithWhite:0.09 alpha:1.0]; }
static UIColor* COL_ROW(void)       { return [UIColor colorWithWhite:0.14 alpha:1.0]; }
static UIColor* COL_ACCENT(void)    { return [UIColor colorWithRed:0.35 green:0.85 blue:0.95 alpha:1]; }
static UIColor* COL_TEXT(void)      { return [UIColor whiteColor]; }
static UIColor* COL_TEXT_DIM(void)  { return [UIColor colorWithWhite:0.6 alpha:1]; }
static UIColor* COL_CHECK(void)     { return [UIColor colorWithRed:0.35 green:0.85 blue:0.95 alpha:1]; }

// -- Toggle row control
@interface ACToggleRow : UIView
@property (nonatomic, copy) NSString* key;
@property (nonatomic, assign) bool* flagPtr;
@property (nonatomic, strong) UILabel* titleLabel;
@property (nonatomic, strong) UIView* box;
@property (nonatomic, strong) UIView* dot;
@end
@implementation ACToggleRow
- (instancetype)initWithTitle:(NSString*)t flag:(bool*)f {
    if ((self = [super initWithFrame:CGRectZero])) {
        _flagPtr = f;
        _titleLabel = [UILabel new];
        _titleLabel.text = t;
        _titleLabel.textColor = COL_TEXT();
        _titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
        [self addSubview:_titleLabel];
        _box = [UIView new];
        _box.backgroundColor = [UIColor colorWithWhite:0.2 alpha:1];
        _box.layer.cornerRadius = 4;
        [self addSubview:_box];
        _dot = [UIView new];
        _dot.backgroundColor = COL_CHECK();
        _dot.layer.cornerRadius = 2;
        [_box addSubview:_dot];
        UITapGestureRecognizer* g = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)];
        [self addGestureRecognizer:g];
        [self refresh];
    }
    return self;
}
- (void)layoutSubviews {
    CGFloat W = self.bounds.size.width, H = self.bounds.size.height;
    _box.frame = CGRectMake(6, (H-16)/2, 16, 16);
    _dot.frame = CGRectMake(3, 3, 10, 10);
    _titleLabel.frame = CGRectMake(32, 0, W - 40, H);
}
- (void)refresh {
    _dot.hidden = !(_flagPtr && *_flagPtr);
    _box.backgroundColor = (_flagPtr && *_flagPtr) ? [UIColor colorWithWhite:0.25 alpha:1] : [UIColor colorWithWhite:0.18 alpha:1];
}
- (void)tapped {
    if (!_flagPtr) return;
    *_flagPtr = !*_flagPtr;
    [self refresh];
    AC_saveSettings();
}
@end

// -- Slider row
@interface ACSliderRow : UIView
@property (nonatomic, assign) float* valPtr;
@property (nonatomic, assign) float vmin, vmax;
@property (nonatomic, strong) UILabel* titleLabel;
@property (nonatomic, strong) UILabel* valueLabel;
@property (nonatomic, strong) UISlider* slider;
@end
@implementation ACSliderRow
- (instancetype)initWithTitle:(NSString*)t value:(float*)v min:(float)mn max:(float)mx {
    if ((self = [super initWithFrame:CGRectZero])) {
        _valPtr = v; _vmin = mn; _vmax = mx;
        _titleLabel = [UILabel new];
        _titleLabel.text = t;
        _titleLabel.textColor = COL_TEXT();
        _titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
        [self addSubview:_titleLabel];
        _valueLabel = [UILabel new];
        _valueLabel.textColor = COL_TEXT_DIM();
        _valueLabel.font = [UIFont systemFontOfSize:11];
        _valueLabel.textAlignment = NSTextAlignmentRight;
        [self addSubview:_valueLabel];
        _slider = [[UISlider alloc] init];
        _slider.minimumValue = mn;
        _slider.maximumValue = mx;
        _slider.value = v ? *v : mn;
        _slider.minimumTrackTintColor = COL_ACCENT();
        _slider.thumbTintColor = [UIColor whiteColor];
        [_slider addTarget:self action:@selector(changed) forControlEvents:UIControlEventValueChanged];
        [self addSubview:_slider];
        [self refresh];
    }
    return self;
}
- (void)layoutSubviews {
    CGFloat W = self.bounds.size.width, H = self.bounds.size.height;
    _titleLabel.frame = CGRectMake(6, 2, W*0.55 - 10, H*0.5);
    _valueLabel.frame = CGRectMake(W*0.55, 2, W*0.45 - 6, H*0.5);
    _slider.frame = CGRectMake(6, H*0.5, W - 12, H*0.5);
}
- (void)refresh {
    if (!_valPtr) return;
    _valueLabel.text = [NSString stringWithFormat:@"%.2f", *_valPtr];
    _slider.value = *_valPtr;
}
- (void)changed {
    if (!_valPtr) return;
    *_valPtr = _slider.value;
    [self refresh];
    AC_saveSettings();
}
@end

// -- Section definitions
struct ACSection {
    NSString* name;
    NSString* glyph;
};
static ACSection kSections[] = {
    {@"Visuals",    @"V"},
    {@"Assistance", @"+"},
    {@"Player",     @"P"},
    {@"Teleport",   @"T"},
    {@"World",      @"W"},
    {@"Misc",       @"M"},
    {@"Customize",  @"C"},
};
static const int kSectionsCount = sizeof(kSections)/sizeof(kSections[0]);

// Build the right-side content pane for a given section/tab
static void ACbuildContent(UIView* host) {
    for (UIView* sub in [host.subviews copy]) [sub removeFromSuperview];

    CGFloat W = host.bounds.size.width;
    __block CGFloat yCursor = 8;
    const CGFloat rowH = 26;
    const CGFloat gap = 2;

    auto addToggle = ^(NSString* title, bool* ptr){
        ACToggleRow* r = [[ACToggleRow alloc] initWithTitle:title flag:ptr];
        r.frame = CGRectMake(0, yCursor, W, rowH);
        [host addSubview:r];
        yCursor += rowH + gap;
    };
    auto addSlider = ^(NSString* title, float* ptr, float mn, float mx){
        ACSliderRow* r = [[ACSliderRow alloc] initWithTitle:title value:ptr min:mn max:mx];
        r.frame = CGRectMake(0, yCursor, W, rowH * 1.6f);
        [host addSubview:r];
        yCursor += rowH * 1.6f + gap;
    };
    auto addHeader = ^(NSString* title){
        UILabel* l = [UILabel new];
        l.text = [title uppercaseString];
        l.textColor = COL_ACCENT();
        l.font = [UIFont systemFontOfSize:10 weight:UIFontWeightBold];
        l.frame = CGRectMake(6, yCursor, W-12, 18);
        [host addSubview:l];
        yCursor += 20;
    };

    int sec = g_s.active_section;
    int tab = g_s.active_tab;

    if (sec == 0) { // Visuals: ESP / HUD / Crosshair / Filter
        if (tab == 0) {
            addHeader(@"ESP");
            addToggle(@"Enable ESP",        &g_s.esp_enable);
            addToggle(@"Draw Boxes",        &g_s.draw_boxes);
            addToggle(@"Draw Health",       &g_s.draw_health);
            addToggle(@"Draw Names",        &g_s.draw_names);
            addToggle(@"Draw Server ID",    &g_s.draw_server_id);
            addToggle(@"Draw Enemy Weapon", &g_s.draw_enemy_weapon);
            addToggle(@"Draw Distance",     &g_s.draw_distance);
            addToggle(@"Head Marker",       &g_s.head_marker);
            addToggle(@"Foot Ring 3D",      &g_s.foot_ring_3d);
            addToggle(@"Draw Skeleton",     &g_s.draw_skeleton);
            addToggle(@"Show Player Count", &g_s.show_player_count);
            addToggle(@"Draw Snaplines",    &g_s.draw_snaplines);
            addToggle(@"Offscreen Arrows",  &g_s.offscreen_arrows);
            addToggle(@"Vehicle ESP",       &g_s.vehicle_esp);
            addToggle(@"Threat Arc 360°",   &g_s.threat_arc_360);
            addToggle(@"Damage Numbers",    &g_s.damage_numbers);
        } else if (tab == 1) {
            addHeader(@"HUD");
            addToggle(@"Show Player Count", &g_s.show_player_count);
            addToggle(@"Damage Numbers",    &g_s.damage_numbers);
        } else if (tab == 2) {
            addHeader(@"CROSSHAIR");
            addToggle(@"Draw Crosshair",    &g_s.draw_crosshair);
            addToggle(@"Reactive",          &g_s.reactive_crosshair);
            addSlider(@"Point Size",        &g_s.crosshair_point_size, 1.0f, 10.0f);
            addToggle(@"3D Waypoint Beacons", &g_s.waypoint_3d);
            addToggle(@"3D GPS Ribbon",     &g_s.gps_ribbon);
            addToggle(@"3D Movement Trail", &g_s.movement_trail);
            addToggle(@"Proximity Alert",   &g_s.proximity_alert);
            addSlider(@"Alert Distance (m)", &g_s.alert_distance, 10.0f, 300.0f);
        } else if (tab == 3) {
            addHeader(@"FILTER");
            addToggle(@"Hide Dead Players", &g_s.hide_dead);
            addToggle(@"Only Armed Players", &g_s.only_armed);
            addToggle(@"Highlight Tracked", &g_s.highlight_tracked);
            addSlider(@"ESP Range (m)",     &g_s.esp_range, 20.0f, 600.0f);
            addToggle(@"Threat Color Mode", &g_s.threat_color_mode);
            addToggle(@"Custom ESP Colors", &g_s.custom_esp_colors);
        }
    } else if (sec == 1) { // Assistance: General / Weapons
        if (tab == 0) {
            addHeader(@"GENERAL");
            addToggle(@"Aimbot Enable",     &g_s.aim_enable);
            addToggle(@"Silent Aim",        &g_s.aim_silent);
            addToggle(@"Target Head",       &g_s.aim_target_head);
            addSlider(@"Aim FOV (px)",      &g_s.aim_fov, 20.0f, 400.0f);
        } else {
            addHeader(@"WEAPONS");
            addToggle(@"Infinite Clip",     &g_s.infinite_clip);
            addToggle(@"No Recoil",         &g_s.no_recoil);
            addToggle(@"No Spread",         &g_s.no_spread);
            addToggle(@"Fast Reload",       &g_s.fast_reload);
            addToggle(@"Rapid Fire",        &g_s.rapid_fire);
            addSlider(@"Fire Rate",         &g_s.fire_rate, 0.5f, 10.0f);
            addToggle(@"Extended Range",    &g_s.extended_range);
            addSlider(@"Weapon Range (x)",  &g_s.weapon_range, 1.0f, 10.0f);
        }
    } else if (sec == 2) { // Player: Movement / Camera / Vehicle / List
        if (tab == 0) {
            addHeader(@"MOVEMENT");
            addToggle(@"Player Hack",       &g_s.player_hack);
            addSlider(@"Player Speed (x)",  &g_s.player_speed, 1.0f, 10.0f);
            addToggle(@"Fly Hack",          &g_s.fly_hack);
            addSlider(@"Fly Speed (m/s)",   &g_s.fly_speed, 5.0f, 200.0f);
            addToggle(@"No Fall / Anti-Ragdoll", &g_s.no_fall);
            addToggle(@"Super Jump",        &g_s.super_jump);
            addSlider(@"Jump Height (m)",   &g_s.jump_height, 1.0f, 30.0f);
        } else if (tab == 1) {
            addHeader(@"CAMERA");
            addToggle(@"Draw Crosshair",    &g_s.draw_crosshair);
            addSlider(@"Crosshair Size",    &g_s.crosshair_point_size, 1.0f, 10.0f);
        } else if (tab == 2) {
            addHeader(@"VEHICLE");
            addToggle(@"Vehicle Hack",      &g_s.vehicle_hack);
            addSlider(@"Vehicle Speed (x)", &g_s.vehicle_speed, 1.0f, 10.0f);
            addSlider(@"Acceleration (x)",  &g_s.acceleration, 1.0f, 10.0f);
            addToggle(@"Instant Brake",     &g_s.instant_brake);
            addToggle(@"Super Grip",        &g_s.super_grip);
            addSlider(@"Downforce (x)",     &g_s.downforce, 1.0f, 10.0f);
        } else if (tab == 3) {
            addHeader(@"PLAYER LIST");
            UILabel* empty = [UILabel new];
            empty.text = @"— entity list offsets non trouvés —\nActive Debug Matrix overlay (Misc)\npour aider l'identification.";
            empty.textColor = COL_TEXT_DIM();
            empty.font = [UIFont systemFontOfSize:11];
            empty.numberOfLines = 0;
            empty.frame = CGRectMake(6, yCursor, W-12, 80);
            [host addSubview:empty];
        }
    } else if (sec == 3) { // Teleport
        addHeader(@"TELEPORT");
        UILabel* l = [UILabel new];
        l.text = @"Teleport nécessite le pointeur Player.\nIdentification en cours.";
        l.textColor = COL_TEXT_DIM();
        l.font = [UIFont systemFontOfSize:11];
        l.numberOfLines = 0;
        l.frame = CGRectMake(6, yCursor, W-12, 60);
        [host addSubview:l];
    } else if (sec == 4) { // World
        if (tab == 0) {
            addHeader(@"SKY & TIME");
            addToggle(@"Sky Changer",       &g_s.sky_changer);
            addToggle(@"Sky Gradient",      &g_s.sky_gradient);
            addSlider(@"Sky Sensitivity",   &g_s.sky_sensitivity, 0.0f, 1.0f);
            addToggle(@"Time Changer",      &g_s.time_changer);
            addSlider(@"Time of Day (h)",   &g_s.time_of_day, 0.0f, 24.0f);
            addToggle(@"Auto Time Cycle",   &g_s.auto_time_cycle);
        } else {
            addHeader(@"VISION & FX");
            addToggle(@"Night Vision",      &g_s.night_vision);
            addSlider(@"Boost Strength",    &g_s.boost_strength, 0.0f, 2.0f);
            addToggle(@"Ambient Tint",      &g_s.ambient_tint);
            addSlider(@"Tint Strength",     &g_s.tint_strength, 0.0f, 1.0f);
            addToggle(@"Cinematic Vignette", &g_s.cinematic_vignette);
            addToggle(@"Sharpness Boost",   &g_s.sharpness_boost);
            addToggle(@"View Distance",     &g_s.view_distance_toggle);
            addSlider(@"Render Distance (m)", &g_s.render_distance, 50.0f, 1000.0f);
        }
    } else if (sec == 5) { // Misc
        addHeader(@"DEBUG");
        addToggle(@"Matrix Debug Overlay", &g_s.debug_mat_overlay);
        UILabel* l = [UILabel new];
        l.text = @"Debug overlay dessine translations\ndes matrices affines en points verts.\nUtile pour identifier View matrix.";
        l.textColor = COL_TEXT_DIM();
        l.font = [UIFont systemFontOfSize:10];
        l.numberOfLines = 0;
        l.frame = CGRectMake(6, yCursor, W-12, 50);
        [host addSubview:l];
    } else if (sec == 6) { // Customize
        addHeader(@"APPEARANCE");
        UILabel* l = [UILabel new];
        l.text = @"Customize UI arrive en v10.1";
        l.textColor = COL_TEXT_DIM();
        l.font = [UIFont systemFontOfSize:11];
        l.frame = CGRectMake(6, yCursor, W-12, 30);
        [host addSubview:l];
    }
}

// -- Section button
@interface ACSectionBtn : UIButton
@property (nonatomic, assign) int sectionIndex;
@end
@implementation ACSectionBtn @end

@interface ACTabBtn : UIButton
@property (nonatomic, assign) int tabIndex;
@end
@implementation ACTabBtn @end

@class ACMenuBuilder;
static ACMenuBuilder* g_menu = nil;

@interface ACMenuBuilder : NSObject
- (void)buildInRoot:(UIView*)root;
- (void)refreshTabs;
- (void)refreshContent;
- (void)onSectionTapped:(ACSectionBtn*)b;
- (void)onTabTapped:(ACTabBtn*)b;
@property (nonatomic, weak) UIView* sidebar;
@property (nonatomic, weak) UIView* tabBar;
@property (nonatomic, weak) UIView* contentHost;
@end
@implementation ACMenuBuilder
- (void)buildInRoot:(UIView*)root {
    for (UIView* sub in [root.subviews copy]) [sub removeFromSuperview];
    root.backgroundColor = COL_BG();
    root.layer.cornerRadius = 10;
    root.layer.borderColor = [UIColor colorWithWhite:0.2 alpha:1].CGColor;
    root.layer.borderWidth = 1;
    root.clipsToBounds = YES;

    CGFloat W = root.bounds.size.width;
    CGFloat H = root.bounds.size.height;

    // Title bar
    UILabel* title = [UILabel new];
    title.text = @"  ACscript";
    title.textColor = COL_TEXT();
    title.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    title.frame = CGRectMake(0, 0, W, 30);
    title.backgroundColor = COL_PANEL();
    [root addSubview:title];

    // Close button
    UIButton* close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.frame = CGRectMake(W - 34, 4, 26, 22);
    [close setTitle:@"✕" forState:UIControlStateNormal];
    [close setTitleColor:COL_TEXT_DIM() forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    [close addTarget:self action:@selector(hideMenu) forControlEvents:UIControlEventTouchUpInside];
    [root addSubview:close];

    // Sidebar
    const CGFloat SIDEBAR_W = 110;
    UIView* sidebar = [[UIView alloc] initWithFrame:CGRectMake(0, 30, SIDEBAR_W, H - 30)];
    sidebar.backgroundColor = COL_PANEL();
    [root addSubview:sidebar];
    self.sidebar = sidebar;

    for (int i = 0; i < kSectionsCount; i++) {
        ACSectionBtn* b = [ACSectionBtn buttonWithType:UIButtonTypeSystem];
        b.sectionIndex = i;
        b.frame = CGRectMake(0, i * 34, SIDEBAR_W, 32);
        [b setTitle:[NSString stringWithFormat:@"  %@", kSections[i].name] forState:UIControlStateNormal];
        [b setTitleColor:(i == g_s.active_section ? COL_ACCENT() : COL_TEXT_DIM()) forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:12 weight:(i == g_s.active_section ? UIFontWeightBold : UIFontWeightRegular)];
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        b.backgroundColor = (i == g_s.active_section) ? COL_ROW() : [UIColor clearColor];
        [b addTarget:self action:@selector(onSectionTapped:) forControlEvents:UIControlEventTouchUpInside];
        [sidebar addSubview:b];
    }

    // Tab bar
    const CGFloat TABBAR_H = 32;
    UIView* tabBar = [[UIView alloc] initWithFrame:CGRectMake(SIDEBAR_W, 30, W - SIDEBAR_W, TABBAR_H)];
    tabBar.backgroundColor = COL_PANEL();
    [root addSubview:tabBar];
    self.tabBar = tabBar;

    // Content host (scrollable)
    UIScrollView* sv = [[UIScrollView alloc] initWithFrame:CGRectMake(SIDEBAR_W, 30 + TABBAR_H, W - SIDEBAR_W, H - 30 - TABBAR_H)];
    sv.backgroundColor = COL_BG();
    sv.alwaysBounceVertical = YES;
    [root addSubview:sv];
    UIView* host = [[UIView alloc] initWithFrame:CGRectMake(0, 0, sv.bounds.size.width, 1200)];
    host.backgroundColor = COL_BG();
    [sv addSubview:host];
    sv.contentSize = CGSizeMake(sv.bounds.size.width, 1200);
    self.contentHost = host;

    [self refreshTabs];
    [self refreshContent];
}

- (NSArray<NSString*>*)tabsForSection:(int)sec {
    switch (sec) {
        case 0: return @[@"ESP", @"HUD", @"Crosshair", @"Filter"];
        case 1: return @[@"General", @"Weapons"];
        case 2: return @[@"Movement", @"Camera", @"Vehicle", @"List"];
        case 3: return @[@"Teleport"];
        case 4: return @[@"Sky & Time", @"Vision & FX"];
        case 5: return @[@"Settings", @"Profiles"];
        case 6: return @[@"Appearance", @"Graphics", @"Hitmarkers"];
    }
    return @[];
}

- (void)refreshTabs {
    UIView* tb = self.tabBar;
    if (!tb) return;
    for (UIView* v in [tb.subviews copy]) [v removeFromSuperview];
    NSArray<NSString*>* tabs = [self tabsForSection:g_s.active_section];
    if (g_s.active_tab >= (int)tabs.count) g_s.active_tab = 0;
    CGFloat W = tb.bounds.size.width;
    CGFloat btnW = MIN(90, W / MAX(1, (int)tabs.count));
    for (int i = 0; i < (int)tabs.count; i++) {
        ACTabBtn* t = [ACTabBtn buttonWithType:UIButtonTypeSystem];
        t.tabIndex = i;
        t.frame = CGRectMake(i * btnW, 0, btnW, tb.bounds.size.height);
        [t setTitle:tabs[i] forState:UIControlStateNormal];
        [t setTitleColor:(i == g_s.active_tab ? COL_TEXT() : COL_TEXT_DIM()) forState:UIControlStateNormal];
        t.titleLabel.font = [UIFont systemFontOfSize:12 weight:(i == g_s.active_tab ? UIFontWeightBold : UIFontWeightRegular)];
        if (i == g_s.active_tab) {
            UIView* bar = [[UIView alloc] initWithFrame:CGRectMake(0, tb.bounds.size.height - 2, btnW, 2)];
            bar.backgroundColor = COL_ACCENT();
            [t addSubview:bar];
        }
        [t addTarget:self action:@selector(onTabTapped:) forControlEvents:UIControlEventTouchUpInside];
        [tb addSubview:t];
    }
}

- (void)refreshContent {
    if (self.contentHost) ACbuildContent(self.contentHost);
}

- (void)onSectionTapped:(ACSectionBtn*)b {
    g_s.active_section = b.sectionIndex;
    g_s.active_tab = 0;
    AC_saveSettings();
    [self buildInRoot:g_menu_root];
}
- (void)onTabTapped:(ACTabBtn*)b {
    g_s.active_tab = b.tabIndex;
    AC_saveSettings();
    [self refreshTabs];
    [self refreshContent];
}
- (void)hideMenu {
    g_s.menu_visible = false;
    AC_saveSettings();
    g_menu_root.hidden = YES;
}
@end

// ============================================================
// TRIPLE-TAP GESTURE to toggle menu
// ============================================================
@interface ACGestureDelegate : NSObject <UIGestureRecognizerDelegate>
+ (void)onTripleTap;
@end
@implementation ACGestureDelegate
+ (void)onTripleTap {
    g_s.menu_visible = !g_s.menu_visible;
    AC_saveSettings();
    if (!g_menu_root) return;
    g_menu_root.hidden = !g_s.menu_visible;
    if (g_s.menu_visible && g_menu) [g_menu buildInRoot:g_menu_root];
}
@end

// ============================================================
// OVERLAY SETUP
// ============================================================
static UIView* g_tap_catcher = nil;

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
    CGFloat W = g_win.bounds.size.width;
    CGFloat H = g_win.bounds.size.height;

    // ESP view (full screen, user interaction off)
    g_esp = [[ACESPView alloc] initWithFrame:CGRectMake(0, 0, W, H)];
    [vc.view addSubview:g_esp];

    // Log label (debug, top-left small)
    g_log_label = [[UILabel alloc] initWithFrame:CGRectMake(6, 40, 300, 180)];
    g_log_label.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
    g_log_label.textColor = [UIColor colorWithRed:1 green:0.4 blue:0.85 alpha:1];
    g_log_label.font = [UIFont fontWithName:@"Menlo" size:9];
    g_log_label.numberOfLines = 0;
    g_log_label.layer.cornerRadius = 4;
    g_log_label.clipsToBounds = YES;
    g_log_label.userInteractionEnabled = NO;
    [vc.view addSubview:g_log_label];

    // Menu root
    CGFloat MW = MIN(560, W - 40);
    CGFloat MH = MIN(400, H - 100);
    g_menu_root = [[UIView alloc] initWithFrame:CGRectMake((W - MW)/2, (H - MH)/2, MW, MH)];
    g_menu_root.hidden = !g_s.menu_visible;
    [vc.view addSubview:g_menu_root];

    g_menu = [ACMenuBuilder new];
    [g_menu buildInRoot:g_menu_root];

    // Floating MENU button (bottom-right)
    UIButton* mbtn = [UIButton buttonWithType:UIButtonTypeSystem];
    mbtn.frame = CGRectMake(W - 76, H - 110, 60, 36);
    [mbtn setTitle:@"MENU" forState:UIControlStateNormal];
    [mbtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    mbtn.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    mbtn.backgroundColor = [UIColor colorWithRed:0.35 green:0.85 blue:0.95 alpha:0.9];
    mbtn.layer.cornerRadius = 6;
    [mbtn addTarget:[ACGestureDelegate class] action:@selector(onTripleTap) forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:mbtn];

    // Triple-tap (3 fingers) anywhere to toggle menu
    UITapGestureRecognizer* tri = [[UITapGestureRecognizer alloc] initWithTarget:[ACGestureDelegate class] action:@selector(onTripleTap)];
    tri.numberOfTouchesRequired = 3;
    tri.numberOfTapsRequired = 1;
    [vc.view addGestureRecognizer:tri];

    ACLog(@"=== ACscript v10.0 ===");
    ACLog(@"menu %@", g_s.menu_visible ? @"OPEN" : @"caché (3-doigts tap ou MENU)");
    ACinstallMetalHook();
}

// ============================================================
// CONSTRUCTOR
// ============================================================
__attribute__((constructor))
static void ACInit(void) {
    @autoreleasepool {
        AC_loadSettings();
        NSLog(@"[AC] =============== ACscript v10.0 init ===============");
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

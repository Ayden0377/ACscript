// ACscript.mm — v11.0 : ImGui + Metal backend (comme OneScript), image walker, menu natif complet.
// Built by Olivia — https://discord.gg/ojailbreaks
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#import <objc/runtime.h>
#import <mach/mach.h>
#import <mach/vm_region.h>
#import <mach/vm_map.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <math.h>
#include <string>
#include <vector>
#include <atomic>

#include "imgui.h"
#include "imgui_impl_metal.h"

// ============================================================
// SETTINGS (POD, persisted via NSUserDefaults)
// ============================================================
struct ACSettings {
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
    bool draw_crosshair = true;
    int  crosshair_style = 0;
    bool reactive_crosshair = true;
    float crosshair_point_size = 3.5f;
    bool waypoint_3d = false;
    bool gps_ribbon = false;
    bool movement_trail = false;
    bool proximity_alert = false;
    float alert_distance = 65.0f;
    bool hide_dead = true;
    bool only_armed = false;
    bool highlight_tracked = true;
    float esp_range = 320.0f;
    bool threat_color_mode = true;
    bool custom_esp_colors = false;
    bool infinite_clip = false;
    bool no_recoil = false;
    bool no_spread = false;
    bool fast_reload = false;
    bool rapid_fire = false;
    float fire_rate = 2.4f;
    bool extended_range = false;
    float weapon_range = 3.0f;
    bool player_hack = false;
    float player_speed = 2.2f;
    bool fly_hack = false;
    float fly_speed = 45.0f;
    bool no_fall = false;
    bool super_jump = false;
    float jump_height = 6.0f;
    bool vehicle_hack = false;
    float vehicle_speed = 2.4f;
    float acceleration = 2.1f;
    bool instant_brake = false;
    bool super_grip = false;
    float downforce = 2.2f;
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
    bool aim_enable = false;
    bool aim_silent = true;
    float aim_fov = 120.0f;
    bool aim_target_head = true;
    bool debug_mat_overlay = false;
    bool menu_visible = true;
    int  active_section = 0;
    int  active_tab = 0;
};

static ACSettings g_s;
static NSString* const AC_DEFAULTS_KEY = @"ACscript.v11.settings";

static void AC_saveSettings(void) {
    NSData* d = [NSData dataWithBytes:&g_s length:sizeof(ACSettings)];
    [[NSUserDefaults standardUserDefaults] setObject:d forKey:AC_DEFAULTS_KEY];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
static void AC_loadSettings(void) {
    NSData* d = [[NSUserDefaults standardUserDefaults] dataForKey:AC_DEFAULTS_KEY];
    if (d && d.length == sizeof(ACSettings)) memcpy(&g_s, d.bytes, sizeof(ACSettings));
}

// ============================================================
// LOGGER (ring buffer, surfaced in ImGui console)
// ============================================================
static NSMutableArray<NSString*>* g_log_lines = nil;
static NSLock* g_log_lock = nil;

static void ACLog(NSString* fmt, ...) {
    va_list a; va_start(a, fmt);
    NSString* m = [[NSString alloc] initWithFormat:fmt arguments:a];
    va_end(a);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ g_log_lock = [NSLock new]; g_log_lines = [NSMutableArray array]; });
    [g_log_lock lock];
    [g_log_lines addObject:m];
    while (g_log_lines.count > 300) [g_log_lines removeObjectAtIndex:0];
    [g_log_lock unlock];
    NSLog(@"[AC] %@", m);
}

// ============================================================
// SAFE MEMORY I/O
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
// IMAGE WALKER — discover FiveCityBeta binary, slide, Jolt syms
// ============================================================
static std::atomic<bool> g_fc_found{false};
static intptr_t g_fc_slide = 0;
static uintptr_t g_fc_base = 0;
static uintptr_t g_fc_size = 0;
static void* g_jph_update = nullptr;
static void* g_jph_body_get_pos = nullptr;

static void ACtryResolveSymbols(void) {
    // Try common Jolt mangled names — stripped in release will return NULL.
    g_jph_update = dlsym(RTLD_DEFAULT,
        "_ZN3JPH13PhysicsSystem6UpdateEfiPNS_13TempAllocatorEPNS_9JobSystemE");
    g_jph_body_get_pos = dlsym(RTLD_DEFAULT,
        "_ZNK3JPH4Body24GetCenterOfMassPositionEv");
    ACLog(@"JPH::PhysicsSystem::Update = %p", g_jph_update);
    ACLog(@"JPH::Body::GetCoMPos      = %p", g_jph_body_get_pos);
}

static void AC_installVkHooks(void);  // fwd

static void AConImageAdd(const struct mach_header* mh, intptr_t slide) {
    Dl_info info;
    if (!dladdr((const void*)mh, &info)) return;
    const char* n = info.dli_fname;
    if (!n) return;
    // Log all non-system, non-cache images so we see what the game bundles
    bool is_system = strstr(n, "/System/") || strstr(n, "/usr/lib/");
    if (!is_system && !strstr(n, "libACscript")) {
        ACLog(@"image: %s", n);
    }
    // Any newly-loaded image can carry a lazy binding to vkCmd*, so re-rebind.
    // fishhook is idempotent — safe to call repeatedly.
    static std::atomic<int> rebind_round{0};
    if (strstr(n, "MoltenVK") || strstr(n, "vulkan") || strstr(n, "libMVK")) {
        ACLog(@"MoltenVK loaded: %s -- re-binding vk hooks", n);
        AC_installVkHooks();
        rebind_round.fetch_add(1);
    }
}

// Pin the main executable (image 0) as the game binary — no string guessing.
static void ACBindMainBinary(void) {
    const char* name = _dyld_get_image_name(0);
    const struct mach_header* mh = _dyld_get_image_header(0);
    intptr_t slide = _dyld_get_image_vmaddr_slide(0);
    if (!name || !mh) { ACLog(@"MAIN binary lookup FAILED"); return; }

    g_fc_found.store(true);
    g_fc_slide = slide;
    g_fc_base = (uintptr_t)mh;

    const struct mach_header_64* mh64 = (const struct mach_header_64*)mh;
    if (mh64->magic == MH_MAGIC_64) {
        const struct load_command* lc =
            (const struct load_command*)((const uint8_t*)mh64 + sizeof(*mh64));
        for (uint32_t i = 0; i < mh64->ncmds; i++) {
            if (lc->cmd == LC_SEGMENT_64) {
                const struct segment_command_64* sg = (const struct segment_command_64*)lc;
                if (strcmp(sg->segname, "__TEXT") == 0) g_fc_size += sg->vmsize;
            }
            lc = (const struct load_command*)((const uint8_t*)lc + lc->cmdsize);
        }
    }
    ACLog(@"MAIN: %s", name);
    ACLog(@"  slide=0x%lx base=0x%lx textSize=0x%lx",
          (long)slide, (unsigned long)g_fc_base, (unsigned long)g_fc_size);
    ACtryResolveSymbols();
}

// ============================================================
// W2C HOOK — patch __DATA_CONST vtable slot of W2C handler objects.
// Binary is pure arm64 (no PAC), so plain function-pointer write works.
// Vtable layout per W2C (Itanium ABI, 7 slots, 8 bytes each):
//   +0x00 complete dtor, +0x08 deleting dtor, +0x10 clone,
//   +0x18..+0x28 minor methods, +0x30 operator() (invoke)
// ============================================================
typedef void (*W2CInvokeFn)(void* self, const void* args);

static std::atomic<uint32_t> g_w2c_relplayer_hits{0};
static W2CInvokeFn g_orig_w2c_relplayer = nullptr;

static void HookedW2C_CameraRelativePlayer(void* self, const void* args) {
    g_w2c_relplayer_hits.fetch_add(1);
    // Log first 20 hits only (ring buffer would flood).
    uint32_t n = g_w2c_relplayer_hits.load();
    if (n <= 20 && args) {
        const uint64_t* a = (const uint64_t*)args;
        ACLog(@"W2C:Cam:RelPlayer #%u self=%p args[0]=0x%llx [1]=0x%llx [2]=0x%llx",
              n, self, (unsigned long long)a[0],
              (unsigned long long)a[1], (unsigned long long)a[2]);
    }
    if (g_orig_w2c_relplayer) g_orig_w2c_relplayer(self, args);
}

// Patch one function-pointer slot in __DATA_CONST.
// slot_va = preferred vmaddr (as read from static analysis).
static bool ACPatchW2CSlot(uintptr_t slot_va, void* new_fn, void** out_orig) {
    if (!g_fc_found.load()) { ACLog(@"W2C patch: main not pinned"); return false; }
    uintptr_t rt = slot_va + g_fc_slide;
    size_t ps = (size_t)vm_page_size;
    uintptr_t page = rt & ~((uintptr_t)ps - 1);

    kern_return_t kr = vm_protect(mach_task_self(), (vm_address_t)page, ps,
                                   FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (kr != KERN_SUCCESS) {
        ACLog(@"W2C vm_protect(W) kr=%d slot=0x%lx", (int)kr, (unsigned long)rt);
        return false;
    }
    *out_orig = *(void**)rt;
    *(void**)rt = new_fn;
    vm_protect(mach_task_self(), (vm_address_t)page, ps, FALSE, VM_PROT_READ);
    ACLog(@"W2C hook installed slot=0x%lx orig=%p", (unsigned long)rt, *out_orig);
    return true;
}

static void ACInstallW2CHooks(void) {
    // W2C:Camera:RelativePlayer vtable @ 0x101924838, invoke slot = +0x30
    void* orig = nullptr;
    if (ACPatchW2CSlot(0x101924838 + 0x30,
                       (void*)HookedW2C_CameraRelativePlayer, &orig)) {
        g_orig_w2c_relplayer = (W2CInvokeFn)orig;
    }
}

// ============================================================
// MATRIX CAPTURE — shared by Metal swizzle AND vk fishhook
// ============================================================
struct ACMat { float m[16]; NSUInteger idx; int kind; };

static std::vector<ACMat>* g_mats = nullptr;
static NSLock* g_mats_lock = nil;
static std::atomic<bool> g_mats_capture{true};
static std::atomic<bool> g_in_our_render{false};
static const size_t MATS_MAX = 4096;

static float g_view_mat[16] = {0};
static float g_proj_mat[16] = {0};
static std::atomic<bool> g_have_view{false};
static std::atomic<bool> g_have_proj{false};

static inline bool isAffine(const float* m) {
    return fabsf(m[3]) < 0.001f && fabsf(m[7]) < 0.001f &&
           fabsf(m[11]) < 0.001f && fabsf(m[15] - 1.0f) < 0.001f;
}

static inline bool isProj(const float* m) {
    return fabsf(m[15]) < 0.001f &&
           (fabsf(m[14]) > 1e-5f || fabsf(m[10]) > 1e-5f);
}

// ============================================================
// VK HOOK (via fishhook) — FiveCity ships MoltenVK, so Vulkan calls
// are where the real matrices live. vkCmdPushConstants typically
// carries one or more mat4s (view, proj, mvp).
// ============================================================
#include "fishhook.h"

typedef void* VkCommandBuffer;
typedef void* VkPipelineLayout;
typedef uint32_t VkShaderStageFlags;
typedef void (*vkCmdPushConstants_t)(VkCommandBuffer, VkPipelineLayout,
                                     VkShaderStageFlags, uint32_t, uint32_t, const void*);

static vkCmdPushConstants_t g_orig_vkPushConstants = NULL;
static std::atomic<int> g_pc_calls{0};
static std::atomic<int> g_pc_mat_hits{0};

static void AC_vkCmdPushConstants_hook(VkCommandBuffer cb, VkPipelineLayout pl,
                                       VkShaderStageFlags st, uint32_t off,
                                       uint32_t sz, const void* v) {
    g_pc_calls.fetch_add(1);
    if (v && g_mats_capture.load() && !g_in_our_render.load() &&
        sz >= 64 && sz <= 256 && (sz % 16) == 0) {
        const float* f = (const float*)v;
        int n = (int)(sz / 64);
        for (int i = 0; i < n && i < 4; i++) {
            const float* m = f + i * 16;
            if (isAffine(m)) {
                memcpy(g_view_mat, m, sizeof(g_view_mat));
                g_have_view.store(true);
                g_pc_mat_hits.fetch_add(1);
            } else if (isProj(m)) {
                memcpy(g_proj_mat, m, sizeof(g_proj_mat));
                g_have_proj.store(true);
                g_pc_mat_hits.fetch_add(1);
            }
        }
    }
    if (g_orig_vkPushConstants) g_orig_vkPushConstants(cb, pl, st, off, sz, v);
}

// --- dlsym hook: engines using Vulkan resolve vkCmd* at runtime via dlsym,
//     not lazy binding, so we need to rewrite those lookups as they happen. ---
typedef void* (*dlsym_t)(void*, const char*);
static dlsym_t g_orig_dlsym = NULL;
static std::atomic<int> g_dlsym_vk_calls{0};

static void* AC_dlsym_hook(void* handle, const char* symbol) {
    if (!g_orig_dlsym) return NULL;
    if (symbol && strncmp(symbol, "vk", 2) == 0) {
        g_dlsym_vk_calls.fetch_add(1);
        if (g_dlsym_vk_calls.load() < 20) ACLog(@"dlsym vk: %s", symbol);
    }
    if (symbol && strcmp(symbol, "vkCmdPushConstants") == 0) {
        void* real = g_orig_dlsym(handle, symbol);
        if (real) {
            g_orig_vkPushConstants = (vkCmdPushConstants_t)real;
            ACLog(@"INTERCEPT dlsym(vkCmdPushConstants) real=%p -> hook=%p",
                  real, (void*)AC_vkCmdPushConstants_hook);
            return (void*)AC_vkCmdPushConstants_hook;
        }
    }
    return g_orig_dlsym(handle, symbol);
}

static void AC_installVkHooks(void) {
    struct rebinding r[] = {
        { "vkCmdPushConstants",
          (void*)AC_vkCmdPushConstants_hook,
          (void**)&g_orig_vkPushConstants },
        { "dlsym",
          (void*)AC_dlsym_hook,
          (void**)&g_orig_dlsym },
    };
    int ret = rebind_symbols(r, sizeof(r)/sizeof(r[0]));
    ACLog(@"fishhook rebind: ret=%d vkPC=%p dlsym=%p",
          ret, g_orig_vkPushConstants, g_orig_dlsym);
}
static inline bool isProjection(const float* m) {
    return fabsf(m[15]) < 0.01f && (fabsf(fabsf(m[11]) - 1.0f) < 0.01f);
}

static std::atomic<int> g_mat_dumps{0};

static void ACrecordMatrix(const float* m, NSUInteger idx, int kind) {
    if (g_in_our_render.load()) return;
    if (!g_mats_capture.load()) return;
    if (!g_mats_lock || !g_mats) return;
    ACMat x; memcpy(x.m, m, sizeof(x.m)); x.idx = idx; x.kind = kind;
    [g_mats_lock lock];
    if (g_mats->size() >= MATS_MAX) g_mats->erase(g_mats->begin());
    g_mats->push_back(x);
    [g_mats_lock unlock];

    // Dump first few matrices so we can see what shapes the game sends and
    // tune the view/proj classifier accordingly.
    if (g_mat_dumps.load() < 8) {
        int n = g_mat_dumps.fetch_add(1) + 1;
        ACLog(@"mat#%d idx=%lu kind=%d", n, (unsigned long)idx, kind);
        ACLog(@"  %+.3f %+.3f %+.3f %+.3f", m[0], m[1], m[2], m[3]);
        ACLog(@"  %+.3f %+.3f %+.3f %+.3f", m[4], m[5], m[6], m[7]);
        ACLog(@"  %+.3f %+.3f %+.3f %+.3f", m[8], m[9], m[10], m[11]);
        ACLog(@"  %+.3f %+.3f %+.3f %+.3f", m[12], m[13], m[14], m[15]);
    }

    if (isAffine(m)) {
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
    // Uniform blocks rarely pack more than 4-8 mat4s; beyond that it's vertex data.
    NSUInteger n = len / 64;
    if (n > 8) n = 8;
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
// MTLBuffer-based uniforms (safe variant: only read small buffers with CPU-visible
// storage; skip anything that looks like a vertex/index buffer).
- (void)ac_setVertexBuffer:(id)buf offset:(NSUInteger)off atIndex:(NSUInteger)idx {
    [(id)self ac_setVertexBuffer:buf offset:off atIndex:idx];
    @try {
        if (!buf) return;
        if (![buf conformsToProtocol:@protocol(MTLBuffer)]) return;
        id<MTLBuffer> mb = (id<MTLBuffer>)buf;
        if (mb.storageMode == MTLStorageModePrivate) return;
        NSUInteger blen = mb.length;
        if (blen < 64 || blen > 4096) return;        // uniforms, not big VBOs
        if (off > blen || (blen - off) < 64) return;
        void* base = mb.contents;
        if (!base) return;
        ACrecordBytes((const uint8_t*)base + off, blen - off, idx, 2);
    } @catch (NSException*) {}
}
- (void)ac_setFragmentBuffer:(id)buf offset:(NSUInteger)off atIndex:(NSUInteger)idx {
    [(id)self ac_setFragmentBuffer:buf offset:off atIndex:idx];
    @try {
        if (!buf) return;
        if (![buf conformsToProtocol:@protocol(MTLBuffer)]) return;
        id<MTLBuffer> mb = (id<MTLBuffer>)buf;
        if (mb.storageMode == MTLStorageModePrivate) return;
        NSUInteger blen = mb.length;
        if (blen < 64 || blen > 4096) return;
        if (off > blen || (blen - off) < 64) return;
        void* base = mb.contents;
        if (!base) return;
        ACrecordBytes((const uint8_t*)base + off, blen - off, idx, 3);
    } @catch (NSException*) {}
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
            ACswizzle(c, @selector(setVertexBuffer:offset:atIndex:),   @selector(ac_setVertexBuffer:offset:atIndex:));
            ACswizzle(c, @selector(setFragmentBuffer:offset:atIndex:), @selector(ac_setFragmentBuffer:offset:atIndex:));
            hooked++;
        }
    }
    free(classes);
    ACLog(@"Metal hook: %d classes", hooked);
}

// ============================================================
// WORLD -> SCREEN (uses captured view/proj)
// ============================================================
static inline void mat4_mul_vec4(const float* m, const float* v, float* o) {
    o[0] = m[0]*v[0] + m[4]*v[1] + m[8] *v[2] + m[12]*v[3];
    o[1] = m[1]*v[0] + m[5]*v[1] + m[9] *v[2] + m[13]*v[3];
    o[2] = m[2]*v[0] + m[6]*v[1] + m[10]*v[2] + m[14]*v[3];
    o[3] = m[3]*v[0] + m[7]*v[1] + m[11]*v[2] + m[15]*v[3];
}

static bool ACworldToScreen(const float world[3], float sw, float sh, ImVec2* out) {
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
// IMGUI RENDER PIPELINE (own CAMetalLayer overlay)
// ============================================================
static UIWindow*          g_win = nil;
static UIView*            g_metal_view = nil;
static CAMetalLayer*      g_overlay_layer = nil;
static id<MTLDevice>      g_device = nil;
static id<MTLCommandQueue> g_queue = nil;
static CADisplayLink*     g_link = nil;
static bool               g_imgui_ready = false;
static NSTimeInterval     g_last_tick = 0;

// Touch catcher UIView (pass-through when menu hidden)
@interface ACTouchView : UIView
@end
@implementation ACTouchView

- (UIView*)hitTest:(CGPoint)p withEvent:(UIEvent*)e {
    if (!g_s.menu_visible) return nil;
    UIView* hit = [super hitTest:p withEvent:e];
    return hit ? hit : self;
}

- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    if (!g_imgui_ready) return;
    UITouch* t = [touches anyObject];
    CGPoint p = [t locationInView:self];
    ImGuiIO& io = ImGui::GetIO();
    io.AddMousePosEvent((float)p.x, (float)p.y);
    io.AddMouseButtonEvent(0, true);
}
- (void)touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    if (!g_imgui_ready) return;
    UITouch* t = [touches anyObject];
    CGPoint p = [t locationInView:self];
    ImGui::GetIO().AddMousePosEvent((float)p.x, (float)p.y);
}
- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    if (!g_imgui_ready) return;
    ImGui::GetIO().AddMouseButtonEvent(0, false);
}
- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
    if (!g_imgui_ready) return;
    ImGui::GetIO().AddMouseButtonEvent(0, false);
}
@end

// Window that stays above app content
@interface ACPassWindow : UIWindow
@end
@implementation ACPassWindow
- (UIView*)hitTest:(CGPoint)p withEvent:(UIEvent*)e {
    UIView* h = [super hitTest:p withEvent:e];
    if (h == self || h == self.rootViewController.view) return nil;
    return h;
}
@end

// ============================================================
// MENU RENDERING (ImGui)
// ============================================================

static void sectionVisuals(void) {
    if (!ImGui::BeginTabBar("##visTabs")) return;
    if (ImGui::BeginTabItem("ESP")) {
        g_s.active_tab = 0;
        ImGui::Checkbox("Enable ESP",        &g_s.esp_enable);
        ImGui::Checkbox("Draw Boxes",        &g_s.draw_boxes);
        ImGui::Checkbox("Draw Health",       &g_s.draw_health);
        ImGui::Checkbox("Draw Names",        &g_s.draw_names);
        ImGui::Checkbox("Draw Server ID",    &g_s.draw_server_id);
        ImGui::Checkbox("Draw Enemy Weapon", &g_s.draw_enemy_weapon);
        ImGui::Checkbox("Draw Distance",     &g_s.draw_distance);
        ImGui::Checkbox("Head Marker",       &g_s.head_marker);
        ImGui::Checkbox("Foot Ring 3D",      &g_s.foot_ring_3d);
        ImGui::Checkbox("Draw Skeleton",     &g_s.draw_skeleton);
        ImGui::Checkbox("Show Player Count", &g_s.show_player_count);
        ImGui::Checkbox("Draw Snaplines",    &g_s.draw_snaplines);
        ImGui::Checkbox("Offscreen Arrows",  &g_s.offscreen_arrows);
        ImGui::Checkbox("Vehicle ESP",       &g_s.vehicle_esp);
        ImGui::Checkbox("Threat Arc 360",    &g_s.threat_arc_360);
        ImGui::Checkbox("Damage Numbers",    &g_s.damage_numbers);
        ImGui::EndTabItem();
    }
    if (ImGui::BeginTabItem("HUD")) {
        ImGui::Checkbox("Show Player Count", &g_s.show_player_count);
        ImGui::Checkbox("Damage Numbers",    &g_s.damage_numbers);
        ImGui::EndTabItem();
    }
    if (ImGui::BeginTabItem("Crosshair")) {
        ImGui::Checkbox("Draw Crosshair",    &g_s.draw_crosshair);
        ImGui::Checkbox("Reactive Crosshair", &g_s.reactive_crosshair);
        ImGui::SliderFloat("Point Size", &g_s.crosshair_point_size, 1.0f, 10.0f);
        ImGui::Checkbox("3D Waypoint Beacons", &g_s.waypoint_3d);
        ImGui::Checkbox("3D GPS Ribbon",     &g_s.gps_ribbon);
        ImGui::Checkbox("3D Movement Trail", &g_s.movement_trail);
        ImGui::Checkbox("Proximity Alert",   &g_s.proximity_alert);
        ImGui::SliderFloat("Alert Distance (m)", &g_s.alert_distance, 10.0f, 300.0f);
        ImGui::EndTabItem();
    }
    if (ImGui::BeginTabItem("Filter")) {
        ImGui::Checkbox("Hide Dead Players", &g_s.hide_dead);
        ImGui::Checkbox("Only Armed Players", &g_s.only_armed);
        ImGui::Checkbox("Highlight Tracked", &g_s.highlight_tracked);
        ImGui::SliderFloat("ESP Range (m)",  &g_s.esp_range, 20.0f, 600.0f);
        ImGui::Checkbox("Threat Color Mode", &g_s.threat_color_mode);
        ImGui::Checkbox("Custom ESP Colors", &g_s.custom_esp_colors);
        ImGui::EndTabItem();
    }
    ImGui::EndTabBar();
}

static void sectionAssistance(void) {
    if (!ImGui::BeginTabBar("##asTabs")) return;
    if (ImGui::BeginTabItem("General")) {
        ImGui::Checkbox("Aimbot Enable",  &g_s.aim_enable);
        ImGui::Checkbox("Silent Aim",     &g_s.aim_silent);
        ImGui::Checkbox("Target Head",    &g_s.aim_target_head);
        ImGui::SliderFloat("Aim FOV (px)", &g_s.aim_fov, 20.0f, 400.0f);
        ImGui::EndTabItem();
    }
    if (ImGui::BeginTabItem("Weapons")) {
        ImGui::Checkbox("Infinite Clip",  &g_s.infinite_clip);
        ImGui::Checkbox("No Recoil",      &g_s.no_recoil);
        ImGui::Checkbox("No Spread",      &g_s.no_spread);
        ImGui::Checkbox("Fast Reload",    &g_s.fast_reload);
        ImGui::Checkbox("Rapid Fire",     &g_s.rapid_fire);
        ImGui::SliderFloat("Fire Rate",   &g_s.fire_rate, 0.5f, 10.0f);
        ImGui::Checkbox("Extended Range", &g_s.extended_range);
        ImGui::SliderFloat("Weapon Range (x)", &g_s.weapon_range, 1.0f, 10.0f);
        ImGui::EndTabItem();
    }
    ImGui::EndTabBar();
}

static void sectionPlayer(void) {
    if (!ImGui::BeginTabBar("##plTabs")) return;
    if (ImGui::BeginTabItem("Movement")) {
        ImGui::Checkbox("Player Hack",    &g_s.player_hack);
        ImGui::SliderFloat("Player Speed (x)", &g_s.player_speed, 1.0f, 10.0f);
        ImGui::Checkbox("Fly Hack",       &g_s.fly_hack);
        ImGui::SliderFloat("Fly Speed (m/s)",  &g_s.fly_speed, 5.0f, 200.0f);
        ImGui::Checkbox("No Fall / Anti-Ragdoll", &g_s.no_fall);
        ImGui::Checkbox("Super Jump",     &g_s.super_jump);
        ImGui::SliderFloat("Jump Height (m)",  &g_s.jump_height, 1.0f, 30.0f);
        ImGui::EndTabItem();
    }
    if (ImGui::BeginTabItem("Camera")) {
        ImGui::Checkbox("Draw Crosshair", &g_s.draw_crosshair);
        ImGui::SliderFloat("Crosshair Size", &g_s.crosshair_point_size, 1.0f, 10.0f);
        ImGui::EndTabItem();
    }
    if (ImGui::BeginTabItem("Vehicle")) {
        ImGui::Checkbox("Vehicle Hack",   &g_s.vehicle_hack);
        ImGui::SliderFloat("Vehicle Speed (x)", &g_s.vehicle_speed, 1.0f, 10.0f);
        ImGui::SliderFloat("Acceleration (x)",  &g_s.acceleration, 1.0f, 10.0f);
        ImGui::Checkbox("Instant Brake",  &g_s.instant_brake);
        ImGui::Checkbox("Super Grip",     &g_s.super_grip);
        ImGui::SliderFloat("Downforce (x)", &g_s.downforce, 1.0f, 10.0f);
        ImGui::EndTabItem();
    }
    if (ImGui::BeginTabItem("List")) {
        ImGui::TextDisabled("Entity list offsets non trouves");
        ImGui::TextDisabled("Active Debug Matrix (Misc) pour identification");
        ImGui::EndTabItem();
    }
    ImGui::EndTabBar();
}

static void sectionTeleport(void) {
    ImGui::TextDisabled("Teleport necessite le pointeur Player local.");
    ImGui::TextDisabled("Active Debug Matrix pour identifier.");
}

static void sectionWorld(void) {
    if (!ImGui::BeginTabBar("##wrTabs")) return;
    if (ImGui::BeginTabItem("Sky & Time")) {
        ImGui::Checkbox("Sky Changer",    &g_s.sky_changer);
        ImGui::Checkbox("Sky Gradient",   &g_s.sky_gradient);
        ImGui::SliderFloat("Sky Sensitivity", &g_s.sky_sensitivity, 0.0f, 1.0f);
        ImGui::Checkbox("Time Changer",   &g_s.time_changer);
        ImGui::SliderFloat("Time of Day (h)", &g_s.time_of_day, 0.0f, 24.0f);
        ImGui::Checkbox("Auto Time Cycle", &g_s.auto_time_cycle);
        ImGui::EndTabItem();
    }
    if (ImGui::BeginTabItem("Vision & FX")) {
        ImGui::Checkbox("Night Vision",   &g_s.night_vision);
        ImGui::SliderFloat("Boost Strength", &g_s.boost_strength, 0.0f, 2.0f);
        ImGui::Checkbox("Ambient Tint",   &g_s.ambient_tint);
        ImGui::SliderFloat("Tint Strength", &g_s.tint_strength, 0.0f, 1.0f);
        ImGui::Checkbox("Cinematic Vignette", &g_s.cinematic_vignette);
        ImGui::Checkbox("Sharpness Boost", &g_s.sharpness_boost);
        ImGui::Checkbox("View Distance",  &g_s.view_distance_toggle);
        ImGui::SliderFloat("Render Distance (m)", &g_s.render_distance, 50.0f, 1000.0f);
        ImGui::EndTabItem();
    }
    ImGui::EndTabBar();
}

static void sectionMisc(void) {
    ImGui::SeparatorText("DEBUG");
    ImGui::Checkbox("Matrix Debug Overlay", &g_s.debug_mat_overlay);
    ImGui::TextDisabled("Dessine translations des matrices affines.");
    ImGui::TextDisabled("Celle qui bouge quand tu marches = view matrix.");
    ImGui::Separator();
    ImGui::Text("FC image found: %s", g_fc_found.load() ? "YES" : "NO");
    ImGui::Text("FC slide: 0x%lx", (long)g_fc_slide);
    ImGui::Text("View captured: %s  Proj: %s",
        g_have_view.load() ? "Y" : "N", g_have_proj.load() ? "Y" : "N");
    ImGui::Text("JPH::Update sym: %p", g_jph_update);
    ImGui::Text("JPH::Body::GetPos: %p", g_jph_body_get_pos);
    ImGui::Separator();
    ImGui::SeparatorText("LOG");
    [g_log_lock lock];
    for (NSString* line in g_log_lines) {
        ImGui::TextUnformatted([line UTF8String]);
    }
    [g_log_lock unlock];
}

static void sectionCustomize(void) {
    ImGui::TextDisabled("Appearance / Graphics / Hitmarkers — v11.1");
}

static void drawMenu(void) {
    if (!g_s.menu_visible) return;

    ImVec2 ds = ImGui::GetIO().DisplaySize;
    float W = ds.x < 720 ? ds.x - 40 : 680;
    float H = ds.y < 520 ? ds.y - 80 : 460;

    ImGui::SetNextWindowSize(ImVec2(W, H), ImGuiCond_FirstUseEver);
    ImGui::SetNextWindowPos(ImVec2((ds.x - W) * 0.5f, (ds.y - H) * 0.5f), ImGuiCond_FirstUseEver);

    if (!ImGui::Begin("ACscript v11 - Built by Olivia", &g_s.menu_visible,
                      ImGuiWindowFlags_NoCollapse)) {
        ImGui::End();
        return;
    }

    // Persistent debug bar — always visible, so you don't have to hunt for the log.
    {
        ImGui::PushStyleColor(ImGuiCol_Text, ImVec4(0.55f, 0.95f, 0.75f, 1.0f));
        ImGui::Text("DEBUG  FC:%s view:%s proj:%s vkPC:%d/%d dlsymVk:%d w2cRP:%u",
                    g_fc_found.load() ? "Y" : "N",
                    g_have_view.load() ? "Y" : "N",
                    g_have_proj.load() ? "Y" : "N",
                    g_pc_mat_hits.load(), g_pc_calls.load(),
                    g_dlsym_vk_calls.load(),
                    g_w2c_relplayer_hits.load());
        ImGui::PopStyleColor();
        ImGui::Separator();
    }

    ImGui::BeginChild("##sidebar", ImVec2(130, 0), true);
    const char* sections[] = {
        "Visuals", "Assistance", "Player", "Teleport", "World", "Misc", "Customize"
    };
    for (int i = 0; i < 7; i++) {
        if (ImGui::Selectable(sections[i], g_s.active_section == i, 0, ImVec2(0, 26))) {
            g_s.active_section = i;
            g_s.active_tab = 0;
            AC_saveSettings();
        }
    }
    ImGui::EndChild();

    ImGui::SameLine();

    ImGui::BeginChild("##content", ImVec2(0, 0), false);
    switch (g_s.active_section) {
        case 0: sectionVisuals();    break;
        case 1: sectionAssistance(); break;
        case 2: sectionPlayer();     break;
        case 3: sectionTeleport();   break;
        case 4: sectionWorld();      break;
        case 5: sectionMisc();       break;
        case 6: sectionCustomize();  break;
    }
    ImGui::EndChild();

    ImGui::End();

    AC_saveSettings();
}

// ============================================================
// ESP OVERLAY (ImGui foreground draw list)
// ============================================================
static void drawESP(void) {
    if (!g_s.esp_enable) return;
    ImGuiIO& io = ImGui::GetIO();
    ImDrawList* dl = ImGui::GetForegroundDrawList();
    ImVec2 ds = io.DisplaySize;
    ImVec2 center(ds.x * 0.5f, ds.y * 0.5f);

    if (g_s.draw_crosshair) {
        float r = g_s.crosshair_point_size * 2.0f;
        ImU32 col = IM_COL32(255, 80, 230, 230);
        dl->AddLine(ImVec2(center.x - r, center.y), ImVec2(center.x + r, center.y), col, 1.5f);
        dl->AddLine(ImVec2(center.x, center.y - r), ImVec2(center.x, center.y + r), col, 1.5f);
    }

    if (g_s.aim_enable) {
        ImU32 col = IM_COL32(80, 230, 255, 90);
        dl->AddCircle(center, g_s.aim_fov, col, 48, 1.0f);
    }

    if (g_s.debug_mat_overlay && g_mats_lock && g_mats) {
        [g_mats_lock lock];
        std::vector<ACMat> snap = *g_mats;
        [g_mats_lock unlock];
        int drawn = 0;
        ImU32 col = IM_COL32(0, 255, 128, 220);
        for (size_t i = 0; i < snap.size() && drawn < 80; i++) {
            const ACMat& x = snap[i];
            if (!isAffine(x.m)) continue;
            float px = 20 + fmodf(fabsf(x.m[12]), ds.x - 40);
            float py = ds.y - 180 + fmodf(fabsf(x.m[14]), 160.0f);
            dl->AddCircleFilled(ImVec2(px, py), 2.5f, col);
            drawn++;
        }
        char buf[128];
        snprintf(buf, sizeof(buf), "view=%s proj=%s mats=%zu",
            g_have_view.load() ? "Y" : "N",
            g_have_proj.load() ? "Y" : "N", snap.size());
        dl->AddText(ImVec2(10, ds.y - 30), IM_COL32(0, 255, 128, 255), buf);
    }
}

// ============================================================
// FLOATING MENU BUTTON (UIKit, independent of ImGui)
// ============================================================
@interface ACBtnDelegate : NSObject
+ (void)toggle;
@end
@implementation ACBtnDelegate
+ (void)toggle {
    g_s.menu_visible = !g_s.menu_visible;
    AC_saveSettings();
}
@end

// ============================================================
// IMGUI STYLE
// ============================================================
static void ACapplyStyle(void) {
    ImGuiStyle& s = ImGui::GetStyle();
    s.WindowRounding = 10.0f;
    s.ChildRounding = 8.0f;
    s.FrameRounding = 6.0f;
    s.GrabRounding = 6.0f;
    s.ScrollbarRounding = 8.0f;
    s.TabRounding = 6.0f;
    s.WindowPadding = ImVec2(10, 10);
    s.FramePadding = ImVec2(8, 5);
    s.ItemSpacing = ImVec2(8, 6);
    s.WindowBorderSize = 1.0f;
    s.FrameBorderSize = 0.0f;

    ImVec4* c = s.Colors;
    c[ImGuiCol_Text]                  = ImVec4(0.92f, 0.92f, 0.95f, 1.00f);
    c[ImGuiCol_TextDisabled]          = ImVec4(0.55f, 0.55f, 0.60f, 1.00f);
    c[ImGuiCol_WindowBg]              = ImVec4(0.06f, 0.06f, 0.08f, 0.96f);
    c[ImGuiCol_ChildBg]               = ImVec4(0.09f, 0.09f, 0.11f, 1.00f);
    c[ImGuiCol_PopupBg]               = ImVec4(0.08f, 0.08f, 0.10f, 0.96f);
    c[ImGuiCol_Border]                = ImVec4(0.20f, 0.20f, 0.24f, 1.00f);
    c[ImGuiCol_FrameBg]               = ImVec4(0.14f, 0.14f, 0.18f, 1.00f);
    c[ImGuiCol_FrameBgHovered]        = ImVec4(0.20f, 0.20f, 0.26f, 1.00f);
    c[ImGuiCol_FrameBgActive]         = ImVec4(0.26f, 0.26f, 0.32f, 1.00f);
    c[ImGuiCol_TitleBg]               = ImVec4(0.09f, 0.09f, 0.11f, 1.00f);
    c[ImGuiCol_TitleBgActive]         = ImVec4(0.12f, 0.12f, 0.15f, 1.00f);
    c[ImGuiCol_CheckMark]             = ImVec4(0.35f, 0.85f, 0.95f, 1.00f);
    c[ImGuiCol_SliderGrab]            = ImVec4(0.35f, 0.85f, 0.95f, 1.00f);
    c[ImGuiCol_SliderGrabActive]      = ImVec4(0.55f, 0.95f, 1.00f, 1.00f);
    c[ImGuiCol_Button]                = ImVec4(0.18f, 0.18f, 0.22f, 1.00f);
    c[ImGuiCol_ButtonHovered]         = ImVec4(0.25f, 0.25f, 0.30f, 1.00f);
    c[ImGuiCol_ButtonActive]          = ImVec4(0.35f, 0.85f, 0.95f, 1.00f);
    c[ImGuiCol_Header]                = ImVec4(0.20f, 0.20f, 0.26f, 1.00f);
    c[ImGuiCol_HeaderHovered]         = ImVec4(0.26f, 0.26f, 0.32f, 1.00f);
    c[ImGuiCol_HeaderActive]          = ImVec4(0.30f, 0.40f, 0.55f, 1.00f);
    c[ImGuiCol_Tab]                   = ImVec4(0.14f, 0.14f, 0.18f, 1.00f);
    c[ImGuiCol_TabHovered]            = ImVec4(0.26f, 0.26f, 0.32f, 1.00f);
    c[ImGuiCol_TabActive]             = ImVec4(0.20f, 0.30f, 0.45f, 1.00f);
    c[ImGuiCol_Separator]             = ImVec4(0.20f, 0.20f, 0.24f, 1.00f);
}

// ============================================================
// TICKER (CADisplayLink -> ImGui frame)
// ============================================================
@interface ACTicker : NSObject
- (void)tick:(CADisplayLink*)link;
@end
@implementation ACTicker
- (void)tick:(CADisplayLink*)link {
    if (!g_imgui_ready) return;
    @autoreleasepool {
        if (!g_overlay_layer || !g_queue) return;

        CGFloat scale = [UIScreen mainScreen].scale;
        CGSize vSize = g_metal_view.bounds.size;
        g_overlay_layer.frame = g_metal_view.bounds;
        g_overlay_layer.drawableSize = CGSizeMake(vSize.width * scale, vSize.height * scale);

        id<CAMetalDrawable> drawable = [g_overlay_layer nextDrawable];
        if (!drawable) return;

        ImGuiIO& io = ImGui::GetIO();
        NSTimeInterval now = link.targetTimestamp;
        io.DeltaTime = (g_last_tick > 0) ? (float)(now - g_last_tick) : (1.0f / 60.0f);
        if (io.DeltaTime <= 0.0f || io.DeltaTime > 1.0f) io.DeltaTime = 1.0f / 60.0f;
        g_last_tick = now;
        io.DisplaySize = ImVec2((float)vSize.width, (float)vSize.height);
        io.DisplayFramebufferScale = ImVec2((float)scale, (float)scale);

        MTLRenderPassDescriptor* rpd = [MTLRenderPassDescriptor new];
        rpd.colorAttachments[0].texture = drawable.texture;
        rpd.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
        rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
        rpd.colorAttachments[0].storeAction = MTLStoreActionStore;

        id<MTLCommandBuffer> cb = [g_queue commandBuffer];
        id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];

        ImGui_ImplMetal_NewFrame(rpd);
        ImGui::NewFrame();

        drawESP();
        drawMenu();

        ImGui::Render();
        g_in_our_render.store(true);
        ImGui_ImplMetal_RenderDrawData(ImGui::GetDrawData(), cb, enc);
        g_in_our_render.store(false);

        [enc endEncoding];
        [cb presentDrawable:drawable];
        [cb commit];
    }
}
@end
static ACTicker* g_ticker = nil;

// ============================================================
// OVERLAY SETUP
// ============================================================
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
    CGFloat scale = [UIScreen mainScreen].scale;

    // Metal device + layer
    g_device = MTLCreateSystemDefaultDevice();
    g_queue = [g_device newCommandQueue];

    g_metal_view = [[ACTouchView alloc] initWithFrame:CGRectMake(0, 0, W, H)];
    g_metal_view.backgroundColor = UIColor.clearColor;
    g_metal_view.opaque = NO;
    g_metal_view.multipleTouchEnabled = YES;
    [vc.view addSubview:g_metal_view];

    g_overlay_layer = [CAMetalLayer layer];
    g_overlay_layer.device = g_device;
    g_overlay_layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    g_overlay_layer.framebufferOnly = YES;
    g_overlay_layer.opaque = NO;
    g_overlay_layer.presentsWithTransaction = NO;
    g_overlay_layer.frame = g_metal_view.bounds;
    g_overlay_layer.drawableSize = CGSizeMake(W * scale, H * scale);
    [g_metal_view.layer addSublayer:g_overlay_layer];

    // Menu floating button
    UIButton* mbtn = [UIButton buttonWithType:UIButtonTypeSystem];
    mbtn.frame = CGRectMake(W - 76, H - 110, 60, 36);
    [mbtn setTitle:@"MENU" forState:UIControlStateNormal];
    [mbtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    mbtn.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    mbtn.backgroundColor = [UIColor colorWithRed:0.35 green:0.85 blue:0.95 alpha:0.9];
    mbtn.layer.cornerRadius = 6;
    [mbtn addTarget:[ACBtnDelegate class] action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:mbtn];

    // 3-finger tap toggles too
    UITapGestureRecognizer* tri = [[UITapGestureRecognizer alloc] initWithTarget:[ACBtnDelegate class] action:@selector(toggle)];
    tri.numberOfTouchesRequired = 3;
    [vc.view addGestureRecognizer:tri];

    // Init ImGui
    IMGUI_CHECKVERSION();
    ImGui::CreateContext();
    ImGuiIO& io = ImGui::GetIO();
    io.IniFilename = nullptr;
    io.LogFilename = nullptr;
    io.DisplaySize = ImVec2((float)W, (float)H);
    io.DisplayFramebufferScale = ImVec2((float)scale, (float)scale);
    io.FontGlobalScale = 1.3f;
    ACapplyStyle();
    ImGui_ImplMetal_Init(g_device);
    g_imgui_ready = true;

    // Display link
    g_ticker = [ACTicker new];
    g_link = [CADisplayLink displayLinkWithTarget:g_ticker selector:@selector(tick:)];
    g_link.preferredFramesPerSecond = 60;
    [g_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];

    ACLog(@"=== ACscript v11 overlay ready ===");
    ACinstallMetalHook();
}

// ============================================================
// CONSTRUCTOR
// ============================================================
__attribute__((constructor))
static void ACInit(void) {
    @autoreleasepool {
        AC_loadSettings();
        ACBindMainBinary();
        ACInstallW2CHooks();
        AC_installVkHooks();
        _dyld_register_func_for_add_image(AConImageAdd);
        NSLog(@"[AC] =============== ACscript v11 init ===============");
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

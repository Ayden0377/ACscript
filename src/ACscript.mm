// ACscript.mm — scout dylib. Prouve que l'injection fonctionne.
// Log dans ~/Documents/ACscript.log (sandbox de FiveCity).

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <mach-o/dyld.h>

static NSString* logPath(void) {
    NSArray* dirs = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES);
    return [dirs.firstObject stringByAppendingPathComponent:@"ACscript.log"];
}

static void ACLog(NSString* fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString* msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);

    NSString* line = [NSString stringWithFormat:@"[%@] %@\n",
                      [NSDate date], msg];
    NSString* p = logPath();
    NSFileHandle* fh = [NSFileHandle fileHandleForWritingAtPath:p];
    if (!fh) {
        [line writeToFile:p atomically:YES
                 encoding:NSUTF8StringEncoding error:nil];
    } else {
        [fh seekToEndOfFile];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    }
    NSLog(@"[ACscript] %@", msg);
}

__attribute__((constructor))
static void ACInit(void) {
    @autoreleasepool {
        ACLog(@"=== ACscript chargee ===");
        ACLog(@"bundle = %@", [NSBundle mainBundle].bundleIdentifier);
        ACLog(@"version = %@",
              [[NSBundle mainBundle].infoDictionary
               objectForKey:@"CFBundleShortVersionString"]);

        uint32_t n = _dyld_image_count();
        ACLog(@"images chargees = %u", n);
        for (uint32_t i = 0; i < n; i++) {
            const char* name = _dyld_get_image_name(i);
            intptr_t slide = _dyld_get_image_vmaddr_slide(i);
            if (strstr(name, "FiveCity") || strstr(name, "ACscript")) {
                ACLog(@"  [%u] %s slide=0x%lx", i, name, slide);
            }
        }

        ACLog(@"log ecrit dans: %@", logPath());
    }
}
#import "PJDOverlay.h"
#import <IOKit/IOKitLib.h>
#import <QuartzCore/QuartzCore.h>
#include <mach/mach.h>
#include <sys/resource.h>

uint64_t mtl_present_count(void);

typedef struct { double time, frames, cpu, gpu; } Totals;

@interface PJDOverlay : NSStackView
@end

@implementation PJDOverlay
// The mouse is the game's touch screen.
- (NSView *)hitTest:(NSPoint)point {
    return nil;
}
@end

static double cpuSeconds(void) {
    struct rusage used;
    getrusage(RUSAGE_SELF, &used);
    return used.ru_utime.tv_sec + used.ru_stime.tv_sec + (used.ru_utime.tv_usec + used.ru_stime.tv_usec) / 1e6;
}

// task_info leaves a process's GPU time at 0 on the Mac, so take the driver's own count from the IO registry.
static double gpuSeconds(void) {
    NSString *mine = [NSString stringWithFormat:@"pid %d,", getpid()];
    uint64_t total = 0;
    io_registry_entry_t gpu = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"));
    io_registry_entry_t client;
    io_iterator_t clients;
    IORegistryEntryGetChildIterator(gpu, kIOServicePlane, &clients);
    while ((client = IOIteratorNext(clients))) {
        NSString *creator = CFBridgingRelease(
            IORegistryEntryCreateCFProperty(client, CFSTR("IOUserClientCreator"), NULL, 0));
        if ([creator hasPrefix:mine]) {
            NSArray *usage = CFBridgingRelease(IORegistryEntryCreateCFProperty(client, CFSTR("AppUsage"), NULL, 0));
            for (NSDictionary *queue in usage) total += [queue[@"accumulatedGPUTime"] unsignedLongLongValue];
        }
        IOObjectRelease(client);
    }
    IOObjectRelease(clients);
    IOObjectRelease(gpu);
    return total / 1e9;
}

static double memoryBytes(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count);
    return info.phys_footprint;
}

static Totals totals(void) {
    return (Totals){CACurrentMediaTime(), mtl_present_count(), cpuSeconds(), gpuSeconds()};
}

static NSString *line(NSArray *items, Totals last, Totals now) {
    double span = now.time - last.time;
    NSDictionary *texts = @{
        @"fps": [NSString stringWithFormat:@"%.0f FPS", (now.frames - last.frames) / span],
        @"memory": [NSString stringWithFormat:@"内存 %.2f GB", memoryBytes() / (1 << 30)],
        @"cpu": [NSString stringWithFormat:@"CPU %.0f%%", (now.cpu - last.cpu) / span * 100],
        @"gpu": [NSString stringWithFormat:@"GPU %.0f%%", (now.gpu - last.gpu) / span * 100],
    };
    return [[texts objectsForKeys:items notFoundMarker:@""] componentsJoinedByString:@"   "];
}

void pjd_overlay(NSView *game) {
    const char *shown = getenv("PJD_OVERLAY");
    if (!shown) return;
    NSArray *items = [@(shown) componentsSeparatedByString:@","];
    NSTextField *label = [NSTextField labelWithString:@""];
    label.font = [NSFont monospacedDigitSystemFontOfSize:10 weight:NSFontWeightMedium];
    label.textColor = NSColor.whiteColor;
    PJDOverlay *box = [PJDOverlay stackViewWithViews:@[label]];
    box.edgeInsets = NSEdgeInsetsMake(2, 6, 2, 6);
    box.wantsLayer = YES;
    box.layer.backgroundColor = [NSColor colorWithWhite:0 alpha:0.6].CGColor;
    box.layer.cornerRadius = 4;
    [game addSubview:box];
    [NSLayoutConstraint activateConstraints:@[
        [box.leadingAnchor constraintEqualToAnchor:game.safeAreaLayoutGuide.leadingAnchor constant:4],
        [box.topAnchor constraintEqualToAnchor:game.safeAreaLayoutGuide.topAnchor constant:4]]];

    __block Totals last = totals();
    NSTimer *timer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) {
        Totals now = totals();
        label.stringValue = line(items, last, now);
        last = now;
    }];
    // Common modes keep it going while a menu is open.
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
}

#import "VirtualDisplay.h"

@interface CGVirtualDisplayDescriptor : NSObject
@property (strong) dispatch_queue_t queue;
@property (strong) NSString *name;
@property uint32_t maxPixelsWide, maxPixelsHigh, productID, vendorID, serialNum;
@property CGSize sizeInMillimeters;
@end

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(uint32_t)width height:(uint32_t)height refreshRate:(double)rate;
@end

@interface CGVirtualDisplaySettings : NSObject
@property (strong) NSArray *modes;
@property uint32_t hiDPI;
@end

@interface CGVirtualDisplay : NSObject
@property (readonly) CGDirectDisplayID displayID;
- (nullable instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

@implementation VirtualDisplay {
    CGVirtualDisplay *_display;
}

- (instancetype)initWithName:(NSString *)name width:(uint32_t)width height:(uint32_t)height
                       hiDPI:(BOOL)hiDPI vendor:(uint32_t)vendor serial:(uint32_t)serial {
    if (!(self = [super init])) return nil;
    // 비공개 클래스라 macOS 업데이트로 사라질 수 있으므로 실행 중에 찾는다.
    Class descriptorClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class displayClass = NSClassFromString(@"CGVirtualDisplay");
    Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    if (!descriptorClass || !displayClass || !settingsClass || !modeClass) return nil;

    uint32_t scale = hiDPI ? 2 : 1;
    CGVirtualDisplayDescriptor *descriptor = [descriptorClass new];
    descriptor.queue = dispatch_get_main_queue();
    descriptor.name = name;
    descriptor.maxPixelsWide = width * scale;
    descriptor.maxPixelsHigh = height * scale;
    descriptor.sizeInMillimeters = CGSizeMake(width * 25.4 / 100, height * 25.4 / 100);
    descriptor.vendorID = vendor;
    descriptor.productID = 1;
    descriptor.serialNum = serial;

    CGVirtualDisplaySettings *settings = [settingsClass new];
    settings.hiDPI = hiDPI;
    settings.modes = @[[[modeClass alloc] initWithWidth:width height:height refreshRate:60]];
    @autoreleasepool {
        _display = [[displayClass alloc] initWithDescriptor:descriptor];
        if (!_display || ![_display applySettings:settings]) return nil;
    }
    return self;
}

- (CGDirectDisplayID)displayID { return _display.displayID; }
@end

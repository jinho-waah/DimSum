#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// macOS의 비공개 CGVirtualDisplay를 감싼다. 이 객체가 살아 있는 동안만 가상 화면이 존재한다.
@interface VirtualDisplay : NSObject
@property (readonly) CGDirectDisplayID displayID;
- (nullable instancetype)initWithName:(NSString *)name
                                width:(uint32_t)width
                               height:(uint32_t)height
                                hiDPI:(BOOL)hiDPI
                               vendor:(uint32_t)vendor
                               serial:(uint32_t)serial;
@end

NS_ASSUME_NONNULL_END

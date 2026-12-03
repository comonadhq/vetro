#import <TargetConditionals.h>
#if TARGET_OS_OSX
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const VTVirtualDisplayErrorDomain;

typedef NS_ENUM(NSInteger, VTVirtualDisplayErrorCode) {
    VTVirtualDisplayErrorSPIUnavailable = 1,
    VTVirtualDisplayErrorInvalidParameters = 2,
    VTVirtualDisplayErrorCreationFailed = 3,
    VTVirtualDisplayErrorApplyFailed = 4,
};

@interface VTVirtualDisplayHandle : NSObject
@property(nonatomic, readonly) uint32_t displayID;
@end

FOUNDATION_EXPORT BOOL VTVirtualDisplaySPIAvailable(void);

FOUNDATION_EXPORT VTVirtualDisplayHandle * _Nullable VTCreateVirtualDisplay(
    NSString *name,
    uint32_t pointWidth,
    uint32_t pointHeight,
    uint32_t maxPixelWidth,
    uint32_t maxPixelHeight,
    uint32_t vendorID,
    uint32_t productID,
    uint32_t serialNumber,
    dispatch_queue_t queue,
    NSError **error
);

FOUNDATION_EXPORT BOOL VTApplyVirtualDisplayMode(
    VTVirtualDisplayHandle *handle,
    uint32_t pointWidth,
    uint32_t pointHeight,
    NSError **error
);

FOUNDATION_EXPORT void VTReleaseVirtualDisplayHandle(VTVirtualDisplayHandle *handle);

FOUNDATION_EXPORT BOOL VTIsDisplayOnline(uint32_t displayID);

NS_ASSUME_NONNULL_END
#endif

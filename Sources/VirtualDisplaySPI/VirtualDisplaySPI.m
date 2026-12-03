#import "VirtualDisplaySPI.h"
#if TARGET_OS_OSX

NSErrorDomain const VTVirtualDisplayErrorDomain = @"uk.co.comonad.vetro.virtual-display";

@protocol VTCGVirtualDisplayModeSPI <NSObject>
- (nullable instancetype)initWithWidth:(uint32_t)width height:(uint32_t)height refreshRate:(double)refreshRate;
@end

@protocol VTCGVirtualDisplaySettingsSPI <NSObject>
@property(nonatomic) uint32_t hiDPI;
@property(nonatomic, copy) NSArray *modes;
@end

@protocol VTCGVirtualDisplayDescriptorSPI <NSObject>
@property(nonatomic, copy) NSString *name;
@property(nonatomic) uint32_t maxPixelsWide;
@property(nonatomic) uint32_t maxPixelsHigh;
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) uint32_t vendorID;
@property(nonatomic) uint32_t productID;
@property(nonatomic) uint32_t serialNum;
@property(nonatomic, strong) dispatch_queue_t queue;
@end

@protocol VTCGVirtualDisplaySPI <NSObject>
- (nullable instancetype)initWithDescriptor:(id)descriptor;
- (BOOL)applySettings:(id)settings;
@property(nonatomic, readonly) CGDirectDisplayID displayID;
@end

typedef struct {
    Class __unsafe_unretained displayClass;
    Class __unsafe_unretained descriptorClass;
    Class __unsafe_unretained settingsClass;
    Class __unsafe_unretained modeClass;
} VTVirtualDisplayClasses;

static BOOL VTResolveVirtualDisplayClasses(VTVirtualDisplayClasses *outClasses) {
    Class displayClass = NSClassFromString(@"CGVirtualDisplay");
    Class descriptorClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    if (!displayClass || !descriptorClass || !settingsClass || !modeClass) {
        return NO;
    }
    BOOL valid =
        [displayClass instancesRespondToSelector:@selector(initWithDescriptor:)] &&
        [displayClass instancesRespondToSelector:@selector(applySettings:)] &&
        [displayClass instancesRespondToSelector:@selector(displayID)] &&
        [modeClass instancesRespondToSelector:@selector(initWithWidth:height:refreshRate:)] &&
        [settingsClass instancesRespondToSelector:@selector(setHiDPI:)] &&
        [settingsClass instancesRespondToSelector:@selector(setModes:)] &&
        [descriptorClass instancesRespondToSelector:@selector(setName:)] &&
        [descriptorClass instancesRespondToSelector:@selector(setMaxPixelsWide:)] &&
        [descriptorClass instancesRespondToSelector:@selector(setMaxPixelsHigh:)] &&
        [descriptorClass instancesRespondToSelector:@selector(setSizeInMillimeters:)] &&
        [descriptorClass instancesRespondToSelector:@selector(setVendorID:)] &&
        [descriptorClass instancesRespondToSelector:@selector(setProductID:)] &&
        [descriptorClass instancesRespondToSelector:@selector(setSerialNum:)] &&
        [descriptorClass instancesRespondToSelector:@selector(setQueue:)];
    if (!valid) {
        return NO;
    }
    if (outClasses) {
        outClasses->displayClass = displayClass;
        outClasses->descriptorClass = descriptorClass;
        outClasses->settingsClass = settingsClass;
        outClasses->modeClass = modeClass;
    }
    return YES;
}

static NSError *VTMakeError(VTVirtualDisplayErrorCode code, NSString *description) {
    return [NSError errorWithDomain:VTVirtualDisplayErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: description}];
}

@interface VTVirtualDisplayHandle ()
@property(nonatomic, strong, nullable) id<VTCGVirtualDisplaySPI> displayObject;
@property(nonatomic, readwrite) uint32_t displayID;
@end

@implementation VTVirtualDisplayHandle
@end

BOOL VTVirtualDisplaySPIAvailable(void) {
    return VTResolveVirtualDisplayClasses(NULL);
}

static id<VTCGVirtualDisplaySettingsSPI> _Nullable VTBuildSettings(
    VTVirtualDisplayClasses classes,
    uint32_t pointWidth,
    uint32_t pointHeight
) {
    id<VTCGVirtualDisplayModeSPI> mode =
        [[classes.modeClass alloc] initWithWidth:pointWidth height:pointHeight refreshRate:60.0];
    if (!mode) {
        return nil;
    }
    id<VTCGVirtualDisplaySettingsSPI> settings = [[classes.settingsClass alloc] init];
    if (!settings) {
        return nil;
    }
    settings.hiDPI = 1;
    settings.modes = @[mode];
    return settings;
}

VTVirtualDisplayHandle * _Nullable VTCreateVirtualDisplay(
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
) {
    VTVirtualDisplayClasses classes;
    if (!VTResolveVirtualDisplayClasses(&classes)) {
        if (error) {
            *error = VTMakeError(VTVirtualDisplayErrorSPIUnavailable, @"CGVirtualDisplay SPI unavailable.");
        }
        return nil;
    }
    if (pointWidth == 0 || pointHeight == 0 || pointWidth * 2 > maxPixelWidth || pointHeight * 2 > maxPixelHeight) {
        if (error) {
            *error = VTMakeError(VTVirtualDisplayErrorInvalidParameters, @"Virtual display mode exceeds backing bounds.");
        }
        return nil;
    }
    id<VTCGVirtualDisplayDescriptorSPI> descriptor = [[classes.descriptorClass alloc] init];
    if (!descriptor) {
        if (error) {
            *error = VTMakeError(VTVirtualDisplayErrorCreationFailed, @"Could not allocate virtual display descriptor.");
        }
        return nil;
    }
    descriptor.name = name;
    descriptor.maxPixelsWide = maxPixelWidth;
    descriptor.maxPixelsHigh = maxPixelHeight;
    descriptor.sizeInMillimeters = CGSizeMake(pointWidth * 25.4 / 110.0, pointHeight * 25.4 / 110.0);
    descriptor.vendorID = vendorID;
    descriptor.productID = productID;
    descriptor.serialNum = serialNumber;
    descriptor.queue = queue;

    id<VTCGVirtualDisplaySPI> display = [[classes.displayClass alloc] initWithDescriptor:descriptor];
    if (!display || display.displayID == kCGNullDirectDisplay) {
        if (error) {
            *error = VTMakeError(VTVirtualDisplayErrorCreationFailed, @"WindowServer rejected virtual display creation.");
        }
        return nil;
    }
    id<VTCGVirtualDisplaySettingsSPI> settings = VTBuildSettings(classes, pointWidth, pointHeight);
    if (!settings || ![display applySettings:settings]) {
        display = nil;
        if (error) {
            *error = VTMakeError(VTVirtualDisplayErrorApplyFailed, @"Initial virtual display mode apply failed.");
        }
        return nil;
    }
    VTVirtualDisplayHandle *handle = [[VTVirtualDisplayHandle alloc] init];
    handle.displayObject = display;
    handle.displayID = display.displayID;
    return handle;
}

BOOL VTApplyVirtualDisplayMode(
    VTVirtualDisplayHandle *handle,
    uint32_t pointWidth,
    uint32_t pointHeight,
    NSError **error
) {
    VTVirtualDisplayClasses classes;
    if (!VTResolveVirtualDisplayClasses(&classes)) {
        if (error) {
            *error = VTMakeError(VTVirtualDisplayErrorSPIUnavailable, @"CGVirtualDisplay SPI unavailable.");
        }
        return NO;
    }
    id<VTCGVirtualDisplaySPI> display = handle.displayObject;
    if (!display) {
        if (error) {
            *error = VTMakeError(VTVirtualDisplayErrorApplyFailed, @"Virtual display handle already released.");
        }
        return NO;
    }
    id<VTCGVirtualDisplaySettingsSPI> settings = VTBuildSettings(classes, pointWidth, pointHeight);
    if (!settings || ![display applySettings:settings]) {
        if (error) {
            *error = VTMakeError(VTVirtualDisplayErrorApplyFailed, @"WindowServer rejected virtual display mode change.");
        }
        return NO;
    }
    return YES;
}

void VTReleaseVirtualDisplayHandle(VTVirtualDisplayHandle *handle) {
    handle.displayObject = nil;
}

BOOL VTIsDisplayOnline(uint32_t displayID) {
    uint32_t count = 0;
    if (CGGetOnlineDisplayList(0, NULL, &count) != kCGErrorSuccess || count == 0) {
        return NO;
    }
    CGDirectDisplayID *list = calloc(count, sizeof(CGDirectDisplayID));
    if (!list) {
        return NO;
    }
    BOOL found = NO;
    uint32_t actual = 0;
    if (CGGetOnlineDisplayList(count, list, &actual) == kCGErrorSuccess) {
        for (uint32_t index = 0; index < actual; index++) {
            if (list[index] == (CGDirectDisplayID)displayID) {
                found = YES;
                break;
            }
        }
    }
    free(list);
    return found;
}

#endif

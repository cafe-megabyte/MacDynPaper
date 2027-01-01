#import "../PosterKit/PosterKitObjC/RenderPause.h"
#import <objc/runtime.h>

/// The object in an instance variable, `nil` if there is none of this name and type.
static id objectIn(id object, const char *name, char secondOfType) {
    Ivar ivar = object ? class_getInstanceVariable(object_getClass(object), name) : NULL;
    const char *type = ivar ? ivar_getTypeEncoding(ivar) : NULL;
    return type && type[0] == '@' && type[1] == secondOfType ? object_getIvar(object, ivar) : nil;
}

BOOL IDPEndRenderPause(id renderer) {
    dispatch_block_t giveUp = objectIn(objectIn(renderer, "_runtimeCoordinator", '"'), "_sessionExtensionsLingerBlock", '?');
    if (!giveUp) return NO;
    @try {
        giveUp();
    } @catch (NSException *exception) {
        return NO;
    }
    // PosterKit's timer would run it once more and might cut off a later session.
    dispatch_block_cancel(giveUp);
    return YES;
}

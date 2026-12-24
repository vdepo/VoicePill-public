#import "ObjCExceptionCatcher.h"

BOOL VPExecuteCatchingObjCException(void (NS_NOESCAPE ^block)(void), NSError * _Nullable * _Nullable error) {
    @try {
        if (block) {
            block();
        }
        return YES;
    } @catch (NSException *exception) {
        if (error) {
            NSString *name = exception.name ?: @"NSException";
            NSString *reason = exception.reason;
            NSString *description = reason.length > 0
                ? [NSString stringWithFormat:@"%@: %@", name, reason]
                : name;

            NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
            userInfo[NSLocalizedDescriptionKey] = description;
            if (exception.name) {
                userInfo[@"NSExceptionName"] = exception.name;
            }
            if (exception.reason) {
                userInfo[@"NSExceptionReason"] = exception.reason;
            }
            *error = [NSError errorWithDomain:@"com.voicepill.ObjCException"
                                         code:1
                                     userInfo:userInfo];
        }
        return NO;
    }
}

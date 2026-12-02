//
//  AccountDemoLaunch.m
//  ClearDrive
//
//  Debug builds only. Opens the first-run account step for `-accountDemo step`.
//

#if DEBUG
@import UIKit;

@interface CDAccountDemoLaunch : NSObject
@end

@implementation CDAccountDemoLaunch

+ (void)load {
    if (![NSProcessInfo.processInfo.arguments containsObject:@"-accountDemo"]) { return; }
    [NSNotificationCenter.defaultCenter addObserverForName:UISceneDidActivateNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) {
        Class demo = NSClassFromString(@"CDAccountDemo");
        SEL show = NSSelectorFromString(@"showIn:");
        if (![note.object isKindOfClass:UIWindowScene.class] || ![demo respondsToSelector:show]) { return; }
        ((void (*)(id, SEL, id))[demo methodForSelector:show])(demo, show, note.object);
    }];
}

@end
#endif

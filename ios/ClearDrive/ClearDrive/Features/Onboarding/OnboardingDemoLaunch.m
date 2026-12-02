//
//  OnboardingDemoLaunch.m
//  ClearDrive
//
//  Debug builds only. Opens a feature demo for `-featureDemo` without touching the app's own
//  files. Delete this and OnboardingDemo.swift once these screens have a real way in.
//

#if DEBUG
@import UIKit;

@interface CDOnboardingDemoLaunch : NSObject
@end

@implementation CDOnboardingDemoLaunch

+ (void)load {
    if (![NSProcessInfo.processInfo.arguments containsObject:@"-featureDemo"]) { return; }
    [NSNotificationCenter.defaultCenter addObserverForName:UISceneDidActivateNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) {
        Class demo = NSClassFromString(@"CDOnboardingDemo");
        SEL show = NSSelectorFromString(@"showIn:");
        if (![note.object isKindOfClass:UIWindowScene.class] || ![demo respondsToSelector:show]) { return; }
        ((void (*)(id, SEL, id))[demo methodForSelector:show])(demo, show, note.object);
    }];
}

@end
#endif

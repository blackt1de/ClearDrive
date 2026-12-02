//
//  CarPhotoDemoLaunch.m
//  ClearDrive
//
//  Debug builds only. Opens the car photo demo for `-carPhotoDemo` without touching the app's own
//  files. Delete this and CarPhotoDemo.swift once the flow has a real way in.
//

#if DEBUG
@import UIKit;

@interface CDCarPhotoDemoLaunch : NSObject
@end

@implementation CDCarPhotoDemoLaunch

+ (void)load {
    if (![NSProcessInfo.processInfo.arguments containsObject:@"-carPhotoDemo"]) { return; }
    [NSNotificationCenter.defaultCenter addObserverForName:UISceneDidActivateNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) {
        Class demo = NSClassFromString(@"CDCarPhotoDemo");
        SEL show = NSSelectorFromString(@"showIn:");
        if (![note.object isKindOfClass:UIWindowScene.class] || ![demo respondsToSelector:show]) { return; }
        ((void (*)(id, SEL, id))[demo methodForSelector:show])(demo, show, note.object);
    }];
}

@end
#endif

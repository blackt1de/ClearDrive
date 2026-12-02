//
//  BackupDemoLaunch.m
//  ClearDrive
//
//  Debug builds only. Opens the Your data pictures for `-backupDemo <state>` without touching the
//  app's own files. Delete with BackupDemo.swift once Settings opens Your data.
//

#if DEBUG
@import UIKit;

@interface CDBackupDemoLaunch : NSObject
@end

@implementation CDBackupDemoLaunch

+ (void)load {
    if (![NSProcessInfo.processInfo.arguments containsObject:@"-backupDemo"]) { return; }
    [NSNotificationCenter.defaultCenter addObserverForName:UISceneDidActivateNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) {
        Class demo = NSClassFromString(@"CDBackupDemo");
        SEL show = NSSelectorFromString(@"showIn:");
        if (![note.object isKindOfClass:UIWindowScene.class] || ![demo respondsToSelector:show]) { return; }
        ((void (*)(id, SEL, id))[demo methodForSelector:show])(demo, show, note.object);
    }];
}

@end
#endif

#import "config.h"
#import "utils.h"
#import "LauncherPreferences.h"
#import "PLPreferences.h"
#import "UIKit+hook.h"
#import <CoreFoundation/CoreFoundation.h>

static PLPreferences* pref;

void loadPreferences(BOOL reset) {
    assert(getenv("AME_HOME"));
    if (reset) {
        [pref reset];
    } else {
        pref = [[PLPreferences alloc] initWithAutomaticMigrator];
    }
}

void toggleIsolatedPref(BOOL forceEnable) {
    if (getenv("GAME_DIR")) {
        pref.instancePath = [NSString stringWithFormat:@"%s/launcher_preferences.plist", getenv("GAME_DIR")];
    }
    [pref toggleIsolationForced:forceEnable];
}

BOOL configureGameDirectory(NSString *instanceName) {
    if (!instanceName.length || [instanceName containsString:@"/"] || [instanceName containsString:@"\\"] || [instanceName isEqualToString:@"."] || [instanceName isEqualToString:@".."] ) return NO;
    NSString *home = @(getenv("AME_HOME"));
    NSString *instancePath = [[home stringByAppendingPathComponent:@"instances"] stringByAppendingPathComponent:instanceName];
    NSError *error = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:instancePath withIntermediateDirectories:YES attributes:nil error:&error]) {
        NSLog(@"[Instances] Failed to create %@: %@", instancePath, error);
        return NO;
    }
    NSString *previousDirectory = NSFileManager.defaultManager.currentDirectoryPath;
    if (![NSFileManager.defaultManager changeCurrentDirectoryPath:instancePath]) {
        NSLog(@"[Instances] Failed to change cwd to %@", instancePath);
        return NO;
    }
    if (setenv("GAME_DIR", instancePath.fileSystemRepresentation, 1) != 0) {
        NSLog(@"[Instances] Failed to update GAME_DIR for %@", instancePath);
        if (previousDirectory.length) [NSFileManager.defaultManager changeCurrentDirectoryPath:previousDirectory];
        return NO;
    }
    // Commit the selected-instance preference only after the process has switched
    // to the target directory successfully.
    setPrefObject(@"general.game_directory", instanceName);
    toggleIsolatedPref(NO);
    return YES;
}

void migrateLegacyGameDirectory(void) {
    NSString *home = @(getenv("AME_HOME"));
    NSString *instances = [home stringByAppendingPathComponent:@"instances"];
    NSString *defaultPath = [instances stringByAppendingPathComponent:@"default"];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *error = nil;
    [fm createDirectoryAtPath:defaultPath withIntermediateDirectories:YES attributes:nil error:&error];
    if (error) { NSLog(@"[Instances] Could not create default instance: %@", error); return; }

    // Move legacy game data from Documents into instances/default, leaving launcher-owned files in place.
    NSSet *launcherOwned = [NSSet setWithArray:@[@"accounts", @"controlmap", @"instances", @".demo", @"latestlog.txt", @"latestlog.old.txt", @"launcher_preferences_v2.plist", @"launcher_preferences.plist", @"resolv.conf", @"Library"]];
    NSArray *items = [fm contentsOfDirectoryAtPath:home error:&error];
    if (error) { NSLog(@"[Instances] Could not enumerate legacy root: %@", error); return; }
    for (NSString *item in items) {
        if ([launcherOwned containsObject:item]) continue;
        NSString *source = [home stringByAppendingPathComponent:item];
        NSString *destination = [defaultPath stringByAppendingPathComponent:item];
        if ([fm fileExistsAtPath:destination]) {
            NSLog(@"[Instances] Keeping both; migration destination already exists: %@", item);
            continue;
        }
        if (![fm moveItemAtPath:source toPath:destination error:&error]) {
            NSLog(@"[Instances] Migration failed for %@: %@", item, error);
            error = nil;
        } else {
            NSLog(@"[Instances] Migrated legacy game data %@ into default instance", item);
        }
    }
    // Remove the old launcher alias only if it's a symlink, never delete a real folder with data.
    NSString *legacyAlias = [home stringByAppendingPathComponent:@"Library/Application Support/minecraft"];
    NSDictionary *attrs = [fm attributesOfItemAtPath:legacyAlias error:nil];
    if ([attrs[NSFileType] isEqualToString:NSFileTypeSymbolicLink]) [fm removeItemAtPath:legacyAlias error:nil];
}

id getPrefObject(NSString *key) {
    return [pref getObject:key];
}
BOOL getPrefBool(NSString *key) {
    return [getPrefObject(key) boolValue];
}
float getPrefFloat(NSString *key) {
    return [getPrefObject(key) floatValue];
}
NSInteger getPrefInt(NSString *key) {
    return [getPrefObject(key) intValue];
}

void setPrefObject(NSString *key, id value) {
    [pref setObject:key value:value];
}
void setPrefBool(NSString *key, BOOL value) {
    setPrefObject(key, @(value));
}
void setPrefFloat(NSString *key, float value) {
    setPrefObject(key, @(value));
}
void setPrefInt(NSString *key, NSInteger value) {
    setPrefObject(key, @(value));
}

void resetWarnings() {
    for (int i = 0; i < pref.globalPref[@"warnings"].count; i++) {
        NSString *key = pref.globalPref[@"warnings"].allKeys[i];
        pref.globalPref[@"warnings"][key] = @YES;
    }
}

#pragma mark Safe area

CGRect getSafeArea(CGRect screenBounds) {
    UIEdgeInsets safeArea = UIEdgeInsetsFromString(getPrefObject(@"control.control_safe_area"));
    if (screenBounds.size.width < screenBounds.size.height) {
        safeArea = UIEdgeInsetsMake(safeArea.right, safeArea.top, safeArea.left, safeArea.bottom);
    }
    return UIEdgeInsetsInsetRect(screenBounds, safeArea);
}

void setSafeArea(CGSize screenSize, CGRect frame) {
    UIEdgeInsets safeArea;
    // TODO: make safe area consistent across opposite orientations?
    if (screenSize.width < screenSize.height) {
        safeArea = UIEdgeInsetsMake(
            frame.origin.x,
            screenSize.height - CGRectGetMaxY(frame),
            screenSize.width - CGRectGetMaxX(frame),
            frame.origin.y);
    } else {
        safeArea = UIEdgeInsetsMake(
            frame.origin.y,
            frame.origin.x,
            screenSize.height - CGRectGetMaxY(frame),
            screenSize.width - CGRectGetMaxX(frame));
    }
    setPrefObject(@"control.control_safe_area", NSStringFromUIEdgeInsets(safeArea));
}

UIEdgeInsets getDefaultSafeArea() {
    UIEdgeInsets safeArea = UIApplication.sharedApplication.windows.firstObject.safeAreaInsets;
    CGSize screenSize = UIScreen.mainScreen.bounds.size;
    if (screenSize.width < screenSize.height) {
        safeArea.left = safeArea.top;
        safeArea.right = safeArea.bottom;
    }
    safeArea.top = safeArea.bottom = 0;
    return safeArea;
}

#pragma mark Renderer
NSArray* getRendererKeys(BOOL containsDefault) {
    NSMutableArray *array = @[
        @"auto",
        @ RENDERER_NAME_GL4ES,
        @ RENDERER_NAME_MTL_ANGLE,
        @ RENDERER_NAME_MOBILEGLUES,
        @ RENDERER_NAME_VK_ZINK
    ].mutableCopy;

    if (containsDefault) {
        [array insertObject:@"(default)" atIndex:0];
    }
    
    return array;
}

NSArray* getRendererNames(BOOL containsDefault) {
    NSMutableArray *array;

    array = @[
        localize(@"preference.title.renderer.debug.auto", nil),
        localize(@"preference.title.renderer.debug.gl4es", nil),
        localize(@"preference.title.renderer.debug.angle", nil),
        localize(@"preference.title.renderer.debug.mg", nil),
        localize(@"preference.title.renderer.debug.zink", nil)
    ].mutableCopy;

    if (containsDefault) {
        [array insertObject:@"(default)" atIndex:0];
    }

    return array;
}

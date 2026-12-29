#import <Foundation/Foundation.h>

/// Runs `block` and returns the exception it threw, `nil` if none. Swift cannot catch Objective-C
/// exceptions, and one of them would end the poster: iOS restarts it a few times and then switches to
/// another wallpaper.
NSString *_Nullable IDPGuarded(void (NS_NOESCAPE ^_Nonnull block)(void));

/// From now on, writes the number of a signal that ends this process into the file `path` (0: the process
/// called `exit`). Nothing in the file means that iOS killed the process, which nobody can notice from
/// inside. Crash reports are still made.
void IDPNoteEnd(NSString *_Nonnull path);

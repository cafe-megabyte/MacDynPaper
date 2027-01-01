#import <Foundation/Foundation.h>

/// Ends the pause in which iOS takes no still image (POSTERKIT.md §8). Returns whether there was one.
///
/// After a render session, PosterKit holds on to it for another 0.75 s, in case the next one follows. It does
/// so in this process, with a block in `PRPosterRuntimeCoordinator` that gives it up. This only runs that
/// block early. If a future version of iOS lacks any of it, nothing happens, and the still image comes later.
BOOL IDPEndRenderPause(id _Nonnull renderer);

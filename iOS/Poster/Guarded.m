#import "../PosterKit/PosterKitObjC/Guarded.h"
#import <fcntl.h>
#import <signal.h>
#import <stdlib.h>
#import <unistd.h>

NSString *IDPGuarded(void (NS_NOESCAPE ^block)(void)) {
    @try {
        block();
        return nil;
    } @catch (NSException *exception) {
        return [NSString stringWithFormat:@"%@: %@", exception.name, exception.reason];
    }
}

static int endFile = -1;

/// Only functions that are safe in a signal handler.
static void writeEnd(int number) {
    if (endFile < 0) return;
    char text[2] = { (char)('0' + number / 10), (char)('0' + number % 10) };
    write(endFile, text, sizeof(text));
}

static void handleSignal(int number) {
    writeEnd(number);
    // The default action again, so that iOS writes its crash report.
    signal(number, SIG_DFL);
    raise(number);
}

static void handleExit(void) { writeEnd(0); }

void IDPNoteEnd(NSString *path) {
    if (endFile >= 0) return;
    endFile = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    if (endFile < 0) return;
    int signals[] = { SIGABRT, SIGTRAP, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGSYS, SIGTERM, SIGINT, SIGHUP, SIGQUIT, SIGPIPE };
    for (size_t i = 0; i < sizeof(signals) / sizeof(signals[0]); i++) {
        struct sigaction old;
        // Leaves alone what somebody else already handles or ignores.
        if (sigaction(signals[i], NULL, &old) == 0 && old.sa_handler == SIG_DFL) signal(signals[i], handleSignal);
    }
    atexit(handleExit);
}

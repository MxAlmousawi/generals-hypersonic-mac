// Stand-in for the game in .github/workflows/mac-launch-probe.yml: says whether macOS made it the active program and whether
// it may read the game folder.
#import <Cocoa/Cocoa.h>
#include <dirent.h>
#include <errno.h>
int main(int argc, char **argv) {
	@autoreleasepool {
		[NSApplication sharedApplication];
		[NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
		NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 400, 200) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
		[w makeKeyAndOrderFront:nil];
		[NSApp activateIgnoringOtherApps:YES];
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
			const char *zh = getenv("CNC_GENERALS_ZH_PATH");
			DIR *d = zh ? opendir(zh) : NULL;
			int e = errno;
			printf("PROBE pid %d active %d key %d front '%s' bundle '%s' read game folder: %s\n", getpid(), (int)[NSApp isActive], (int)[w isKeyWindow],
				[[[[NSWorkspace sharedWorkspace] frontmostApplication] localizedName] UTF8String], [[[NSBundle mainBundle] bundlePath] UTF8String], d ? "yes" : strerror(e));
			printf("Exiting with code 0\n");
			fflush(stdout);
			exit(0);
		});
		[NSApp run];
	}
	return 0;
}

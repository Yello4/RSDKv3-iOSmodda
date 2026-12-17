#ifndef COCOA_HELPERS_H
#define COCOA_HELPERS_H

// iOS helpers for the moddable RSDKv3 iOS port (implemented in iOSHelpers.mm).

// The app's Documents folder (no trailing slash). The Files app shows it as On My iPhone > RSDKv3
// because Info.plist sets UIFileSharingEnabled and LSSupportsOpeningDocumentsInPlace.
// Data.rsdk, settings.ini, saves, log.txt, mods/ and Scripts/ live here.
const char *getDocumentsPath(void);

// Runs before the engine starts: changes into Documents, rotates log.txt, checks for Data.rsdk
// (explains where to put it when it's missing) and offers the on-device mod manager, which writes
// mods/modconfig.ini. Returns false when the app should quit instead of starting the engine.
bool iOS_PrepareLaunch(void);

#endif

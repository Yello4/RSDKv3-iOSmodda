#ifndef COCOA_HELPERS_H
#define COCOA_HELPERS_H

// iOS helpers for the moddable RSDKv3 iOS port (implemented in iOSHelpers.mm and GameLibrary.mm).

// The app's Documents folder (no trailing slash). The Files app shows it as On My iPhone > RSDKv3
// because Info.plist sets UIFileSharingEnabled and LSSupportsOpeningDocumentsInPlace.
const char *getDocumentsPath(void);

// The folder of the game picked in the launcher library (no trailing slash):
// Documents/Games/<Game Name>, or Documents itself for a Data.rsdk kept at the top level (older setups).
// Data.rsdk (or a Data folder), settings.ini, log.txt, mods/ and Scripts/ for that game live here.
const char *getGameRootPath(void);

// Where that game's saves go (no trailing slash): <game folder>/saves, or Documents for the top-level game
// so saves made before the launcher existed keep working.
const char *getGameSavePath(void);

// Runs before the engine starts: shows the game library, then changes into the chosen game's folder,
// rotates its log.txt and makes sure its data pack is named Data.rsdk.
// Returns false when the app should quit instead of starting the engine.
bool iOS_PrepareLaunch(void);

#endif

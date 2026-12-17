// iOS launcher for the moddable RSDKv3 iOS port.
//
// - Documents folder = the engine's working folder (Data.rsdk, settings.ini, saves, log.txt, mods/, Scripts/)
//   The app chdir()s there, so every relative path the engine uses lands in it.
// - Explains where to put Data.rsdk when it's missing (and offers to rename a lone .rsdk to Data.rsdk)
// - On-device mod manager: turn mods in mods/ on or off before the game starts (writes mods/modconfig.ini)
// - Rotates log.txt (previous run -> log-previous.txt)
//
// No game data is bundled with the app.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#include "SDL.h"

#include <sys/utsname.h>
#include <unistd.h>
#include <string>
#include <vector>
#include <algorithm>
#include <cstdio>
#include <cstdarg>
#include <cstring>

#include "cocoaHelpers.hpp"

#ifndef RSDK_IOS_PORT_VERSION
#define RSDK_IOS_PORT_VERSION "dev"
#endif

static std::string g_docs;

const char *getDocumentsPath(void)
{
    static char pathStorage[1024] = { 0 };

    if (!pathStorage[0]) {
        @autoreleasepool {
            NSArray *urls = [[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask];
            if (urls.count)
                strncpy(pathStorage, [urls[0] fileSystemRepresentation], sizeof(pathStorage) - 1);
        }
    }

    return pathStorage;
}

// ---------------------------------------------------------------------------------------------
// small helpers
// ---------------------------------------------------------------------------------------------

static std::string Lower(std::string s)
{
    std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) { return (char)std::tolower(c); });
    return s;
}

static std::string Trim(std::string s)
{
    size_t a = s.find_first_not_of(" \t\r\n");
    if (a == std::string::npos)
        return "";
    size_t b = s.find_last_not_of(" \t\r\n");
    return s.substr(a, b - a + 1);
}

static bool EndsWithNoCase(const std::string &s, const std::string &suffix)
{
    if (suffix.size() > s.size())
        return false;
    return Lower(s.substr(s.size() - suffix.size())) == Lower(suffix);
}

static std::string DocPath(const std::string &name) { return g_docs + "/" + name; }

static bool FileExists(const std::string &path)
{
    FILE *f = fopen(path.c_str(), "rb");
    if (f) {
        fclose(f);
        return true;
    }
    return false;
}

static bool IsDir(const std::string &path)
{
    BOOL dir = NO;
    @autoreleasepool {
        if (![[NSFileManager defaultManager] fileExistsAtPath:[NSString stringWithUTF8String:path.c_str()] isDirectory:&dir])
            return false;
    }
    return dir == YES;
}

static long long FileSize(const std::string &path)
{
    FILE *f = fopen(path.c_str(), "rb");
    if (!f)
        return -1;
    fseek(f, 0, SEEK_END);
    long long size = ftell(f);
    fclose(f);
    return size;
}

static void LogLine(const char *fmt, ...)
{
    std::string path = DocPath("log.txt");
    FILE *f          = fopen(path.c_str(), "a");
    if (!f)
        return;
    va_list args;
    va_start(args, fmt);
    vfprintf(f, fmt, args);
    va_end(args);
    fputc('\n', f);
    fclose(f);
}

static std::vector<std::string> ListDir(const std::string &dirPath)
{
    std::vector<std::string> names;
    @autoreleasepool {
        NSString *dir  = [NSString stringWithUTF8String:dirPath.c_str()];
        NSArray *items = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil];
        for (NSString *item in items) names.push_back([item UTF8String]);
    }
    std::sort(names.begin(), names.end(), [](const std::string &a, const std::string &b) { return Lower(a) < Lower(b); });
    return names;
}

static void MakeDir(const std::string &path)
{
    @autoreleasepool {
        [[NSFileManager defaultManager] createDirectoryAtPath:[NSString stringWithUTF8String:path.c_str()]
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
    }
}

// Finds a file inside dir whose name matches `name` ignoring case; returns the real name or "".
static std::string FindNoCase(const std::string &dir, const std::string &name)
{
    for (const std::string &entry : ListDir(dir))
        if (Lower(entry) == Lower(name))
            return entry;
    return "";
}

// Shows a message box; returns the index of the pressed button (or -1)
static int Ask(const char *title, const std::string &message, const std::vector<std::string> &buttons)
{
    std::vector<SDL_MessageBoxButtonData> data;
    for (size_t i = 0; i < buttons.size(); ++i) {
        SDL_MessageBoxButtonData b = {};
        b.buttonid                 = (int)i;
        b.text                     = buttons[i].c_str();
        if (i == 0)
            b.flags |= SDL_MESSAGEBOX_BUTTON_RETURNKEY_DEFAULT;
        data.push_back(b);
    }

    SDL_MessageBoxData box = {};
    box.flags              = SDL_MESSAGEBOX_INFORMATION;
    box.window             = NULL;
    box.title              = title;
    box.message            = message.c_str();
    box.numbuttons         = (int)data.size();
    box.buttons            = data.data();

    int pressed = -1;
    if (SDL_ShowMessageBox(&box, &pressed) < 0) {
        LogLine("[iOS] could not show message box: %s", SDL_GetError());
        return -1;
    }
    return pressed;
}

// ---------------------------------------------------------------------------------------------
// mods
// ---------------------------------------------------------------------------------------------

struct IOSMod {
    std::string folder;
    std::string name;
    bool active     = false;
    bool txtScripts = false;
};

static std::string ModsDir() { return DocPath("mods"); }

// Reads "key=value" pairs from a simple ini; section "" means top level (before any [section])
static std::vector<std::pair<std::string, std::string>> ReadIniSection(const std::string &path, const std::string &section)
{
    std::vector<std::pair<std::string, std::string>> out;
    FILE *f = fopen(path.c_str(), "r");
    if (!f)
        return out;
    std::string current;
    char buf[0x400];
    while (fgets(buf, sizeof(buf), f)) {
        std::string line = Trim(buf);
        if (line.empty() || line[0] == ';' || line[0] == '#')
            continue;
        if (line[0] == '[') {
            size_t end = line.find(']');
            current    = Lower(Trim(line.substr(1, end == std::string::npos ? std::string::npos : end - 1)));
            continue;
        }
        if (current != Lower(section))
            continue;
        size_t eq = line.find('=');
        if (eq == std::string::npos)
            continue;
        out.push_back({ Trim(line.substr(0, eq)), Trim(line.substr(eq + 1)) });
    }
    fclose(f);
    return out;
}

static bool IniTrue(const std::string &v)
{
    std::string l = Lower(v);
    return l == "true" || l == "1" || l == "y" || l == "yes";
}

static bool LoadModInfo(const std::string &folder, bool active, IOSMod *mod)
{
    std::string dir = ModsDir() + "/" + folder;
    if (!IsDir(dir))
        return false;
    std::string ini = FindNoCase(dir, "mod.ini");
    if (ini.empty())
        return false;

    mod->folder = folder;
    mod->name   = folder;
    mod->active = active;
    for (auto &kv : ReadIniSection(dir + "/" + ini, "")) {
        std::string key = Lower(kv.first);
        if (key == "name" && !kv.second.empty())
            mod->name = kv.second;
        else if (key == "txtscripts")
            mod->txtScripts = IniTrue(kv.second);
    }
    return true;
}

// Same order rules as the engine: modconfig.ini order first, then any new folders (off by default)
static std::vector<IOSMod> ScanMods()
{
    std::vector<IOSMod> mods;
    if (!IsDir(ModsDir()))
        return mods;

    std::string cfgName = FindNoCase(ModsDir(), "modconfig.ini");
    if (!cfgName.empty()) {
        for (auto &kv : ReadIniSection(ModsDir() + "/" + cfgName, "mods")) {
            IOSMod mod;
            if (LoadModInfo(kv.first, IniTrue(kv.second), &mod))
                mods.push_back(mod);
        }
    }

    for (const std::string &entry : ListDir(ModsDir())) {
        bool known = false;
        for (auto &m : mods)
            if (m.folder == entry)
                known = true;
        if (known)
            continue;
        IOSMod mod;
        if (LoadModInfo(entry, false, &mod))
            mods.push_back(mod);
    }
    return mods;
}

static void SaveModConfig(const std::vector<IOSMod> &mods)
{
    std::string cfgName = FindNoCase(ModsDir(), "modconfig.ini");
    if (!cfgName.empty() && cfgName != "modconfig.ini")
        remove((ModsDir() + "/" + cfgName).c_str());

    FILE *f = fopen((ModsDir() + "/modconfig.ini").c_str(), "w");
    if (!f) {
        LogLine("[iOS] could not write mods/modconfig.ini");
        return;
    }
    fprintf(f, "[mods]\n");
    for (auto &m : mods) fprintf(f, "%s=%s\n", m.folder.c_str(), m.active ? "true" : "false");
    fclose(f);
}

static int CountActive(const std::vector<IOSMod> &mods)
{
    int n = 0;
    for (auto &m : mods)
        if (m.active)
            ++n;
    return n;
}

static std::string Shorten(const std::string &s, size_t max)
{
    if (s.size() <= max)
        return s;
    return s.substr(0, max - 1) + "…";
}

// Toggle screen: a page of mods at a time, tap to switch on/off
static void ModManager(std::vector<IOSMod> &mods)
{
    const size_t perPage = 6;
    size_t page          = 0;
    while (true) {
        size_t pages = (mods.size() + perPage - 1) / perPage;
        if (page >= pages)
            page = 0;

        std::vector<std::string> labels;
        size_t first = page * perPage;
        size_t last  = std::min(mods.size(), first + perPage);
        for (size_t i = first; i < last; ++i) labels.push_back(std::string(mods[i].active ? "✅ " : "⬜️ ") + Shorten(mods[i].name, 32));
        bool hasMore = pages > 1;
        if (hasMore)
            labels.push_back("More mods…");
        labels.push_back("Done");

        char msg[256];
        snprintf(msg, sizeof(msg), "Tap a mod to turn it on or off. %d of %d on.%s", CountActive(mods), (int)mods.size(),
                 hasMore ? " " : "");
        std::string message = msg;
        if (hasMore) {
            char pg[64];
            snprintf(pg, sizeof(pg), "(page %d of %d)", (int)page + 1, (int)pages);
            message += pg;
        }

        int b = Ask("Mods", message, labels);
        if (b < 0)
            return;
        int count = (int)(last - first);
        if (b < count) {
            IOSMod &m = mods[first + b];
            m.active  = !m.active;
            SaveModConfig(mods);
            LogLine("[iOS] mod %s -> %s", m.folder.c_str(), m.active ? "on" : "off");
            continue;
        }
        if (hasMore && b == count) {
            ++page;
            continue;
        }
        return; // Done
    }
}

// ---------------------------------------------------------------------------------------------

static void WriteHelpFile()
{
    FILE *f = fopen(DocPath("HOW TO USE.txt").c_str(), "w");
    if (!f)
        return;
    fprintf(f, "RSDKv3 for iOS (moddable) - everything goes in THIS folder: Files app > On My iPhone > RSDKv3\n\n");
    fprintf(f, "GAME DATA\n");
    fprintf(f, "  Copy Data.rsdk from your own copy of Sonic CD (Steam, Sonic Origins, or the old mobile app) here.\n");
    fprintf(f, "  No game data comes with the app.\n\n");
    fprintf(f, "MODS\n");
    fprintf(f, "  Put each mod in its own folder inside the 'mods' folder, e.g. mods/MyMod/mod.ini + mods/MyMod/Data/...\n");
    fprintf(f, "  When you open the app with mods installed, tap Mods to turn them on or off.\n");
    fprintf(f, "  Script mods also need the decompiled scripts: put the 'Scripts' folder from\n");
    fprintf(f, "  github.com/RSDKModding/RSDKv3-Script-Decompilation right here (next to Data.rsdk).\n\n");
    fprintf(f, "OTHER FILES\n");
    fprintf(f, "  settings.ini, saves and log.txt are written here. Send log.txt if something goes wrong.\n");
    fprintf(f, "  Set DevMenu=true in settings.ini for the developer menu.\n");
    fclose(f);
}

static void RotateLog()
{
    std::string log  = DocPath("log.txt");
    std::string prev = DocPath("log-previous.txt");
    if (FileExists(log)) {
        remove(prev.c_str());
        rename(log.c_str(), prev.c_str());
    }
}

// Makes sure Data.rsdk is there. Returns false to quit.
static bool EnsureDataFile()
{
    while (true) {
        std::string real = FindNoCase(g_docs, "Data.rsdk");
        if (!real.empty()) {
            if (real != "Data.rsdk") {
                rename(DocPath(real).c_str(), DocPath("Data.rsdk").c_str());
                LogLine("[iOS] renamed %s to Data.rsdk", real.c_str());
            }
            LogLine("[iOS] Data.rsdk: %lld bytes", FileSize(DocPath("Data.rsdk")));
            return true;
        }

        std::vector<std::string> packs;
        for (const std::string &name : ListDir(g_docs))
            if (EndsWithNoCase(name, ".rsdk"))
                packs.push_back(name);

        if (packs.size() == 1) {
            int b = Ask("Use this data file?", "Found " + packs[0] + ". Rename it to Data.rsdk and play it?", { "Rename and play", "Quit" });
            if (b == 0) {
                rename(DocPath(packs[0]).c_str(), DocPath("Data.rsdk").c_str());
                LogLine("[iOS] renamed %s to Data.rsdk", packs[0].c_str());
                continue;
            }
            return false;
        }

        LogLine("[iOS] no Data.rsdk found");
        int b = Ask("No game data found",
                    "Copy Data.rsdk from your own copy of Sonic CD into this app's folder:\n\nFiles app > On My iPhone > RSDKv3\n\nMods go in "
                    "the mods folder there. Then come back and tap Check again.",
                    { "Check again", "Quit" });
        if (b == 0)
            continue;
        return false;
    }
}

bool iOS_PrepareLaunch(void)
{
    g_docs = getDocumentsPath();
    MakeDir(g_docs);
    MakeDir(ModsDir());
    chdir(g_docs.c_str());

    RotateLog();
    WriteHelpFile();

    SDL_SetHint(SDL_HINT_ORIENTATIONS, "LandscapeLeft LandscapeRight");
    SDL_SetHint(SDL_HINT_TOUCH_MOUSE_EVENTS, "0"); // the engine reads fingers directly
    SDL_SetHint(SDL_HINT_IOS_HIDE_HOME_INDICATOR, "2");
    SDL_SetHint(SDL_HINT_VIDEO_ALLOW_SCREENSAVER, "0");
    SDL_InitSubSystem(SDL_INIT_VIDEO | SDL_INIT_EVENTS);

    {
        struct utsname sys;
        uname(&sys);
        NSString *osVersion = [[UIDevice currentDevice] systemVersion];
        LogLine("==== RSDKv3 iOS port %s | %s | iOS %s ====", RSDK_IOS_PORT_VERSION, sys.machine, [osVersion UTF8String]);
        LogLine("[iOS] Documents: %s", g_docs.c_str());
    }

    if (!EnsureDataFile())
        return false;

    std::vector<IOSMod> mods = ScanMods();
    LogLine("[iOS] %d mods found", (int)mods.size());
    while (!mods.empty()) {
        char msg[200];
        snprintf(msg, sizeof(msg), "%d mod%s installed, %d on.", (int)mods.size(), mods.size() == 1 ? "" : "s", CountActive(mods));
        int b = Ask("Sonic CD", msg, { "Play", "Mods", "Quit" });
        if (b == 0)
            break;
        if (b == 1) {
            ModManager(mods);
            continue;
        }
        return false;
    }

    if (!mods.empty())
        SaveModConfig(mods); // keep new folders listed so the engine and the dev menu agree

    bool needsScripts = false;
    for (auto &m : mods)
        if (m.active && m.txtScripts)
            needsScripts = true;
    if (needsScripts && FindNoCase(g_docs, "Scripts").empty()) {
        LogLine("[iOS] an active mod needs Scripts/ but it is missing");
        int b = Ask("Scripts folder missing",
                    "A mod you turned on uses scripts. Put the Scripts folder from the RSDKv3 Script Decompilation into On My iPhone > RSDKv3, "
                    "or that mod won't work.",
                    { "Play anyway", "Quit" });
        if (b != 0)
            return false;
    }

    for (auto &m : mods)
        if (m.active)
            LogLine("[iOS] active mod: %s (%s)", m.name.c_str(), m.folder.c_str());

    @autoreleasepool {
        dispatch_block_t keepAwake = ^{ [UIApplication sharedApplication].idleTimerDisabled = YES; };
        if ([NSThread isMainThread])
            keepAwake();
        else
            dispatch_sync(dispatch_get_main_queue(), keepAwake);
    }

    LogLine("[iOS] starting engine");
    return true;
}

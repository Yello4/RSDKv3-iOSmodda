#ifndef MOD_API_H
#define MOD_API_H

#if RETRO_USE_MOD_LOADER
#include <string>
#include <vector>
#include <map>
#include <unordered_map>
#include <tinyxml2.h>

#define PLAYERNAME_COUNT (0x10)

struct ModInfo {
    std::string name;
    std::string desc;
    std::string author;
    std::string version;
    std::map<std::string, std::string> fileMap;
    std::string folder;
    bool useScripts;
    int disableFocusPause;
    bool redirectSave;
    bool disableSaveIniOverride;
    std::string savePath;
    bool active;
    int dataFileCount   = 0;
    int scriptFileCount = 0;
    int videoFileCount  = 0;
};

extern std::vector<ModInfo> modList;
extern int activeMod;

extern char modsPath[0x100];

extern bool redirectSave;
extern bool disableSaveIniOverride;

extern char modTypeNames[OBJECT_COUNT][0x40];
extern char modScriptPaths[OBJECT_COUNT][0x40];
extern byte modScriptFlags[OBJECT_COUNT];
extern byte modObjCount;

extern char playerNames[PLAYERNAME_COUNT][0x20];
extern byte playerCount;

inline void SetActiveMod(int id) { activeMod = id; }

void InitMods();
bool LoadMod(ModInfo *info, std::string modsPath, std::string folder, bool active);
void ScanModFolder(ModInfo *info);
void SaveMods();

int OpenModMenu();

// mods/modlog.txt (written on iOS only; no-ops elsewhere)
void ModLog(const char *fmt, ...);
void ModLogFile(const char *kind, const char *request, const char *path);

// Loose text scripts: the folders (relative to the game folder) searched for "Data/Scripts/<path>" when text
// scripts are on and no active mod has the file. "Scripts/" first, like upstream.
extern std::vector<std::string> txtScriptRoots;
std::string FindTxtScript(const std::string &scriptPath);

void RefreshEngine();

#endif

#if RETRO_USE_MOD_LOADER || !RETRO_USE_ORIGINAL_CODE
extern char savePath[0x100];
int GetSceneID(byte listID, const char *sceneName);
#endif

#endif
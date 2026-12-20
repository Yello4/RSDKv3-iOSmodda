// Game library for the moddable RSDKv3 iOS port: a launcher shown before the engine starts.
//
// Games live in Documents/Games/<Game Name>/, each with its own Data.rsdk (or Data folder), mods/ and saves/.
// A Data.rsdk at the top of Documents (setups from before the launcher) shows up as a game too.
//
// Per game, stored inside its folder:
//   game.json    {"name": "...", "settings": {"lastPlayed": <unix time>, "playCount": n}}  (unknown keys are kept)
//   icon.png     square icon       \
//   banner.png   wide card art      > optional; picked in the app from Photos or Files. Generated art is used when missing.
//   logo.png     logo over banner  /
//
// The UI is plain UIKit in its own UIWindow. iOS_RunGameLibrary() blocks SDL_main by spinning the main run loop
// (exactly what SDL's own UIKit message boxes do) until a game is picked, then hides the window and returns, and the
// engine boots with that game's folder. Going back to the library mid-game is not supported (the engine keeps global
// state for one data pack per process): close the app from the app switcher and open it again.
//
// Optional background music (LauncherMusic.mm) loops the audio file in Documents/Launcher while the library is up and is
// stopped and released before the engine starts.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#if __has_include(<PhotosUI/PhotosUI.h>)
#import <PhotosUI/PhotosUI.h>
#define RL_HAS_PHPICKER 1
#else
#define RL_HAS_PHPICKER 0
#endif

#include <string>
#include <vector>

#include "iOSLauncher.hpp"
#include "LauncherMusic.h"

#pragma clang diagnostic ignored "-Wdeprecated-declarations"

static NSString *const RLGamesFolder = @"Games";

typedef NS_ENUM(NSInteger, RLDataKind) {
    RLDataNone = 0,
    RLDataPack,      // Data.rsdk (any case)
    RLDataOtherPack, // a single other *.rsdk (renamed to Data.rsdk at launch)
    RLDataFolder,    // a loose Data folder
};

typedef NS_ENUM(NSInteger, RLArtKind) {
    RLArtIcon = 0,
    RLArtBanner,
    RLArtLogo,
};

static NSString *RLArtFile(RLArtKind kind)
{
    switch (kind) {
        case RLArtIcon: return @"icon.png";
        case RLArtBanner: return @"banner.png";
        default: return @"logo.png";
    }
}

static NSString *RLArtTitle(RLArtKind kind)
{
    switch (kind) {
        case RLArtIcon: return @"Icon";
        case RLArtBanner: return @"Banner";
        default: return @"Logo";
    }
}

static std::string RLStd(NSString *s) { return s ? std::string(s.UTF8String) : std::string(); }
static NSString *RLNS(const std::string &s) { return [NSString stringWithUTF8String:s.c_str()] ?: @""; }

static NSString *RLFindNoCase(NSString *dir, NSString *name) { return RLNS(iOS_FindNoCase(RLStd(dir), RLStd(name))); }

static BOOL RLIsDir(NSString *path)
{
    BOOL dir = NO;
    return [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&dir] && dir;
}

static long long RLFileSize(NSString *path)
{
    NSDictionary *attr = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
    return attr ? [attr fileSize] : -1;
}

static NSString *RLByteString(long long bytes)
{
    if (bytes < 0)
        return @"";
    return [NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile];
}

// ---------------------------------------------------------------------------------------------
// generated default art
// ---------------------------------------------------------------------------------------------

static uint32_t RLHash(NSString *s)
{
    uint32_t h = 2166136261u;
    for (NSUInteger i = 0; i < s.length; ++i) {
        h ^= [s characterAtIndex:i];
        h *= 16777619u;
    }
    return h;
}

static UIColor *RLColor(NSString *seed, CGFloat shift, CGFloat sat, CGFloat bri)
{
    CGFloat hue = (CGFloat)(RLHash(seed) % 360) / 360.0 + shift;
    hue -= floor(hue);
    return [UIColor colorWithHue:hue saturation:sat brightness:bri alpha:1.0];
}

static NSString *RLInitials(NSString *name)
{
    NSMutableString *out = [NSMutableString string];
    for (NSString *word in [name componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]) {
        if (!word.length)
            continue;
        NSRange r = [word rangeOfComposedCharacterSequenceAtIndex:0];
        [out appendString:[[word substringWithRange:r] uppercaseString]];
        if (out.length >= 2)
            break;
    }
    return out.length ? out : @"?";
}

static void RLFillGradient(CGContextRef ctx, CGRect rect, UIColor *a, UIColor *b, CGPoint from, CGPoint to)
{
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    NSArray *colors       = @[ (__bridge id)a.CGColor, (__bridge id)b.CGColor ];
    CGFloat locs[]        = { 0.0, 1.0 };
    CGGradientRef grad    = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, locs);
    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx, rect);
    CGContextDrawLinearGradient(ctx, grad, from, to, kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGContextRestoreGState(ctx);
    CGGradientRelease(grad);
    CGColorSpaceRelease(space);
}

static UIImage *RLDefaultBanner(NSString *seed)
{
    CGSize size                           = CGSizeMake(640, 360);
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale                          = 1;
    UIGraphicsImageRenderer *r            = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
        CGContextRef ctx = c.CGContext;
        CGRect rect      = CGRectMake(0, 0, size.width, size.height);
        RLFillGradient(ctx, rect, RLColor(seed, 0.0, 0.75, 0.55), RLColor(seed, 0.12, 0.85, 0.22), CGPointZero,
                       CGPointMake(size.width, size.height));
        // rings and speed stripes, seeded by the name so every game looks different
        uint32_t h = RLHash(seed);
        CGContextSetLineWidth(ctx, 18);
        for (int i = 0; i < 4; ++i) {
            CGFloat radius = 60 + ((h >> (i * 5)) % 140);
            CGFloat x      = (CGFloat)((h >> (i * 3)) % 640);
            CGFloat y      = (CGFloat)((h >> (i * 4 + 2)) % 360);
            CGContextSetStrokeColorWithColor(ctx, [[UIColor whiteColor] colorWithAlphaComponent:0.06 + 0.03 * i].CGColor);
            CGContextStrokeEllipseInRect(ctx, CGRectMake(x - radius, y - radius, radius * 2, radius * 2));
        }
        CGContextSetFillColorWithColor(ctx, [[UIColor whiteColor] colorWithAlphaComponent:0.07].CGColor);
        for (int i = 0; i < 6; ++i) {
            CGFloat y = 40 + i * 52 + (h % 20);
            CGFloat w = 140 + ((h >> i) % 260);
            CGContextFillRect(ctx, CGRectMake(size.width - w - (i * 37 % 90), y, w, 6));
        }
    }];
}

static UIImage *RLDefaultIcon(NSString *seed, NSString *name)
{
    CGSize size                           = CGSizeMake(256, 256);
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale                          = 1;
    UIGraphicsImageRenderer *r            = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
        CGRect rect = CGRectMake(0, 0, size.width, size.height);
        RLFillGradient(c.CGContext, rect, RLColor(seed, 0.05, 0.8, 0.85), RLColor(seed, -0.08, 0.9, 0.45), CGPointMake(0, 0),
                       CGPointMake(0, size.height));
        NSString *text           = RLInitials(name);
        NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
        p.alignment              = NSTextAlignmentCenter;
        NSDictionary *attrs      = @{
            NSFontAttributeName : [UIFont systemFontOfSize:(text.length > 1 ? 108 : 140) weight:UIFontWeightHeavy],
            NSForegroundColorAttributeName : [UIColor whiteColor],
            NSParagraphStyleAttributeName : p,
        };
        CGSize ts = [text sizeWithAttributes:attrs];
        [text drawInRect:CGRectMake(0, (size.height - ts.height) / 2, size.width, ts.height) withAttributes:attrs];
    }];
}

// Resizes (and for icons, center-crops to a square) a picked image, baking in its orientation.
static UIImage *RLPrepareImage(UIImage *img, RLArtKind kind)
{
    if (!img)
        return nil;
    CGSize src    = img.size;
    CGFloat maxSide = kind == RLArtIcon ? 512 : (kind == RLArtBanner ? 1280 : 1024);
    CGRect crop   = CGRectMake(0, 0, src.width, src.height);
    if (kind == RLArtIcon) {
        CGFloat side = MIN(src.width, src.height);
        crop         = CGRectMake((src.width - side) / 2, (src.height - side) / 2, side, side);
    }
    CGFloat scale = MIN(1.0, maxSide / MAX(crop.size.width, crop.size.height));
    CGSize out    = CGSizeMake(floor(crop.size.width * scale), floor(crop.size.height * scale));
    if (out.width < 1 || out.height < 1)
        return nil;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale                          = 1;
    format.opaque                         = kind != RLArtLogo;
    UIGraphicsImageRenderer *r            = [[UIGraphicsImageRenderer alloc] initWithSize:out format:format];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [img drawInRect:CGRectMake(-crop.origin.x * scale, -crop.origin.y * scale, src.width * scale, src.height * scale)];
    }];
}

// ---------------------------------------------------------------------------------------------
// game model
// ---------------------------------------------------------------------------------------------

@interface RLGame : NSObject
@property (nonatomic, copy) NSString *dir;
@property (nonatomic, copy) NSString *folderName;
@property (nonatomic) BOOL isRoot;
@property (nonatomic, strong) NSMutableDictionary *json;
@property (nonatomic) RLDataKind dataKind;
@property (nonatomic, copy) NSString *dataName;
@property (nonatomic) long long dataSize;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, UIImage *> *artCache;
@property (nonatomic, copy) NSString *name; // game.json name, or the default name
@property (nonatomic, readonly) NSString *defaultName;
@property (nonatomic, readonly) NSMutableDictionary *settings;
@property (nonatomic, readonly) double lastPlayed;
@property (nonatomic, readonly) NSInteger playCount;
@property (nonatomic, readonly) NSString *modsDir;
@property (nonatomic, readonly) NSString *savesDir;
@property (nonatomic, readonly) NSString *relativeDir;
@property (nonatomic, readonly) NSString *dataDescription;
+ (instancetype)gameAt:(NSString *)dir root:(BOOL)isRoot;
- (void)saveJSON;
- (void)markPlayed;
- (void)refreshData;
- (std::vector<IOSMod>)mods;
- (BOOL)hasCustomArt:(RLArtKind)kind;
- (UIImage *)art:(RLArtKind)kind;
- (BOOL)setArt:(UIImage *)image kind:(RLArtKind)kind;
// Delete Game. A Games/<name> game: removes that whole folder (data, saves, mods, settings, art).
// The top-level Documents game: removes only its data pack (Data.rsdk / the lone .rsdk / Data folder); its saves,
// settings and mods at the top of Documents stay. Returns NO with a reason when nothing was deleted.
- (BOOL)deleteFromDisk:(NSString **)error;
- (NSString *)deleteWarning;
@end

@implementation RLGame

+ (instancetype)gameAt:(NSString *)dir root:(BOOL)isRoot
{
    RLGame *g    = [[RLGame alloc] init];
    g.dir        = dir;
    g.isRoot     = isRoot;
    g.folderName = isRoot ? @"" : dir.lastPathComponent;
    g.artCache   = [NSMutableDictionary dictionary];
    [g loadJSON];
    [g refreshData];
    return g;
}

- (NSString *)jsonPath { return [self.dir stringByAppendingPathComponent:@"game.json"]; }

- (void)loadJSON
{
    NSData *data = [NSData dataWithContentsOfFile:self.jsonPath];
    id obj       = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil] : nil;
    self.json    = [obj isKindOfClass:[NSMutableDictionary class]] ? obj : [NSMutableDictionary dictionary];
    if (![self.json[@"settings"] isKindOfClass:[NSMutableDictionary class]])
        self.json[@"settings"] = [NSMutableDictionary dictionary];
}

- (void)saveJSON
{
    NSData *data = [NSJSONSerialization dataWithJSONObject:self.json options:NSJSONWritingPrettyPrinted error:nil];
    [data writeToFile:self.jsonPath atomically:YES];
}

- (NSMutableDictionary *)settings { return self.json[@"settings"]; }

- (NSString *)defaultName { return self.isRoot ? @"Sonic CD" : self.folderName; }

- (NSString *)name
{
    NSString *n = self.json[@"name"];
    if ([n isKindOfClass:[NSString class]]) {
        n = [n stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (n.length)
            return n;
    }
    return self.defaultName;
}

- (void)setName:(NSString *)name
{
    name = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (name.length)
        self.json[@"name"] = name;
    else
        [self.json removeObjectForKey:@"name"];
    [self.artCache removeAllObjects]; // default art follows the name
    [self saveJSON];
}

- (double)lastPlayed
{
    id v = self.settings[@"lastPlayed"];
    return [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : 0;
}

- (NSInteger)playCount
{
    id v = self.settings[@"playCount"];
    return [v respondsToSelector:@selector(integerValue)] ? [v integerValue] : 0;
}

- (void)markPlayed
{
    self.settings[@"lastPlayed"] = @((long long)[[NSDate date] timeIntervalSince1970]);
    self.settings[@"playCount"]  = @(self.playCount + 1);
    [self saveJSON];
}

- (NSString *)modsDir { return [self.dir stringByAppendingPathComponent:@"mods"]; }
- (NSString *)savesDir { return self.isRoot ? self.dir : [self.dir stringByAppendingPathComponent:@"saves"]; }

- (NSString *)relativeDir
{
    return self.isRoot ? @"On My iPhone > RSDKv3" : [NSString stringWithFormat:@"On My iPhone > RSDKv3 > Games > %@", self.folderName];
}

- (void)refreshData
{
    self.dataKind = RLDataNone;
    self.dataName = @"";
    self.dataSize = -1;

    NSString *pack = RLFindNoCase(self.dir, @"Data.rsdk");
    if (pack.length) {
        self.dataKind = RLDataPack;
        self.dataName = pack;
        self.dataSize = RLFileSize([self.dir stringByAppendingPathComponent:pack]);
        return;
    }
    NSMutableArray *packs = [NSMutableArray array];
    for (NSString *item in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:self.dir error:nil])
        if ([item.pathExtension caseInsensitiveCompare:@"rsdk"] == NSOrderedSame)
            [packs addObject:item];
    if (packs.count == 1) {
        self.dataKind = RLDataOtherPack;
        self.dataName = packs[0];
        self.dataSize = RLFileSize([self.dir stringByAppendingPathComponent:packs[0]]);
        return;
    }
    NSString *folder = RLFindNoCase(self.dir, @"Data");
    if (folder.length && RLIsDir([self.dir stringByAppendingPathComponent:folder])) {
        self.dataKind = RLDataFolder;
        self.dataName = folder;
    }
}

- (NSString *)dataDescription
{
    switch (self.dataKind) {
        case RLDataPack: return [NSString stringWithFormat:@"%@ · %@", self.dataName, RLByteString(self.dataSize)];
        case RLDataOtherPack: return [NSString stringWithFormat:@"%@ (used as Data.rsdk)", self.dataName];
        case RLDataFolder: return @"Data folder";
        default: return @"No game data yet";
    }
}

- (std::vector<IOSMod>)mods { return iOS_ScanMods(RLStd(self.modsDir)); }

- (NSString *)artPath:(RLArtKind)kind { return [self.dir stringByAppendingPathComponent:RLArtFile(kind)]; }

- (BOOL)hasCustomArt:(RLArtKind)kind { return [[NSFileManager defaultManager] fileExistsAtPath:[self artPath:kind]]; }

// Custom art if set, otherwise generated (the logo has no generated version: the name is drawn instead)
- (UIImage *)art:(RLArtKind)kind
{
    UIImage *img = self.artCache[@(kind)];
    if (img)
        return img;
    if ([self hasCustomArt:kind])
        img = [UIImage imageWithContentsOfFile:[self artPath:kind]];
    if (!img && kind == RLArtIcon)
        img = RLDefaultIcon(self.name, self.name);
    if (!img && kind == RLArtBanner)
        img = RLDefaultBanner(self.name);
    if (img)
        self.artCache[@(kind)] = img;
    return img;
}

- (BOOL)setArt:(UIImage *)image kind:(RLArtKind)kind
{
    [self.artCache removeObjectForKey:@(kind)];
    if (!image) {
        [[NSFileManager defaultManager] removeItemAtPath:[self artPath:kind] error:nil];
        return YES;
    }
    UIImage *prepared = RLPrepareImage(image, kind);
    NSData *png       = prepared ? UIImagePNGRepresentation(prepared) : nil;
    return png && [png writeToFile:[self artPath:kind] atomically:YES];
}

- (NSString *)deleteWarning
{
    if (self.isRoot)
        return [NSString stringWithFormat:@"This deletes the game data (%@) at the top of the RSDKv3 folder, so this game leaves the library.\n\n"
                                          @"Its saves, settings.ini and mods folder at the top level are kept. This can't be undone.",
                                          self.dataName.length ? self.dataName : @"Data.rsdk"];
    return [NSString stringWithFormat:@"This deletes the whole folder Games/%@ from your iPhone: its Data.rsdk (game data), saves, mods, "
                                      @"settings and custom art (icon, banner, logo).\n\nThis can't be undone. Copy anything you want to keep "
                                      @"out of the folder with the Files app first.",
                                      self.folderName];
}

- (BOOL)deleteFromDisk:(NSString **)error
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSError *err      = nil;
    if (self.isRoot) {
        [self refreshData];
        if (self.dataKind == RLDataNone || !self.dataName.length) {
            if (error)
                *error = @"There is no game data at the top level to delete.";
            return NO;
        }
        NSString *target = [self.dir stringByAppendingPathComponent:self.dataName];
        if (![fm removeItemAtPath:target error:&err]) {
            if (error)
                *error = err.localizedDescription ?: @"Couldn't delete the game data.";
            return NO;
        }
        [self refreshData];
        return YES;
    }

    // only ever a direct child of Documents/Games
    NSString *dir      = self.dir.stringByStandardizingPath;
    NSString *gamesDir = [[self.dir stringByDeletingLastPathComponent] stringByStandardizingPath];
    if (!self.folderName.length || [self.folderName hasPrefix:@"."] || ![gamesDir.lastPathComponent isEqualToString:RLGamesFolder]
        || ![dir.lastPathComponent isEqualToString:self.folderName]) {
        if (error)
            *error = @"This folder isn't inside Games, so it wasn't deleted.";
        return NO;
    }
    if (![fm removeItemAtPath:dir error:&err]) {
        if (error)
            *error = err.localizedDescription ?: @"Couldn't delete the game's folder.";
        return NO;
    }
    return YES;
}

@end

// Every game: Documents/Games/* folders plus the top-level Documents game when it has data
static NSArray<RLGame *> *RLScanGames(NSString *docs)
{
    NSMutableArray<RLGame *> *games = [NSMutableArray array];
    NSString *gamesDir             = [docs stringByAppendingPathComponent:RLGamesFolder];
    [[NSFileManager defaultManager] createDirectoryAtPath:gamesDir withIntermediateDirectories:YES attributes:nil error:nil];

    RLGame *root = [RLGame gameAt:docs root:YES];
    if (root.dataKind != RLDataNone)
        [games addObject:root];

    for (NSString *item in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:gamesDir error:nil]) {
        if ([item hasPrefix:@"."])
            continue;
        NSString *path = [gamesDir stringByAppendingPathComponent:item];
        if (RLIsDir(path))
            [games addObject:[RLGame gameAt:path root:NO]];
    }

    [games sortUsingComparator:^NSComparisonResult(RLGame *a, RLGame *b) {
        if (a.lastPlayed != b.lastPlayed)
            return a.lastPlayed > b.lastPlayed ? NSOrderedAscending : NSOrderedDescending;
        return [a.name localizedCaseInsensitiveCompare:b.name];
    }];
    return games;
}

// ---------------------------------------------------------------------------------------------
// card view (library cells and the preview in a game's settings)
// ---------------------------------------------------------------------------------------------

@interface RLCardView : UIView
@property (nonatomic, strong) UIImageView *bannerView;
@property (nonatomic, strong) CAGradientLayer *shade;
@property (nonatomic, strong) UIImageView *logoView;
@property (nonatomic, strong) UILabel *bigTitle;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *subLabel;
- (void)showGame:(RLGame *)game;
@end

@implementation RLCardView

- (instancetype)initWithFrame:(CGRect)frame
{
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor     = [UIColor colorWithWhite:0.12 alpha:1];
        self.layer.cornerRadius  = 14;
        self.layer.masksToBounds = YES;

        _bannerView               = [[UIImageView alloc] init];
        _bannerView.contentMode   = UIViewContentModeScaleAspectFill;
        _bannerView.clipsToBounds = YES;
        [self addSubview:_bannerView];

        _shade        = [CAGradientLayer layer];
        _shade.colors = @[ (id)[UIColor colorWithWhite:0 alpha:0].CGColor, (id)[UIColor colorWithWhite:0 alpha:0.85].CGColor ];
        _shade.locations = @[ @0.35, @1.0 ];
        [self.layer addSublayer:_shade];

        _logoView             = [[UIImageView alloc] init];
        _logoView.contentMode = UIViewContentModeScaleAspectFit;
        [self addSubview:_logoView];

        _bigTitle                           = [[UILabel alloc] init];
        _bigTitle.font                      = [UIFont systemFontOfSize:26 weight:UIFontWeightHeavy];
        _bigTitle.textColor                 = [UIColor whiteColor];
        _bigTitle.textAlignment             = NSTextAlignmentCenter;
        _bigTitle.numberOfLines             = 2;
        _bigTitle.adjustsFontSizeToFitWidth = YES;
        _bigTitle.minimumScaleFactor        = 0.5;
        _bigTitle.layer.shadowColor         = [UIColor blackColor].CGColor;
        _bigTitle.layer.shadowOpacity       = 0.6;
        _bigTitle.layer.shadowRadius        = 4;
        _bigTitle.layer.shadowOffset        = CGSizeMake(0, 2);
        [self addSubview:_bigTitle];

        _iconView                    = [[UIImageView alloc] init];
        _iconView.contentMode        = UIViewContentModeScaleAspectFill;
        _iconView.clipsToBounds      = YES;
        _iconView.layer.cornerRadius = 9;
        _iconView.layer.borderWidth  = 1;
        _iconView.layer.borderColor  = [UIColor colorWithWhite:1 alpha:0.25].CGColor;
        [self addSubview:_iconView];

        _nameLabel           = [[UILabel alloc] init];
        _nameLabel.font      = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
        _nameLabel.textColor = [UIColor whiteColor];
        [self addSubview:_nameLabel];

        _subLabel           = [[UILabel alloc] init];
        _subLabel.font      = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
        _subLabel.textColor = [UIColor colorWithWhite:1 alpha:0.7];
        [self addSubview:_subLabel];
    }
    return self;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGRect b             = self.bounds;
    self.bannerView.frame = b;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.shade.frame = b;
    [CATransaction commit];

    CGFloat pad      = 12;
    CGFloat icon     = MIN(48, b.size.height * 0.28);
    self.iconView.frame = CGRectMake(pad, b.size.height - pad - icon, icon, icon);
    CGFloat textX    = pad + icon + 10;
    CGFloat textW    = b.size.width - textX - pad;
    self.nameLabel.frame = CGRectMake(textX, CGRectGetMinY(self.iconView.frame) + 2, textW, 22);
    self.subLabel.frame  = CGRectMake(textX, CGRectGetMaxY(self.nameLabel.frame), textW, 18);

    CGFloat top    = 30; // leaves room for the ... button
    CGFloat bottom = CGRectGetMinY(self.iconView.frame) - 6;
    CGRect area    = CGRectMake(b.size.width * 0.12, top, b.size.width * 0.76, MAX(20, bottom - top));
    self.logoView.frame = area;
    self.bigTitle.frame = area;
}

- (void)showGame:(RLGame *)game
{
    self.bannerView.image = [game art:RLArtBanner];
    UIImage *logo         = [game hasCustomArt:RLArtLogo] ? [game art:RLArtLogo] : nil;
    self.logoView.image   = logo;
    self.logoView.hidden  = logo == nil;
    self.bigTitle.hidden  = logo != nil;
    self.bigTitle.text    = game.name;
    self.iconView.image   = [game art:RLArtIcon];
    self.nameLabel.text   = game.name;

    NSMutableArray *bits = [NSMutableArray array];
    if (game.dataKind == RLDataNone) {
        [bits addObject:@"No game data yet"];
    }
    else {
        std::vector<IOSMod> mods = game.mods;
        int on                   = 0;
        for (auto &m : mods)
            if (m.active)
                ++on;
        if (mods.empty())
            [bits addObject:@"No mods"];
        else
            [bits addObject:[NSString stringWithFormat:@"%d of %d mods on", on, (int)mods.size()]];
        if (game.lastPlayed > 0) {
            NSDateFormatter *f = [[NSDateFormatter alloc] init];
            f.dateStyle        = NSDateFormatterMediumStyle;
            f.timeStyle        = NSDateFormatterNoStyle;
            [bits addObject:[NSString stringWithFormat:@"Played %@", [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:game.lastPlayed]]]];
        }
    }
    self.subLabel.text = [bits componentsJoinedByString:@" · "];
    self.alpha         = game.dataKind == RLDataNone ? 0.75 : 1.0;
    [self setNeedsLayout];
}

@end

@class RLGameCell;
@protocol RLGameCellDelegate <NSObject>
- (void)gameCellWantsSettings:(RLGameCell *)cell;
@end

@interface RLGameCell : UICollectionViewCell
@property (nonatomic, strong) RLCardView *card;
@property (nonatomic, strong) UIButton *moreButton;
@property (nonatomic, weak) id<RLGameCellDelegate> delegate;
@end

@implementation RLGameCell

- (instancetype)initWithFrame:(CGRect)frame
{
    if ((self = [super initWithFrame:frame])) {
        _card = [[RLCardView alloc] initWithFrame:self.contentView.bounds];
        _card.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self.contentView addSubview:_card];

        _moreButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [_moreButton setImage:[UIImage systemImageNamed:@"ellipsis.circle.fill"] forState:UIControlStateNormal];
        _moreButton.tintColor         = [UIColor colorWithWhite:1 alpha:0.9];
        _moreButton.layer.shadowColor = [UIColor blackColor].CGColor;
        _moreButton.layer.shadowOpacity = 0.5;
        _moreButton.layer.shadowRadius  = 3;
        _moreButton.layer.shadowOffset  = CGSizeZero;
        _moreButton.accessibilityLabel  = @"Customize";
        [_moreButton addTarget:self action:@selector(moreTapped) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:_moreButton];

        self.layer.shadowColor   = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.35;
        self.layer.shadowRadius  = 8;
        self.layer.shadowOffset  = CGSizeMake(0, 4);
    }
    return self;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    self.moreButton.frame = CGRectMake(self.contentView.bounds.size.width - 44, 0, 44, 40);
    self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.bounds cornerRadius:14].CGPath;
}

- (void)moreTapped { [self.delegate gameCellWantsSettings:self]; }

- (void)setHighlighted:(BOOL)highlighted
{
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.15
                     animations:^{ self.transform = highlighted ? CGAffineTransformMakeScale(0.97, 0.97) : CGAffineTransformIdentity; }];
}

@end

// ---------------------------------------------------------------------------------------------
// mods screen (per game)
// ---------------------------------------------------------------------------------------------

@interface RLModsViewController : UITableViewController {
    std::vector<IOSMod> _mods;
}
@property (nonatomic, strong) RLGame *game;
- (instancetype)initWithGame:(RLGame *)game;
@end

@implementation RLModsViewController

- (instancetype)initWithGame:(RLGame *)game
{
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _game      = game;
        self.title = [NSString stringWithFormat:@"Mods · %@", game.name];
    }
    return self;
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    _mods = self.game.mods;
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return (NSInteger)_mods.size(); }

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    NSString *where = [self.game.relativeDir stringByAppendingString:@" > mods"];
    if (_mods.empty())
        return [NSString stringWithFormat:@"No mods for this game yet. Put each mod in its own folder in Files: %@ "
                                          @"(a folder with mod.ini inside). Mods here only affect %@.",
                                          where, self.game.name];
    BOOL scriptsMissing = NO;
    BOOL wantsScripts   = NO;
    for (auto &m : _mods)
        if (m.active && m.txtScripts)
            wantsScripts = YES;
    std::string scriptsDir = iOS_FindScriptsFolder(RLStd(self.game.dir));
    if (wantsScripts && scriptsDir.empty())
        scriptsMissing = YES;
    NSString *text = [NSString stringWithFormat:@"Mods for %@ only, from %@. Changes apply when you tap Play.", self.game.name, where];
    if (scriptsMissing)
        text = [text stringByAppendingString:@"\n\nA mod you turned on uses scripts: put the Scripts folder from the RSDKv3 Script "
                                             @"Decompilation in this game's folder (next to Data.rsdk, with Global inside), or that mod won't work."];
    else if (wantsScripts)
        text = [text stringByAppendingFormat:@"\n\nDecompiled scripts: %@", RLNS(scriptsDir)];
    std::string last = iOS_LastModRun(RLStd(self.game.modsDir));
    if (!last.empty())
        text = [text stringByAppendingFormat:@"\n\nLast start: %@. Details in mods > modlog.txt.", RLNS(last)];
    return text;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"mod"];
    if (!cell) {
        cell                = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"mod"];
        UISwitch *sw        = [[UISwitch alloc] init];
        [sw addTarget:self action:@selector(toggled:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView  = sw;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    const IOSMod &m          = _mods[(size_t)indexPath.row];
    cell.textLabel.text       = RLNS(m.name);
    cell.detailTextLabel.text = m.txtScripts ? [RLNS(m.folder) stringByAppendingString:@" · uses scripts"] : RLNS(m.folder);
    UISwitch *sw             = (UISwitch *)cell.accessoryView;
    sw.on                    = m.active;
    sw.tag                   = indexPath.row;
    return cell;
}

- (void)toggled:(UISwitch *)sw
{
    if (sw.tag < 0 || (size_t)sw.tag >= _mods.size())
        return;
    _mods[(size_t)sw.tag].active = sw.on;
    iOS_SaveModConfig(RLStd(self.game.modsDir), _mods);
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
}

@end

// ---------------------------------------------------------------------------------------------
// game settings screen: rename, art, mods, folder info, play
// ---------------------------------------------------------------------------------------------

@class RLLibraryViewController;

@interface RLLibraryViewController : UIViewController
- (instancetype)initWithDocs:(NSString *)docs;
- (void)playGame:(RLGame *)game;
- (void)reloadGames;
- (void)confirmDeleteGame:(RLGame *)game;
@end

typedef NS_ENUM(NSInteger, RLSettingsSection) {
    RLSecPreview = 0,
    RLSecName,
    RLSecArt,
    RLSecMods,
    RLSecFiles,
    RLSecPlay,
    RLSecDelete,
    RLSecCount,
};

@interface RLGameSettingsViewController
    : UITableViewController <UIImagePickerControllerDelegate, UINavigationControllerDelegate, UIDocumentPickerDelegate
#if RL_HAS_PHPICKER
                             ,
                             PHPickerViewControllerDelegate
#endif
                             >
@property (nonatomic, strong) RLGame *game;
@property (nonatomic, weak) RLLibraryViewController *library;
@property (nonatomic) RLArtKind pendingArt;
@property (nonatomic, strong) RLCardView *preview;
- (instancetype)initWithGame:(RLGame *)game library:(RLLibraryViewController *)library;
@end

@implementation RLGameSettingsViewController

- (instancetype)initWithGame:(RLGame *)game library:(RLLibraryViewController *)library
{
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _game    = game;
        _library = library;
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Play"
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(play)];
    self.preview = [[RLCardView alloc] initWithFrame:CGRectMake(0, 0, 320, 180)];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self.game refreshData];
    [self refresh];
}

- (void)refresh
{
    self.title = self.game.name;
    [self.preview showGame:self.game];
    [self.tableView reloadData];
    [self.library reloadGames];
}

- (void)play { [self.library playGame:self.game]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return RLSecCount; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    switch (section) {
        case RLSecPreview: return 1;
        case RLSecName: return 1;
        case RLSecArt: return 3;
        case RLSecMods: return 1;
        case RLSecFiles: return 3;
        case RLSecPlay: return 1;
        case RLSecDelete: return 1;
    }
    return 0;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section == RLSecPreview) {
        CGFloat w = MIN(tableView.bounds.size.width - 80, 420);
        return w * 9.0 / 16.0 + 20;
    }
    return UITableViewAutomaticDimension;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    switch (section) {
        case RLSecArt: return @"Artwork";
        case RLSecFiles: return @"Files";
        default: return nil;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    if (section == RLSecArt)
        return @"Pick images from Photos or Files. They are saved in the game's folder as icon.png, banner.png and logo.png. "
               @"Without a logo, the game's name is shown on the banner.";
    if (section == RLSecFiles) {
        NSString *saves = self.game.isRoot ? @"This game keeps its saves, settings and mods at the top of the app's folder, as before "
                                             @"the library existed."
                                           : @"Saves, settings and mods stay in this game's folder, so games never share them.";
        return [NSString stringWithFormat:@"Add or replace files with the Files app: %@.\n\n%@", self.game.relativeDir, saves];
    }
    if (section == RLSecDelete)
        return self.game.isRoot ? @"Deletes only the game data at the top level; saves, settings and mods there are kept."
                                : @"Deletes this game's whole folder: game data, saves, mods, settings and art.";
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section == RLSecPreview) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.backgroundColor  = [UIColor clearColor];
        cell.selectionStyle   = UITableViewCellSelectionStyleNone;
        CGFloat h             = [self tableView:tableView heightForRowAtIndexPath:indexPath] - 20;
        CGFloat w             = h * 16.0 / 9.0;
        self.preview.frame    = CGRectMake(0, 10, w, h);
        UIView *holder        = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, h + 20)];
        [holder addSubview:self.preview];
        holder.center = CGPointMake(cell.contentView.bounds.size.width / 2, (h + 20) / 2);
        holder.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
        [cell.contentView addSubview:holder];
        return cell;
    }

    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    switch (indexPath.section) {
        case RLSecName:
            cell.textLabel.text       = @"Name";
            cell.detailTextLabel.text = self.game.name;
            cell.accessoryType        = UITableViewCellAccessoryDisclosureIndicator;
            break;
        case RLSecArt: {
            RLArtKind kind            = (RLArtKind)indexPath.row;
            cell.textLabel.text       = RLArtTitle(kind);
            cell.detailTextLabel.text = [self.game hasCustomArt:kind] ? @"Custom" : (kind == RLArtLogo ? @"None (shows the name)" : @"Generated");
            UIImage *img              = [self.game art:kind];
            if (img) {
                UIImageView *thumb       = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, kind == RLArtIcon ? 32 : 56, 32)];
                thumb.image              = img;
                thumb.contentMode        = kind == RLArtLogo ? UIViewContentModeScaleAspectFit : UIViewContentModeScaleAspectFill;
                thumb.clipsToBounds      = YES;
                thumb.layer.cornerRadius = 6;
                cell.accessoryView       = thumb;
            }
            break;
        }
        case RLSecMods: {
            std::vector<IOSMod> mods = self.game.mods;
            int on                   = 0;
            for (auto &m : mods)
                if (m.active)
                    ++on;
            cell.textLabel.text       = @"Mods";
            cell.detailTextLabel.text = mods.empty() ? @"None installed" : [NSString stringWithFormat:@"%d of %d on", on, (int)mods.size()];
            cell.accessoryType        = UITableViewCellAccessoryDisclosureIndicator;
            break;
        }
        case RLSecFiles:
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            if (indexPath.row == 0) {
                cell.textLabel.text       = @"Folder";
                cell.detailTextLabel.text = self.game.isRoot ? @"RSDKv3 (top level)" : [@"Games/" stringByAppendingString:self.game.folderName];
            }
            else if (indexPath.row == 1) {
                cell.textLabel.text       = @"Game data";
                cell.detailTextLabel.text = self.game.dataDescription;
            }
            else {
                cell.textLabel.text       = @"Saves";
                cell.detailTextLabel.text = self.game.isRoot ? @"RSDKv3 (top level)" : [@"Games/" stringByAppendingFormat:@"%@/saves", self.game.folderName];
            }
            break;
        case RLSecPlay:
            cell.textLabel.text          = self.game.dataKind == RLDataNone ? @"Play (add game data first)" : @"Play";
            cell.textLabel.textColor     = self.view.tintColor;
            cell.textLabel.font          = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            break;
        case RLSecDelete:
            cell.textLabel.text          = self.game.isRoot ? @"Remove Game Data" : @"Delete Game";
            cell.textLabel.textColor     = [UIColor systemRedColor];
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            break;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    switch (indexPath.section) {
        case RLSecName: [self rename]; break;
        case RLSecArt: [self chooseArt:(RLArtKind)indexPath.row from:cell]; break;
        case RLSecMods: [self.navigationController pushViewController:[[RLModsViewController alloc] initWithGame:self.game] animated:YES]; break;
        case RLSecPlay: [self play]; break;
        case RLSecDelete: [self.library confirmDeleteGame:self.game]; break;
    }
}

- (void)rename
{
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Rename"
                                                               message:@"Shown in the library. Leave empty to use the folder name."
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text                   = self.game.name;
        tf.placeholder            = self.game.defaultName;
        tf.clearButtonMode        = UITextFieldViewModeWhileEditing;
        tf.autocapitalizationType = UITextAutocapitalizationTypeWords;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Save"
                                          style:UIAlertActionStyleDefault
                                        handler:^(UIAlertAction *action) {
                                            self.game.name = a.textFields.firstObject.text ?: @"";
                                            [self refresh];
                                        }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)chooseArt:(RLArtKind)kind from:(UIView *)source
{
    self.pendingArt      = kind;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:RLArtTitle(kind) message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"Choose from Photos" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self pickFromPhotos]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Choose from Files" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self pickFromFiles]; }]];
    if ([self.game hasCustomArt:kind])
        [a addAction:[UIAlertAction actionWithTitle:kind == RLArtLogo ? @"Remove logo" : @"Use generated art"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *x) {
                                                [self.game setArt:nil kind:kind];
                                                [self refresh];
                                            }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = source ?: self.view;
    a.popoverPresentationController.sourceRect = source ? source.bounds : CGRectMake(self.view.bounds.size.width / 2, 80, 1, 1);
    [self presentViewController:a animated:YES completion:nil];
}

- (void)applyPicked:(UIImage *)image
{
    if (!image) {
        [self showMessage:@"Couldn't open that image" text:@"Try another image, or a PNG or JPEG."];
        return;
    }
    if (![self.game setArt:image kind:self.pendingArt])
        [self showMessage:@"Couldn't save the image" text:@"The game's folder may be read-only or full."];
    [self refresh];
}

- (void)showMessage:(NSString *)title text:(NSString *)text
{
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:text preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)pickFromPhotos
{
#if RL_HAS_PHPICKER
    if (@available(iOS 14.0, *)) {
        PHPickerConfiguration *config = [[PHPickerConfiguration alloc] init];
        config.filter                 = [PHPickerFilter imagesFilter];
        config.selectionLimit         = 1;
        PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
        picker.delegate               = self;
        [self presentViewController:picker animated:YES completion:nil];
        return;
    }
#endif
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType               = UIImagePickerControllerSourceTypePhotoLibrary;
    picker.delegate                 = self;
    picker.modalPresentationStyle   = UIModalPresentationFormSheet;
    [self presentViewController:picker animated:YES completion:nil];
}

#if RL_HAS_PHPICKER
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results API_AVAILABLE(ios(14))
{
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *provider = results.firstObject.itemProvider;
    if (!provider)
        return;
    if (![provider canLoadObjectOfClass:[UIImage class]]) {
        [self applyPicked:nil];
        return;
    }
    __weak RLGameSettingsViewController *weakSelf = self;
    [provider loadObjectOfClass:[UIImage class]
              completionHandler:^(id<NSItemProviderReading> object, NSError *error) {
                  UIImage *img = [(NSObject *)object isKindOfClass:[UIImage class]] ? (UIImage *)object : nil;
                  dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf applyPicked:img]; });
              }];
}
#endif

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id> *)info
{
    UIImage *img = info[UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:^{ [self applyPicked:img]; }];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker { [picker dismissViewControllerAnimated:YES completion:nil]; }

- (void)pickFromFiles
{
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[ @"public.image" ]
                                                                                                    inMode:UIDocumentPickerModeImport];
    picker.delegate                        = self;
    picker.allowsMultipleSelection         = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls
{
    NSURL *url = urls.firstObject;
    if (!url)
        return;
    BOOL scoped  = [url startAccessingSecurityScopedResource];
    NSData *data = [NSData dataWithContentsOfURL:url];
    if (scoped)
        [url stopAccessingSecurityScopedResource];
    [self applyPicked:data ? [UIImage imageWithData:data] : nil];
}

@end

// ---------------------------------------------------------------------------------------------
// library screen
// ---------------------------------------------------------------------------------------------

@interface RLLibraryViewController () <UICollectionViewDataSource, UICollectionViewDelegate, RLGameCellDelegate>
@property (nonatomic, copy) NSString *docs;
@property (nonatomic, strong) NSArray<RLGame *> *games;
@property (nonatomic, strong) UICollectionView *collection;
@property (nonatomic, strong) UICollectionViewFlowLayout *layout;
@property (nonatomic, strong) UILabel *emptyLabel;
@property (nonatomic, strong) RLGame *chosen;
@end

@implementation RLLibraryViewController

- (instancetype)initWithDocs:(NSString *)docs
{
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _docs      = [docs copy];
        self.title = @"Library";
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.05 green:0.06 blue:0.09 alpha:1];

    self.layout                         = [[UICollectionViewFlowLayout alloc] init];
    self.layout.minimumInteritemSpacing = 16;
    self.layout.minimumLineSpacing      = 18;
    self.layout.sectionInset            = UIEdgeInsetsMake(12, 20, 24, 20);

    self.collection                  = [[UICollectionView alloc] initWithFrame:self.view.bounds collectionViewLayout:self.layout];
    self.collection.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.collection.backgroundColor  = [UIColor clearColor];
    self.collection.dataSource       = self;
    self.collection.delegate         = self;
    self.collection.alwaysBounceVertical = YES;
    [self.collection registerClass:[RLGameCell class] forCellWithReuseIdentifier:@"game"];
    [self.view addSubview:self.collection];

    self.emptyLabel               = [[UILabel alloc] init];
    self.emptyLabel.numberOfLines = 0;
    self.emptyLabel.textAlignment = NSTextAlignmentCenter;
    self.emptyLabel.textColor     = [UIColor colorWithWhite:1 alpha:0.75];
    self.emptyLabel.font          = [UIFont systemFontOfSize:16];
    self.emptyLabel.text = @"No games yet.\n\nIn the Files app, open On My iPhone > RSDKv3 > Games, make a folder for each game "
                           @"(like \"Sonic CD\") and copy that game's Data.rsdk into it. Or tap + to make the folder here.\n\n"
                           @"No game data comes with the app: use files from games you own.";
    self.collection.backgroundView = self.emptyLabel;

    UIBarButtonItem *add  = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(addGame)];
    UIBarButtonItem *ref  = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(reloadGames)];
    self.navigationItem.rightBarButtonItems = @[ add, ref ];
    UIBarButtonItem *help = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"questionmark.circle"]
                                                             style:UIBarButtonItemStylePlain
                                                            target:self
                                                            action:@selector(showHelp)];
    UIBarButtonItem *music = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"music.note"]
                                                              style:UIBarButtonItemStylePlain
                                                             target:self
                                                             action:@selector(openMusic)];
    self.navigationItem.leftBarButtonItems = @[ help, music ];

    // coming back from the Files app picks up new games and mods
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(reloadGames)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];
    [self reloadGames];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self reloadGames];
}

- (void)viewWillLayoutSubviews
{
    [super viewWillLayoutSubviews];
    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGFloat width     = self.view.bounds.size.width - safe.left - safe.right - self.layout.sectionInset.left - self.layout.sectionInset.right;
    if (width <= 0)
        return;
    NSInteger cols = MAX(1, (NSInteger)floor((width + self.layout.minimumInteritemSpacing) / (280 + self.layout.minimumInteritemSpacing)));
    CGFloat itemW  = floor((width - self.layout.minimumInteritemSpacing * (cols - 1)) / cols);
    CGSize size    = CGSizeMake(itemW, floor(itemW * 9.0 / 16.0));
    if (!CGSizeEqualToSize(size, self.layout.itemSize)) {
        self.layout.itemSize = size;
        [self.layout invalidateLayout];
    }
    CGRect emptyFrame    = CGRectInset(self.view.bounds, MAX(40, safe.left + 40), 40);
    self.emptyLabel.frame = emptyFrame;
}

- (void)reloadGames
{
    if (!self.isViewLoaded)
        return;
    self.games             = RLScanGames(self.docs);
    self.emptyLabel.hidden = self.games.count > 0;
    [self.collection reloadData];
}

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section { return (NSInteger)self.games.count; }

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath
{
    RLGameCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"game" forIndexPath:indexPath];
    cell.delegate    = self;
    cell.tag         = indexPath.item;
    [cell.card showGame:self.games[(NSUInteger)indexPath.item]];
    return cell;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath
{
    [self playGame:self.games[(NSUInteger)indexPath.item]];
}

// long-press a game: Play / Settings / Delete Game
- (UIContextMenuConfiguration *)collectionView:(UICollectionView *)collectionView
    contextMenuConfigurationForItemAtIndexPath:(NSIndexPath *)indexPath
                                         point:(CGPoint)point API_AVAILABLE(ios(13.0))
{
    if ((NSUInteger)indexPath.item >= self.games.count)
        return nil;
    RLGame *game                            = self.games[(NSUInteger)indexPath.item];
    __weak RLLibraryViewController *weakSelf = self;
    return [UIContextMenuConfiguration
        configurationWithIdentifier:nil
                    previewProvider:nil
                     actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
                         UIAction *play     = [UIAction actionWithTitle:@"Play"
                                                              image:[UIImage systemImageNamed:@"play.fill"]
                                                         identifier:nil
                                                            handler:^(UIAction *a) { [weakSelf playGame:game]; }];
                         UIAction *settings = [UIAction actionWithTitle:@"Settings & Mods"
                                                                  image:[UIImage systemImageNamed:@"slider.horizontal.3"]
                                                             identifier:nil
                                                                handler:^(UIAction *a) { [weakSelf openSettings:game]; }];
                         UIAction *del      = [UIAction actionWithTitle:game.isRoot ? @"Remove Game Data" : @"Delete Game"
                                                             image:[UIImage systemImageNamed:@"trash"]
                                                        identifier:nil
                                                           handler:^(UIAction *a) { [weakSelf confirmDeleteGame:game]; }];
                         del.attributes     = UIMenuElementAttributesDestructive;
                         return [UIMenu menuWithTitle:game.name children:@[ play, settings, del ]];
                     }];
}

- (void)confirmDeleteGame:(RLGame *)game
{
    if (!game)
        return;
    __weak RLLibraryViewController *weakSelf = self;
    NSString *title  = game.isRoot ? [NSString stringWithFormat:@"Remove the game data of \u201c%@\u201d?", game.name]
                                   : [NSString stringWithFormat:@"Delete \u201c%@\u201d?", game.name];
    UIAlertAction *del = [UIAlertAction actionWithTitle:game.isRoot ? @"Remove Game Data" : @"Delete Game"
                                                  style:UIAlertActionStyleDestructive
                                                handler:^(UIAlertAction *x) {
                                                    RLLibraryViewController *me = weakSelf;
                                                    if (!me)
                                                        return;
                                                    NSString *why = nil;
                                                    BOOL ok       = [game deleteFromDisk:&why];
                                                    [me.navigationController popToRootViewControllerAnimated:YES];
                                                    [me reloadGames];
                                                    if (!ok)
                                                        [me alert:@"Not deleted" text:why ?: @"Something went wrong." actions:@[]];
                                                }];
    [self alert:title
           text:game.deleteWarning
        actions:@[ [UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil], del ]];
}

- (void)gameCellWantsSettings:(RLGameCell *)cell
{
    NSIndexPath *path = [self.collection indexPathForCell:cell];
    if (!path || (NSUInteger)path.item >= self.games.count)
        return;
    [self openSettings:self.games[(NSUInteger)path.item]];
}

- (void)openMusic
{
    [self.navigationController pushViewController:LauncherMusic_NewSettingsController() animated:YES];
}

- (void)openSettings:(RLGame *)game
{
    [self.navigationController pushViewController:[[RLGameSettingsViewController alloc] initWithGame:game library:self] animated:YES];
}

- (void)alert:(NSString *)title text:(NSString *)text actions:(NSArray<UIAlertAction *> *)actions
{
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:text preferredStyle:UIAlertControllerStyleAlert];
    for (UIAlertAction *x in actions) [a addAction:x];
    if (!actions.count)
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    UIViewController *top = self.navigationController.visibleViewController ?: self;
    if (top.presentedViewController)
        top = top.presentedViewController;
    [top presentViewController:a animated:YES completion:nil];
}

- (void)playGame:(RLGame *)game
{
    [game refreshData];
    if (game.dataKind == RLDataNone) {
        [self alert:[NSString stringWithFormat:@"%@ has no game data", game.name]
               text:[NSString stringWithFormat:@"Copy Data.rsdk (or a Data folder) from your own copy of the game into:\n\n%@", game.relativeDir]
            actions:@[]];
        [self reloadGames];
        return;
    }
    if (strlen(game.dir.fileSystemRepresentation) > 150) {
        [self alert:@"Folder name too long" text:@"Give this game's folder a shorter name in the Files app, then try again." actions:@[]];
        return;
    }

    BOOL needsScripts = NO;
    for (auto &m : game.mods)
        if (m.active && m.txtScripts)
            needsScripts = YES;
    if (needsScripts && iOS_FindScriptsFolder(RLStd(game.dir)).empty()) {
        __weak RLLibraryViewController *weakSelf = self;
        [self alert:@"Scripts folder missing"
               text:[NSString stringWithFormat:@"A mod you turned on uses scripts. Put the Scripts folder from the RSDKv3 Script Decompilation in "
                                               @"%@, or that mod won't work.",
                                               game.relativeDir]
            actions:@[
                [UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil],
                [UIAlertAction actionWithTitle:@"Play anyway" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [weakSelf boot:game]; }],
            ]];
        return;
    }
    [self boot:game];
}

- (void)boot:(RLGame *)game
{
    [game markPlayed];
    self.chosen = game; // iOS_RunGameLibrary sees this and returns
}

- (void)addGame
{
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Add a game"
                                                               message:@"Makes a folder for it in Games. Then copy the game's Data.rsdk into "
                                                                       @"that folder with the Files app."
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder            = @"Game name";
        tf.autocapitalizationType = UITextAutocapitalizationTypeWords;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak RLLibraryViewController *weakSelf = self;
    [a addAction:[UIAlertAction actionWithTitle:@"Add"
                                          style:UIAlertActionStyleDefault
                                        handler:^(UIAlertAction *x) { [weakSelf createGameNamed:a.textFields.firstObject.text]; }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)createGameNamed:(NSString *)rawName
{
    NSString *name = [rawName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|"];
    name           = [[name componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@" "];
    name           = [name stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" ."]];
    if (name.length > 48)
        name = [name substringToIndex:48];
    if (!name.length)
        return;

    NSString *gamesDir = [self.docs stringByAppendingPathComponent:RLGamesFolder];
    NSString *folder   = name;
    for (int i = 2; [[NSFileManager defaultManager] fileExistsAtPath:[gamesDir stringByAppendingPathComponent:folder]]; ++i)
        folder = [NSString stringWithFormat:@"%@ %d", name, i];
    NSString *dir = [gamesDir stringByAppendingPathComponent:folder];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:[dir stringByAppendingPathComponent:@"mods"] withIntermediateDirectories:YES attributes:nil error:nil];
    [fm createDirectoryAtPath:[dir stringByAppendingPathComponent:@"saves"] withIntermediateDirectories:YES attributes:nil error:nil];
    RLGame *game = [RLGame gameAt:dir root:NO];
    game.name    = name;
    [self reloadGames];
    [self alert:@"Folder ready"
           text:[NSString stringWithFormat:@"Now copy the game's Data.rsdk into:\n\n%@\n\nThen come back here; the library updates by itself.", game.relativeDir]
        actions:@[]];
}

- (void)showHelp
{
    [self alert:@"How the library works"
           text:@"Each game is a folder in Files > On My iPhone > RSDKv3 > Games with its own Data.rsdk (or Data folder).\n\n"
                @"Tap a game to play it. Tap ••• to rename it, change its icon, banner and logo, or turn its mods on and off. "
                @"Each game keeps its own saves (saves folder), settings and mods (mods folder).\n\n"
                @"To switch games, close the app from the app switcher and open it again; the library shows at every start.\n\n"
                @"A Data.rsdk at the top of the RSDKv3 folder still works and shows up as its own game.\n\n"
                @"Music button (♪): loop your own track in the library. Choose Music, turn it on or off, set the volume or remove it. "
                @"It plays the audio file in RSDKv3 > Launcher (.ogg, .mp3, .m4a or .wav) and stops when a game starts. No music comes with the app."
        actions:@[]];
}

@end

// ---------------------------------------------------------------------------------------------

@interface RLNavigationController : UINavigationController
@end

@implementation RLNavigationController
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }
- (BOOL)prefersStatusBarHidden { return YES; }
- (BOOL)prefersHomeIndicatorAutoHidden { return YES; }
@end

bool iOS_RunGameLibrary(const std::string &docs, IOSGameChoice *choice)
{
    if (!choice)
        return false;

    @autoreleasepool {
        RLLibraryViewController *library = [[RLLibraryViewController alloc] initWithDocs:RLNS(docs)];
        RLNavigationController *nav      = [[RLNavigationController alloc] initWithRootViewController:library];
        nav.navigationBar.prefersLargeTitles = YES;
        nav.navigationBar.barStyle           = UIBarStyleBlack;

        UIWindow *window                  = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
        window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        window.rootViewController         = nav;
        window.windowLevel                = UIWindowLevelNormal + 1;
        [window makeKeyAndVisible];
        LauncherMusic_Start(RLNS(docs)); // optional music from Documents/Launcher, none bundled

        // Block SDL_main until a game is picked, letting UIKit run (SDL's UIKit message boxes do the same)
        while (!library.chosen) {
            @autoreleasepool {
                [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
            }
        }

        LauncherMusic_Stop(); // release the music player before the engine opens SDL audio

        RLGame *game       = library.chosen;
        choice->root       = RLStd(game.dir);
        choice->saves      = RLStd(game.savesDir);
        choice->name       = RLStd(game.name);
        choice->legacyRoot = game.isRoot;

        if (nav.presentedViewController)
            [nav dismissViewControllerAnimated:NO completion:nil];
        window.hidden             = YES;
        window.rootViewController = nil;
    }
    return true;
}

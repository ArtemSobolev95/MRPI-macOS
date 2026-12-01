//
//  MRPIController.m — MRPI plugin for IsiX DICOM Viewer and Horos
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
//  Compiled with ARC.
//

#import "MRPIController.h"
#import "MRPICore.h"
#import "ViewerController.h"
#if __has_include("ViewerController+ROI.h")      // IsiX keeps the ROI methods in a category
#import "ViewerController+ROI.h"
#endif
#import "DCMPix.h"
#import "DCMView.h"
#import "ROI.h"
#import "MyPoint.h"
#import "Notifications.h"

#pragma mark - Names

// What the user is asked to draw next.
static NSString *const MRKindBorder = @"border";
static NSString *const MRKindMCP = @"MCP";
static NSString *const MRKindSCP = @"SCP";
static NSString *const MRKindACPC = @"AC-PC";
static NSString *const MRKindV3 = @"3V";
static NSString *const MRKindFH = @"FH";

// The plugin's ROIs, by name. Lines drawn by the user are renamed to these when finished.
static NSString *const MRNameUpper = @"MRPI pons–midbrain";
static NSString *const MRNameLower = @"MRPI pons–medulla";
static NSString *const MRNameTop = @"MRPI midbrain top";
static NSString *const MRNamePons = @"MRPI Pons";
static NSString *const MRNameMidbrain = @"MRPI Midbrain";
static NSString *const MRNameFloor = @"MRPI 4V floor";
static NSString *const MRNameACPC = @"MRPI AC-PC";
static NSString *const MRNameMCPPrefix = @"MRPI MCP";      // + " R" / " L"
static NSString *const MRNameSCPPrefix = @"MRPI SCP";
static NSString *const MRNameV3 = @"MRPI 3V";
static NSString *const MRNameFH = @"MRPI FH";

static NSString *const MRKeySnap = @"MRPISnapLines";
static NSString *const MRKeyMidline = @"MRPIMidlineMode";        // 0 automatic, 1 current image
static NSString *const MRKeyLanguage = @"MRPIReportLanguage";    // 0 Russian, 1 English
static NSString *const MRKeyCutMRPI = @"MRPICutoff";
static NSString *const MRKeyCutMRPI2 = @"MRPI2Cutoff";

// Sagittal stack: 61 images 1 mm apart, the middle one on the midsagittal plane.
static const long MRSagCount = 61, MRSagMiddle = 30;
// Oblique coronal stack for the SCP: from 6 mm in front of the floor of the fourth ventricle to 24 mm behind it.
static const long MRSCPCount = 31, MRSCPZero = 6;
// Axial stack: from 10 mm below to 45 mm above the AC–PC plane.
static const long MRAxCount = 56, MRAxZero = 10;

static RGBColor MRColor(int r, int g, int b) { RGBColor c = {(unsigned short)(r * 257), (unsigned short)(g * 257), (unsigned short)(b * 257)}; return c; }

#pragma mark - Geometry of viewer images

static MRPlane MRPlaneOfPix(DCMPix *pix)
{
    MRPlane p;
    double o[9] = {1, 0, 0, 0, 1, 0, 0, 0, 1};
    [pix orientationDouble:o];
    p.origin = MRV([pix originX], [pix originY], [pix originZ]);
    p.row = MRV(o[0], o[1], o[2]);
    p.col = MRV(o[3], o[4], o[5]);
    p.sx = [pix pixelSpacingX] > 0 ? [pix pixelSpacingX] : 1.0;
    p.sy = [pix pixelSpacingY] > 0 ? [pix pixelSpacingY] : 1.0;
    p.w = [pix pwidth];
    p.h = [pix pheight];
    return p;
}

static MRImage MRImageOfPix(DCMPix *pix)
{
    MRImage im = {[pix fImage], [pix pwidth], [pix pheight],
                  [pix pixelSpacingX] > 0 ? [pix pixelSpacingX] : 1.0, [pix pixelSpacingY] > 0 ? [pix pixelSpacingY] : 1.0};
    return im;
}

static MRPt MRPtOf(MyPoint *p) { NSPoint q = [p point]; MRPt r = {q.x, q.y}; return r; }

// Removes ROIs from a slice's list without freeing them during the removal (IsiX frees an ROI as
// soon as the list lets go of it, and its notification makes the viewer walk the list that is
// still being changed). They are released on the next pass of the run loop.
static void MRRemoveFromList(NSMutableArray *rois, NSIndexSet *idx)
{
    if (![idx count]) return;
    NSArray *removed = [rois objectsAtIndexes:idx];
    [rois removeObjectsAtIndexes:idx];
    dispatch_async(dispatch_get_main_queue(), ^{ (void)[removed count]; });
}

static NSString *MRFormat(double v, int decimals, BOOL comma)
{
    if (!isfinite(v)) return @"—";
    NSString *s = [NSString stringWithFormat:@"%.*f", decimals, v];
    return comma ? [s stringByReplacingOccurrencesOfString:@"." withString:@","] : s;
}

#pragma mark - Controller

@interface MRPIController ()
{
    MRVolume _volume;
    MRMidPlane _mid;
    MRMeasures _measures;
}
@property (strong) ViewerController *candidate;          // the viewer the panel was opened on
@property (strong) ViewerController *sagViewer, *scpViewer, *axViewer;
@property (strong) NSMutableData *volumeData;            // copy of the source series (float)
@property (strong) DCMPix *refPix;                       // a source image, for the new images' metadata
@property (strong) NSArray *refFiles;                    // the source's files (database objects)
@property (assign) BOOL hasSession, busy, resultsPending, regrowPending, topCustom;
@property (copy) NSString *lastBorders, *lastTop;        // the lines the outlines were grown from
@property (copy) NSString *frameOfReference, *studyUID, *patientLine;
@property (copy) NSString *armedKind;
@property (strong) ViewerController *armedViewer;
@property (strong) NSHashTable *watched;                 // ROIs being drawn, waiting to be finished
@property (strong) NSDictionary *counts;                 // number of lines of each kind/side
@property (strong) NSPanel *panel;
@property (strong) NSTextField *viewerLabel, *statusLabel, *armedLabel, *resultsField, *cutField, *cut2Field;
@property (strong) NSPopUpButton *midlinePopup, *languagePopup;
@property (strong) NSButton *startButton, *snapBox;
@end

@implementation MRPIController

+ (MRPIController *)sharedController
{
    static MRPIController *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[MRPIController alloc] init]; });
    return shared;
}

- (instancetype)init
{
    if ((self = [super init])) {
        [[NSUserDefaults standardUserDefaults] registerDefaults:@{MRKeySnap: @YES, MRKeyMidline: @0, MRKeyLanguage: @0,
                                                                 MRKeyCutMRPI: @13.55, MRKeyCutMRPI2: @2.18}];
        self.watched = [NSHashTable weakObjectsHashTable];
        _measures.pons = _measures.midbrain = _measures.mcp = _measures.scp = _measures.v3 = _measures.fh = NAN;
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(viewerClosed:) name:OsirixCloseViewerNotification object:nil];
        [nc addObserver:self selector:@selector(roiChanged:) name:OsirixROIChangeNotification object:nil];
        [nc addObserver:self selector:@selector(roiAdded:) name:OsirixAddROINotification object:nil];
        [nc addObserver:self selector:@selector(roiRemoved:) name:OsirixRemoveROINotification object:nil];
    }
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (BOOL)isOwnViewer:(ViewerController *)v
{
    return v && (v == self.sagViewer || v == self.scpViewer || v == self.axViewer);
}

#pragma mark Panel

static NSTextField *MRLabel(NSString *s)
{
    NSTextField *f = [NSTextField wrappingLabelWithString:s];
    [f setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [f setPreferredMaxLayoutWidth:392];
    return f;
}

static NSTextField *MRHeading(NSString *s)
{
    NSTextField *f = [NSTextField labelWithString:s];
    [f setFont:[NSFont boldSystemFontOfSize:[NSFont smallSystemFontSize] + 1]];
    return f;
}

static NSButton *MRButton(NSString *title, id target, SEL action)
{
    NSButton *b = [NSButton buttonWithTitle:title target:target action:action];
    [b setControlSize:NSControlSizeSmall];
    [b setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    return b;
}

static NSPopUpButton *MRPopup(NSArray *titles, NSInteger selected, id target, SEL action)
{
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [p setControlSize:NSControlSizeSmall];
    [p setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [p addItemsWithTitles:titles];
    if (selected >= 0 && selected < (NSInteger)[titles count]) [p selectItemAtIndex:selected];
    [p setTarget:target];
    [p setAction:action];
    return p;
}

static NSStackView *MRRow(NSArray *views)
{
    NSStackView *s = [NSStackView stackViewWithViews:views];
    [s setOrientation:NSUserInterfaceLayoutOrientationHorizontal];
    [s setSpacing:6];
    return s;
}

static NSTextField *MRNumberField(double value, id target, SEL action)
{
    NSTextField *f = [NSTextField textFieldWithString:[NSString stringWithFormat:@"%.2f", value]];
    [f setControlSize:NSControlSizeSmall];
    [f setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [f setTarget:target];
    [f setAction:action];
    [[f.widthAnchor constraintEqualToConstant:52] setActive:YES];
    return f;
}

- (void)buildPanel
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    self.panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 420, 640)
                                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskUtilityWindow
                                              backing:NSBackingStoreBuffered defer:NO];
    [self.panel setTitle:@"MRPI — Magnetic Resonance Parkinsonism Index"];
    [self.panel setFloatingPanel:YES];
    [self.panel setLevel:NSFloatingWindowLevel];
    [self.panel setHidesOnDeactivate:NO];
    [self.panel setReleasedWhenClosed:NO];
    [self.panel setDelegate:self];

    self.viewerLabel = MRLabel(@"");
    [self.viewerLabel setFont:[NSFont boldSystemFontOfSize:[NSFont smallSystemFontSize]]];
    self.midlinePopup = MRPopup(@[@"Midline: find automatically (symmetry)", @"Midline: the current sagittal image"],
                                [d integerForKey:MRKeyMidline], self, @selector(optionChanged:));
    self.startButton = MRButton(@"Start: Sagittal Images", self, @selector(start:));

    self.snapBox = [NSButton checkboxWithTitle:@"Snap lines to the nearest edges" target:self action:@selector(optionChanged:)];
    [self.snapBox setControlSize:NSControlSizeSmall];
    [self.snapBox setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [self.snapBox setState:[d boolForKey:MRKeySnap] ? NSControlStateValueOn : NSControlStateValueOff];

    self.armedLabel = MRLabel(@"");
    [self.armedLabel setTextColor:[NSColor systemBlueColor]];
    self.statusLabel = MRLabel(@"");
    [self.statusLabel setTextColor:[NSColor secondaryLabelColor]];

    self.resultsField = [NSTextField wrappingLabelWithString:@""];
    [self.resultsField setFont:[NSFont monospacedSystemFontOfSize:[NSFont smallSystemFontSize] weight:NSFontWeightRegular]];
    [self.resultsField setSelectable:YES];
    [self.resultsField setPreferredMaxLayoutWidth:392];

    self.cutField = MRNumberField([d doubleForKey:MRKeyCutMRPI], self, @selector(optionChanged:));
    self.cut2Field = MRNumberField([d doubleForKey:MRKeyCutMRPI2], self, @selector(optionChanged:));
    self.languagePopup = MRPopup(@[@"Русский", @"English"], [d integerForKey:MRKeyLanguage], self, @selector(optionChanged:));

    NSStackView *stack = [NSStackView stackViewWithViews:@[
        self.viewerLabel,
        MRHeading(@"1. Planes"),
        MRLabel(@"Open a 3D T1-weighted series (slices ≤ 1.5 mm), then start. The plugin opens sagittal images "
                @"aligned to the midline; the middle image is the midsagittal plane."),
        MRRow(@[self.midlinePopup, self.startButton]),
        MRHeading(@"2. Pons and midbrain (midsagittal image)"),
        MRLabel(@"Draw 2 lines across the brainstem: first between midbrain and pons (superior pontine notch to "
                @"the inferior edge of the quadrigeminal plate), then between pons and medulla (through the inferior "
                @"pontine notch). The pons and midbrain grow by themselves and follow the lines when you move them; "
                @"the dashed top of the midbrain is found automatically and can be moved too."),
        MRRow(@[MRButton(@"Draw Borders", self, @selector(armBorders:)),
                MRButton(@"Grow Again", self, @selector(growAgain:))]),
        MRHeading(@"3. Cerebellar peduncles"),
        MRLabel(@"MCP: on a parasagittal image, a line from the upper to the lower border, both sides. "
                @"SCP: on the oblique coronal images (parallel to the blue floor line), a line from the medial to the "
                @"lateral border, 3 consecutive images per side. Sides are assigned automatically."),
        MRRow(@[MRButton(@"Draw MCP", self, @selector(armMCP:)),
                MRButton(@"Draw SCP", self, @selector(armSCP:))]),
        MRHeading(@"4. MRPI 2.0 (optional)"),
        MRLabel(@"Draw the AC–PC line on the midsagittal image; axial images parallel to it open. Third ventricle: "
                @"3 lines across it at the AC–PC level (front, middle, back). Frontal horns: their largest "
                @"left-to-right width."),
        MRRow(@[MRButton(@"Draw AC–PC", self, @selector(armACPC:)),
                MRButton(@"3rd Ventricle", self, @selector(armV3:)),
                MRButton(@"Frontal Horns", self, @selector(armFH:))]),
        MRRow(@[self.snapBox, MRButton(@"Stop Drawing", self, @selector(disarm:))]),
        self.armedLabel,
        self.statusLabel,
        MRHeading(@"Results"),
        self.resultsField,
        MRRow(@[MRLabel(@"Cut-offs: MRPI ≥"), self.cutField, MRLabel(@"MRPI 2.0 ≥"), self.cut2Field]),
        MRRow(@[MRLabel(@"Report:"), self.languagePopup, MRButton(@"Copy Report", self, @selector(copyReport:))])]];
    [stack setOrientation:NSUserInterfaceLayoutOrientationVertical];
    [stack setAlignment:NSLayoutAttributeLeading];
    [stack setSpacing:7];
    [stack setEdgeInsets:NSEdgeInsetsMake(12, 14, 12, 14)];
    [stack setTranslatesAutoresizingMaskIntoConstraints:NO];
    NSView *content = [self.panel contentView];
    [content addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [stack.widthAnchor constraintEqualToConstant:420]]];
    [self updateResults];
}

- (void)showForViewer:(ViewerController *)viewer
{
    if (!self.panel) [self buildPanel];
    if (viewer && ![self isOwnViewer:viewer]) self.candidate = viewer;
    [self.viewerLabel setStringValue:[NSString stringWithFormat:@"Series: %@", [[self.candidate window] title] ?: @"—"]];
    if (!self.hasSession) [self setStatus:@"Choose how to find the midline, then click “Start”."];
    if (![self.panel isVisible]) {
        NSRect vf = [[(viewer ?: self.candidate) window] frame];
        [self.panel setFrameTopLeftPoint:NSMakePoint(NSMaxX(vf) - NSWidth([self.panel frame]) - 20, NSMaxY(vf) - 40)];
    }
    [self.panel orderFront:nil];
}

- (void)setStatus:(NSString *)s
{
    [self.statusLabel setStringValue:s ?: @""];
}

- (void)optionChanged:(id)sender
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setBool:[self.snapBox state] == NSControlStateValueOn forKey:MRKeySnap];
    [d setInteger:[self.midlinePopup indexOfSelectedItem] forKey:MRKeyMidline];
    [d setInteger:[self.languagePopup indexOfSelectedItem] forKey:MRKeyLanguage];
    double c1 = [[[self.cutField stringValue] stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue];
    double c2 = [[[self.cut2Field stringValue] stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue];
    if (c1 > 0) [d setDouble:c1 forKey:MRKeyCutMRPI];
    if (c2 > 0) [d setDouble:c2 forKey:MRKeyCutMRPI2];
    [self updateResults];
}

- (void)viewerClosed:(NSNotification *)note
{
    id v = [note object];
    if (v == self.sagViewer) self.sagViewer = nil;
    if (v == self.scpViewer) self.scpViewer = nil;
    if (v == self.axViewer) self.axViewer = nil;
    if (v == self.armedViewer) [self disarm:nil];
    if (v == self.candidate) self.candidate = nil;
    if (self.hasSession) [self scheduleResults];
}

- (void)windowWillClose:(NSNotification *)note
{
    [self disarm:nil];
}

#pragma mark Step 1: volume, midline, sagittal images

// Copies the series into a float volume. nil and a reason when it is not a usable 3D series.
- (NSString *)loadVolumeFrom:(ViewerController *)v
{
    NSArray *pixList = [v pixList:[v curMovieIndex]];
    long n = (long)[pixList count];
    if (n < 20) return @"This series has fewer than 20 images: a 3D T1-weighted series is needed.";
    DCMPix *p0 = [pixList objectAtIndex:0], *pN = [pixList lastObject];
    long w = [p0 pwidth], h = [p0 pheight];
    for (DCMPix *p in pixList)
        if ([p pwidth] != w || [p pheight] != h || ![p identicalOrientationTo:p0])
            return @"The images of this series differ in size or orientation: a single 3D acquisition is needed.";
    if ([p0 isRGB]) return @"This is a colour series.";
    NSMutableData *data = [NSMutableData dataWithLength:sizeof(float) * (size_t)(w * h * n)];
    float *dst = (float *)[data mutableBytes];
    for (long k = 0; k < n; k++) {
        float *src = [[pixList objectAtIndex:k] fImage];
        if (!src) return @"The images are not loaded yet: wait until the series has loaded, then start again.";
        memcpy(dst + k * w * h, src, sizeof(float) * (size_t)(w * h));
    }
    MRPlane pl = MRPlaneOfPix(p0);
    MRVec az = MRScale(MRSub(MRV([pN originX], [pN originY], [pN originZ]), pl.origin), 1.0 / (n - 1));
    double dz = MRNorm(az);
    if (dz < 0.05) return @"The images of this series have no distinct positions.";
    if (dz > 2.0 || pl.sx > 2.0 || pl.sy > 2.0)
        return [NSString stringWithFormat:@"Voxels of %.1f × %.1f × %.1f mm are too coarse: a 3D T1 with about 1 mm voxels is needed.", pl.sx, pl.sy, dz];
    if (!MRVolumeInit(&_volume, dst, w, h, n, pl.origin, MRScale(pl.row, pl.sx), MRScale(pl.col, pl.sy), az))
        return @"The geometry of this series could not be read.";
    self.volumeData = data;
    self.refPix = [pixList objectAtIndex:(NSUInteger)n / 2];
    self.refFiles = [[v fileList:[v curMovieIndex]] copy];
    self.frameOfReference = [p0 frameofReferenceUID];
    self.studyUID = nil;
    @try {
        NSArray *files = [v fileList:[v curMovieIndex]];
        if ([files count]) {
            id uid = [[files objectAtIndex:0] valueForKeyPath:@"series.study.studyInstanceUID"];
            if ([uid isKindOfClass:[NSString class]]) self.studyUID = uid;
            id name = [[files objectAtIndex:0] valueForKeyPath:@"series.study.name"];
            self.patientLine = [name isKindOfClass:[NSString class]] ? name : nil;
        }
    } @catch (NSException *e) {}
    return nil;
}

- (void)start:(id)sender
{
    ViewerController *v = self.candidate ?: [ViewerController frontMostDisplayed2DViewer];
    if (!v || [self isOwnViewer:v]) { [self setStatus:@"Open the 3D T1-weighted series and choose Plugins › MRPI from its window."]; NSBeep(); return; }
    if (self.busy) return;
    [self disarm:nil];
    NSString *error = [self loadVolumeFrom:v];
    if (error) { [self setStatus:error]; NSBeep(); return; }
    // A new session: close the images of the previous one.
    for (ViewerController *old in @[self.sagViewer ?: [NSNull null], self.scpViewer ?: [NSNull null], self.axViewer ?: [NSNull null]])
        if ([old isKindOfClass:[ViewerController class]]) [[old window] performClose:nil];
    self.sagViewer = self.scpViewer = self.axViewer = nil;
    self.hasSession = NO;
    _measures.pons = _measures.midbrain = _measures.mcp = _measures.scp = _measures.v3 = _measures.fh = NAN;
    [self updateResults];

    if ([self.midlinePopup indexOfSelectedItem] == 1) {
        // The plane of the current image, if it is sagittal.
        DCMPix *pix = [[v pixList:[v curMovieIndex]] objectAtIndex:(NSUInteger)MAX(0, [[v imageView] curImage])];
        MRPlane pl = MRPlaneOfPix(pix);
        MRVec n = MRPlaneNormal(&pl);
        if (fabs(n.x) < 0.8) { [self setStatus:@"The current image is not sagittal: choose “find automatically”, or show the midsagittal image of a sagittal series."]; NSBeep(); return; }
        if (n.x < 0) n = MRScale(n, -1);
        _mid.n = n;
        _mid.d = MRDot(n, pl.origin);
        _mid.score = NAN;
        [self openSagittal];
        return;
    }
    self.busy = YES;
    [self.startButton setEnabled:NO];
    [self setStatus:@"Finding the midsagittal plane…"];
    NSMutableData *keep = self.volumeData;
    MRVolume vol = _volume;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        MRMidPlane mp;
        MRVec c = MRVolumeCentroid(&vol);
        int ok = MRFindMidsagittal(&vol, c, &mp);
        dispatch_async(dispatch_get_main_queue(), ^{
            (void)[keep length];
            self.busy = NO;
            [self.startButton setEnabled:YES];
            if (!ok) { [self setStatus:@"The midline could not be found. Choose “the current sagittal image” and show the midsagittal image."]; NSBeep(); return; }
            self->_mid = mp;
            [self openSagittal];
        });
    });
}

// Opens `count` images of `plane`, each `step` further along, as a new series (a viewer of
// generated images, not saved in the database). nil on failure.
- (ViewerController *)openStack:(MRPlane)plane step:(MRVec)step count:(long)count show:(long)index title:(NSString *)title
{
    long size = plane.w * plane.h;
    float *vol = (float *)malloc(sizeof(float) * (size_t)(size * count));
    if (!vol) return nil;
    for (long k = 0; k < count; k++) {
        MRPlane pk = plane;
        pk.origin = MRAdd(plane.origin, MRScale(step, (double)k));
        MRResample(&_volume, &pk, vol + k * size);
    }
    DCMPix *ref = self.refPix;
    NSArray *srcFiles = self.refFiles;
    if (!ref || ![srcFiles count]) { free(vol); return nil; }
    MRVec normal = MRPlaneNormal(&plane);
    double interval = MRNorm(step);
    NSMutableArray *pixList = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
    NSMutableArray *fileList = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
    for (long k = 0; k < count; k++) {
        MRVec o = MRAdd(plane.origin, MRScale(step, (double)k));
        DCMPix *p = [[DCMPix alloc] initWithData:vol + k * size :32 :plane.w :plane.h :(float)plane.sx :(float)plane.sy
                                                :(float)o.x :(float)o.y :(float)o.z :YES];
        double origin[3] = {o.x, o.y, o.z};
        [p setOriginDouble:origin];
        double orient[9] = {plane.row.x, plane.row.y, plane.row.z, plane.col.x, plane.col.y, plane.col.z, normal.x, normal.y, normal.z};
        [p setOrientationDouble:orient];
        [p setPixelSpacingX:plane.sx];
        [p setPixelSpacingY:plane.sy];
        [p setSliceThickness:interval];
        [p setSliceInterval:interval];
        [p setSliceLocation:MRDot(o, normal)];
        [p setID:k];
        [p setTot:count];
        [p setFrameofReferenceUID:[ref frameofReferenceUID]];
        [p setImageObjectID:[ref imageObjectID]];
        if ([ref annotationsDictionary]) [p setAnnotationsDictionary:[[ref annotationsDictionary] mutableCopy]];
        [p setSavedWL:[ref wl]];
        [p setSavedWW:[ref ww]];
        [pixList addObject:p];
        [fileList addObject:[srcFiles objectAtIndex:MIN((NSUInteger)k, [srcFiles count] - 1)]];
    }
    NSData *data = [[NSData alloc] initWithBytesNoCopy:vol length:sizeof(float) * (size_t)(size * count) freeWhenDone:YES];
    ViewerController *v = [ViewerController newWindow:pixList :fileList :data];
    if (v && index >= 0 && index < count) [v setImageIndex:index];
    if (v && title) [[v window] setTitle:title];   // the viewer may replace it with the series name later
    return v;
}

- (void)openSagittal
{
    MRVec row, col;
    MRSagittalAxes(_mid.n, &row, &col);
    // Centre: the head's centre projected on the midline, moved 25 mm down towards the brainstem.
    MRVec c = MRVolumeCentroid(&_volume);
    c = MRSub(c, MRScale(_mid.n, MRDot(_mid.n, c) - _mid.d));
    c = MRAdd(c, MRScale(col, 25.0));
    double sp = MIN(MIN(MRNorm(_volume.ax), MRNorm(_volume.ay)), MRNorm(_volume.az));
    sp = MAX(0.5, MIN(1.0, sp));
    MRPlane plane = MRPlaneCentred(c, row, col, 200.0, sp);
    plane.origin = MRSub(plane.origin, MRScale(_mid.n, (double)MRSagMiddle));
    ViewerController *v = [self openStack:plane step:_mid.n count:MRSagCount show:MRSagMiddle title:@"MRPI — sagittal (midline)"];
    if (!v) { [self setStatus:@"IsiX did not open the sagittal images."]; NSBeep(); return; }
    self.sagViewer = v;
    self.hasSession = YES;
    NSString *how = isfinite(_mid.score) ? [NSString stringWithFormat:@"Midline found (symmetry %.2f).", _mid.score] : @"Midline: the image you showed.";
    [self setStatus:[NSString stringWithFormat:@"%@ A new series of %ld sagittal images 1 mm apart has opened on its middle image, "
                     @"the midsagittal plane. If a neighbouring image shows the aqueduct better, scroll to it; then draw the two borders.",
                     how, MRSagCount]];
    [self armBorders:nil];
}

#pragma mark Drawing: arming and finishing ROIs

- (void)arm:(NSString *)kind viewer:(ViewerController *)v message:(NSString *)message
{
    self.armedKind = kind;
    self.armedViewer = v;
    [v setROIToolTag:tMesure];
    [[v window] makeKeyAndOrderFront:nil];
    [self.armedLabel setStringValue:message ?: @""];
}

- (void)disarm:(id)sender
{
    self.armedKind = nil;
    self.armedViewer = nil;
    [self.armedLabel setStringValue:@""];
}

- (BOOL)needSession
{
    if (self.hasSession && self.sagViewer) return YES;
    [self setStatus:@"Start first (step 1): the sagittal images are needed."];
    NSBeep();
    return NO;
}

- (void)armBorders:(id)sender
{
    if (![self needSession]) return;
    // New borders replace the old ones.
    [self removeROIsNamed:@[MRNameUpper, MRNameLower, MRNameTop, MRNamePons, MRNameMidbrain, MRNameFloor] fromViewer:self.sagViewer];
    self.topCustom = NO;
    self.lastBorders = self.lastTop = nil;
    [self.sagViewer needsDisplayUpdate];
    [self scheduleResults];
    [self arm:MRKindBorder viewer:self.sagViewer
      message:@"Drawing: line 1 between midbrain and pons, then line 2 between pons and medulla, across the brainstem."];
}

- (void)armMCP:(id)sender
{
    if (![self needSession]) return;
    long cur = [[self.sagViewer imageView] curImage];
    if (labs(cur - MRSagMiddle) < 8) [self.sagViewer setImageIndex:MRSagMiddle - 16];
    [self arm:MRKindMCP viewer:self.sagViewer
      message:@"Drawing: MCP lines on parasagittal images, from the upper to the lower border; scroll to the other side for the second."];
}

- (void)armSCP:(id)sender
{
    if (![self needSession]) return;
    if (!self.scpViewer) {
        ROI *floor = nil; DCMPix *pix = nil;
        [self findROINamed:MRNameFloor inViewer:self.sagViewer roi:&floor pix:&pix list:NULL];
        if (!floor || [[floor points] count] < 2) {
            [self setStatus:@"No floor line of the fourth ventricle: outline the pons first (step 2), or draw a line along the floor and name it “MRPI 4V floor”."];
            NSBeep(); return;
        }
        MRPlane pl = MRPlaneOfPix(pix);
        MRVec a = MRPlaneTo3D(&pl, MRPtOf([[floor points] objectAtIndex:0]));
        MRVec b = MRPlaneTo3D(&pl, MRPtOf([[floor points] lastObject]));
        MRVec f = MRSub(b, a);
        f = MRUnit(MRSub(f, MRScale(_mid.n, MRDot(f, _mid.n))));
        if (MRNorm(f) < 0.5) { [self setStatus:@"The floor line is too short."]; NSBeep(); return; }
        if (f.z > 0) f = MRScale(f, -1);                       // downwards on screen
        MRVec normal = MRUnit(MRCross(_mid.n, f));             // posterior
        if (normal.y < 0) normal = MRScale(normal, -1);
        MRVec c = MRScale(MRAdd(a, b), 0.5);
        c = MRSub(c, MRScale(_mid.n, MRDot(_mid.n, c) - _mid.d));
        MRPlane plane = MRPlaneCentred(c, _mid.n, f, 90.0, 0.4);
        plane.origin = MRSub(plane.origin, MRScale(normal, (double)MRSCPZero));
        ViewerController *v = [self openStack:plane step:normal count:MRSCPCount show:MRSCPZero + 6 title:@"MRPI — oblique coronal (SCP)"];
        if (!v) { [self setStatus:@"IsiX did not open the oblique coronal images."]; NSBeep(); return; }
        self.scpViewer = v;
        [self setStatus:@"Oblique coronal images parallel to the floor of the fourth ventricle, 1 mm apart, from 6 mm in front of "
                         @"the floor to 24 mm behind it; the viewer opens 6 mm behind the floor. Scroll to the first image, going "
                         @"backwards, where the inferior colliculi and the SCPs separate, and measure there and on the next 2 images."];
    }
    [self arm:MRKindSCP viewer:self.scpViewer
      message:@"Drawing: SCP lines, medial to lateral border at the middle of each peduncle, on 3 consecutive images per side."];
}

- (void)armACPC:(id)sender
{
    if (![self needSession]) return;
    long cur = [[self.sagViewer imageView] curImage];
    if (labs(cur - MRSagMiddle) > 3) [self.sagViewer setImageIndex:MRSagMiddle];
    [self arm:MRKindACPC viewer:self.sagViewer
      message:@"Drawing: one line from the anterior to the posterior commissure on the midsagittal image."];
}

- (BOOL)ensureAxial
{
    if (self.axViewer) return YES;
    ROI *line = nil; DCMPix *pix = nil;
    [self findROINamed:MRNameACPC inViewer:self.sagViewer roi:&line pix:&pix list:NULL];
    if (!line || [[line points] count] < 2) {
        [self setStatus:@"Draw the AC–PC line first (“Draw AC–PC”)."];
        NSBeep(); return NO;
    }
    MRPlane pl = MRPlaneOfPix(pix);
    MRVec a = MRPlaneTo3D(&pl, MRPtOf([[line points] objectAtIndex:0]));
    MRVec b = MRPlaneTo3D(&pl, MRPtOf([[line points] lastObject]));
    MRVec post = MRSub(b, a);
    post = MRUnit(MRSub(post, MRScale(_mid.n, MRDot(post, _mid.n))));
    if (post.y < 0) post = MRScale(post, -1);
    MRVec up = MRUnit(MRCross(_mid.n, post));
    if (up.z < 0) up = MRScale(up, -1);
    MRVec c = MRScale(MRAdd(a, b), 0.5);
    c = MRSub(c, MRScale(_mid.n, MRDot(_mid.n, c) - _mid.d));
    double sp = MIN(MRNorm(_volume.ax), MRNorm(_volume.ay));
    sp = MAX(0.5, MIN(0.8, sp));
    MRPlane plane = MRPlaneCentred(c, _mid.n, post, 170.0, sp);
    plane.origin = MRSub(plane.origin, MRScale(up, (double)MRAxZero));
    ViewerController *v = [self openStack:plane step:up count:MRAxCount show:MRAxZero title:@"MRPI — axial (AC–PC)"];
    if (!v) { [self setStatus:@"IsiX did not open the axial images."]; NSBeep(); return NO; }
    self.axViewer = v;
    [self setStatus:@"Axial images parallel to the AC–PC line, 1 mm apart, from 10 mm below to 45 mm above it; the viewer opens "
                     @"at the AC–PC level (for the third ventricle). The frontal horns are measured higher up."];
    return YES;
}

- (void)armV3:(id)sender
{
    if (![self needSession] || ![self ensureAxial]) return;
    [self.axViewer setImageIndex:MRAxZero];
    [self arm:MRKindV3 viewer:self.axViewer
      message:@"Drawing: third ventricle, 3 left-to-right lines (front, middle, back) at the AC–PC level."];
}

- (void)armFH:(id)sender
{
    if (![self needSession] || ![self ensureAxial]) return;
    long cur = [[self.axViewer imageView] curImage];
    if (cur <= MRAxZero + 3) [self.axViewer setImageIndex:MRAxZero + 18];
    [self arm:MRKindFH viewer:self.axViewer
      message:@"Drawing: frontal horns, one line at their largest left-to-right width (lateral wall to lateral wall)."];
}

// A ROI of this viewer with this name: the one on the current image, else the first found.
- (void)findROINamed:(NSString *)name inViewer:(ViewerController *)v roi:(ROI **)roiOut pix:(DCMPix **)pixOut list:(NSMutableArray **)listOut
{
    if (roiOut) *roiOut = nil;
    if (!v) return;
    NSArray *perSlice = [v roiList:0], *pixList = [v pixList:0];
    long cur = [[v imageView] curImage];
    NSMutableArray *order = [NSMutableArray array];
    if (cur >= 0 && cur < (long)[perSlice count]) [order addObject:@(cur)];
    for (NSUInteger s = 0; s < [perSlice count]; s++) if ((long)s != cur) [order addObject:@(s)];
    for (NSNumber *sn in order) {
        NSUInteger s = [sn unsignedIntegerValue];
        if (s >= [pixList count]) continue;
        for (ROI *r in [perSlice objectAtIndex:s])
            if ([[r name] isEqualToString:name]) {
                if (roiOut) *roiOut = r;
                if (pixOut) *pixOut = [pixList objectAtIndex:s];
                if (listOut) *listOut = [perSlice objectAtIndex:s];
                return;
            }
    }
}

- (void)removeROIsNamed:(NSArray *)names fromViewer:(ViewerController *)v
{
    for (NSMutableArray *rois in [v roiList:0]) {
        NSIndexSet *idx = [rois indexesOfObjectsPassingTest:^BOOL(ROI *r, NSUInteger i, BOOL *stop) {
            return [names containsObject:[r name] ?: @""];
        }];
        MRRemoveFromList(rois, idx);
    }
}

- (BOOL)viewer:(ViewerController *)v holdsROI:(ROI *)roi pix:(DCMPix **)pixOut
{
    if (!v) return NO;
    NSArray *perSlice = [v roiList:0], *pixList = [v pixList:0];
    for (NSUInteger s = 0; s < [perSlice count]; s++)
        if ([[perSlice objectAtIndex:s] indexOfObjectIdenticalTo:roi] != NSNotFound) {
            if (pixOut) *pixOut = s < [pixList count] ? [pixList objectAtIndex:s] : nil;
            return YES;
        }
    return NO;
}

- (void)roiAdded:(NSNotification *)note
{
    ROI *roi = [[note userInfo] objectForKey:@"ROI"];
    if (![roi isKindOfClass:[ROI class]]) roi = [note object];
    [self considerROI:roi];
}

- (void)roiChanged:(NSNotification *)note
{
    ROI *roi = [note object];
    if (![roi isKindOfClass:[ROI class]]) return;
    [self considerROI:roi];
    if (!self.hasSession) return;
    NSString *name = [roi name];
    if ([name isEqualToString:MRNameUpper] || [name isEqualToString:MRNameLower] || [name isEqualToString:MRNameTop]) [self scheduleRegrow];
    if ([name hasPrefix:@"MRPI"]) [self scheduleResults];
}

- (void)roiRemoved:(NSNotification *)note
{
    if (self.hasSession) [self scheduleResults];
}

// A ROI the user has started to draw while a kind is armed: watch it until it is finished.
// Nothing is changed inside the notification (the viewer may be walking its ROI list).
- (void)considerROI:(ROI *)roi
{
    if (!self.armedKind || ![roi isKindOfClass:[ROI class]] || [[roi name] hasPrefix:@"MRPI"]) return;
    ViewerController *v = self.armedViewer;
    if (!v || ([roi curView] && [roi curView] != [v imageView])) return;
    if ((long)[roi type] != tMesure || [self.watched containsObject:roi]) return;
    [self.watched addObject:roi];
    [self poll:roi kind:self.armedKind viewer:v tries:0];
}

- (void)poll:(ROI *)roi kind:(NSString *)kind viewer:(ViewerController *)v tries:(int)tries
{
    __weak ROI *weakROI = roi;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        ROI *r = weakROI;
        if (!r || ![self.watched containsObject:r]) return;
        DCMPix *pix = nil;
        if (![self viewer:v holdsROI:r pix:&pix] || !pix) { [self.watched removeObject:r]; return; }
        BOOL drawing = [r ROImode] == ROI_drawing || [NSEvent pressedMouseButtons] != 0;
        BOOL ready = NO;
        if (!drawing) ready = [[r points] count] >= 2 && [r MesureLength:NULL] * 10.0 >= 0.5;
        if (ready) {
            [self.watched removeObject:r];
            if ([kind isEqualToString:MRKindBorder]) [self adoptBorder:r pix:pix];
            else [self finishLine:r kind:kind pix:pix viewer:v];
        } else if (tries < 3000) {
            [self poll:r kind:kind viewer:v tries:tries + 1];
        } else {
            [self.watched removeObject:r];
        }
    });
}

#pragma mark Step 2: pons and midbrain

// The first border drawn is the pons–midbrain line, the second the pons–medulla line (swapped if
// they were drawn the other way round).
- (void)adoptBorder:(ROI *)line pix:(DCMPix *)pix
{
    ViewerController *v = self.sagViewer;
    ROI *upper = nil; DCMPix *upPix = nil;
    [self findROINamed:MRNameUpper inViewer:v roi:&upper pix:&upPix list:NULL];
    [line setColor:MRColor(255, 255, 0)];
    if (!upper || upPix != pix) {
        [self removeROIsNamed:@[MRNameUpper, MRNameLower] fromViewer:v];
        [line setName:MRNameUpper];
        [v needsDisplayUpdate];
        [self.armedLabel setStringValue:@"Drawing: now line 2, between pons and medulla (through the inferior pontine notch)."];
        return;
    }
    [self removeROIsNamed:@[MRNameLower] fromViewer:v];
    MRPlane pl = MRPlaneOfPix(pix);
    double zu = MRPlaneTo3D(&pl, [self midOf:upper]).z, zl = MRPlaneTo3D(&pl, [self midOf:line]).z;
    if (zl > zu) { [upper setName:MRNameLower]; [line setName:MRNameUpper]; }   // drawn bottom first
    else [line setName:MRNameLower];
    [self disarm:nil];
    [self growFromBorders:YES];
}

- (MRPt)midOf:(ROI *)line
{
    MRPt a = MRPtOf([[line points] objectAtIndex:0]), b = MRPtOf([[line points] lastObject]);
    MRPt m = {(a.x + b.x) / 2, (a.y + b.y) / 2};
    return m;
}

static NSString *MRKeyOfLine(ROI *line)
{
    if (!line || [[line points] count] < 2) return @"-";
    NSPoint a = [[[line points] objectAtIndex:0] point], b = [[[line points] lastObject] point];
    return [NSString stringWithFormat:@"%.2f,%.2f,%.2f,%.2f", a.x, a.y, b.x, b.y];
}

- (void)growAgain:(id)sender
{
    if (![self needSession]) return;
    self.lastBorders = nil;
    [self growFromBorders:YES];
}

// A border or the top line moved: grow again once the mouse is released.
- (void)scheduleRegrow
{
    if (self.regrowPending) return;
    self.regrowPending = YES;
    [self waitForMouseUpThenRegrow];
}

- (void)waitForMouseUpThenRegrow
{
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if ([NSEvent pressedMouseButtons] != 0) { [self waitForMouseUpThenRegrow]; return; }
        self.regrowPending = NO;
        [self growFromBorders:NO];
    });
}

- (ROI *)newROI:(long)type pix:(DCMPix *)pix viewer:(ViewerController *)v name:(NSString *)name color:(RGBColor)color
{
    ROI *roi = [[ROI alloc] initWithType:(ToolMode)type :[pix pixelSpacingX] :[pix pixelSpacingY] :NSMakePoint([pix originX], [pix originY])];
    [roi setPix:pix];
    [roi setCurView:[v imageView]];
    [roi setName:name];
    [roi setColor:color];
    return roi;
}

static NSMutableArray *MRPointsArray(const MRPt *p, int n)
{
    NSMutableArray *a = [NSMutableArray arrayWithCapacity:(NSUInteger)n];
    for (int i = 0; i < n; i++) [a addObject:[MyPoint point:NSMakePoint(p[i].x, p[i].y)]];
    return a;
}

// Grows the pons and the midbrain from the two borders (and the top line, if the user moved it).
// force: even if no line changed since the last time.
- (void)growFromBorders:(BOOL)force
{
    ViewerController *v = self.sagViewer;
    if (!v) return;
    ROI *upper = nil, *lower = nil, *top = nil;
    DCMPix *pix = nil, *lowPix = nil, *topPix = nil;
    NSMutableArray *list = nil;
    [self findROINamed:MRNameUpper inViewer:v roi:&upper pix:&pix list:&list];
    [self findROINamed:MRNameLower inViewer:v roi:&lower pix:&lowPix list:NULL];
    [self findROINamed:MRNameTop inViewer:v roi:&top pix:&topPix list:NULL];
    if (!upper || !lower || [[upper points] count] < 2 || [[lower points] count] < 2) return;
    if (lowPix != pix) { [self setStatus:@"Both borders must be on the same (midsagittal) image: draw them again."]; NSBeep(); return; }
    if (!pix || ![pix fImage]) return;

    NSString *borders = [MRKeyOfLine(upper) stringByAppendingFormat:@"|%@", MRKeyOfLine(lower)];
    NSString *topKey = MRKeyOfLine(top);
    BOOL bordersMoved = ![borders isEqualToString:self.lastBorders ?: @""];
    BOOL topMoved = top && topPix == pix && self.lastTop && ![topKey isEqualToString:self.lastTop];
    if (!force && !bordersMoved && !topMoved) return;
    if (topMoved) self.topCustom = YES;

    MRImage im = MRImageOfPix(pix);
    MRPt up[2] = {MRPtOf([[upper points] objectAtIndex:0]), MRPtOf([[upper points] lastObject])};
    MRPt low[2] = {MRPtOf([[lower points] objectAtIndex:0]), MRPtOf([[lower points] lastObject])};
    MRPt topPts[2];
    BOOL useTop = self.topCustom && top && topPix == pix && [[top points] count] >= 2;
    if (useTop) { topPts[0] = MRPtOf([[top points] objectAtIndex:0]); topPts[1] = MRPtOf([[top points] lastObject]); }
    MRBrainstemResult res;
    int ok = MRSegmentFromBorders(&im, up, low, useTop ? topPts : NULL, &res);

    [self removeROIsNamed:useTop ? @[MRNamePons, MRNameMidbrain, MRNameFloor] : @[MRNamePons, MRNameMidbrain, MRNameFloor, MRNameTop]
               fromViewer:v];
    if (res.nPons > 2) {
        ROI *r = [self newROI:tCPolygon pix:pix viewer:v name:MRNamePons color:MRColor(255, 60, 60)];
        [r setPoints:MRPointsArray(res.pons, res.nPons)];
        [list addObject:r];
    }
    if (res.nMidbrain > 2) {
        ROI *r = [self newROI:tCPolygon pix:pix viewer:v name:MRNameMidbrain color:MRColor(255, 170, 0)];
        [r setPoints:MRPointsArray(res.midbrain, res.nMidbrain)];
        [list addObject:r];
    }
    if (!useTop && (res.topA.x != 0 || res.topA.y != 0)) {
        MRPt t[2] = {res.topA, res.topB};
        ROI *r = [self newROI:tMesure pix:pix viewer:v name:MRNameTop color:MRColor(255, 255, 160)];
        [r setPoints:MRPointsArray(t, 2)];
        [r setThickness:1.0];
        [list addObject:r];
        top = r;
    }
    if (res.floorOK) {
        MRPt f[2] = {res.floorA, res.floorB};
        ROI *r = [self newROI:tMesure pix:pix viewer:v name:MRNameFloor color:MRColor(60, 140, 255)];
        [r setPoints:MRPointsArray(f, 2)];
        [list addObject:r];
    }
    self.lastBorders = borders;
    self.lastTop = MRKeyOfLine(top);
    NSString *msg = [NSString stringWithUTF8String:res.message] ?: @"";
    MRBrainstemResultFree(&res);
    [v needsDisplayUpdate];
    if (ok) [self setStatus:[NSString stringWithFormat:@"Pons (red) and midbrain tegmentum (orange) grown from the yellow borders%@. %@"
                             @"Move any yellow line and they grow again; drag outline points for small corrections. "
                             @"The blue line is the floor of the fourth ventricle (for the SCP images). Next: “Draw MCP”.",
                             useTop ? @" and your top line" : @"; the top of the midbrain was found automatically", msg]];
    else { [self setStatus:[NSString stringWithFormat:@"%@ Move the lines, or draw the outlines yourself with the closed polygon tool and name them “MRPI Pons” and “MRPI Midbrain”.", msg]]; NSBeep(); }
    [self scheduleResults];
}

#pragma mark Steps 3–4: lines

- (void)finishLine:(ROI *)roi kind:(NSString *)kind pix:(DCMPix *)pix viewer:(ViewerController *)v
{
    MRPlane pl = MRPlaneOfPix(pix);
    NSArray *points = [roi points];
    MRPt a = MRPtOf([points objectAtIndex:0]), b = MRPtOf([points lastObject]);
    // Side: from the line's middle to the midsagittal plane (+: the patient's left).
    MRVec mid = MRPlaneTo3D(&pl, (MRPt){(a.x + b.x) / 2, (a.y + b.y) / 2});
    double side = MRDot(_mid.n, mid) - _mid.d;
    NSString *name;
    RGBColor color;
    int bright = 1;
    if ([kind isEqualToString:MRKindACPC]) {
        [self removeROIsNamed:@[MRNameACPC] fromViewer:v];
        name = MRNameACPC; color = MRColor(200, 120, 255);
    } else if ([kind isEqualToString:MRKindMCP] || [kind isEqualToString:MRKindSCP]) {
        if (fabs(side) < 2.0) {
            [self setStatus:@"That line is on the midline: draw it on a peduncle (it was removed)."];
            for (NSMutableArray *rois in [v roiList:0]) {
                NSUInteger i = [rois indexOfObjectIdenticalTo:roi];
                if (i != NSNotFound) MRRemoveFromList(rois, [NSIndexSet indexSetWithIndex:i]);
            }
            [v needsDisplayUpdate];
            NSBeep();
            return;
        }
        NSString *prefix = [kind isEqualToString:MRKindMCP] ? MRNameMCPPrefix : MRNameSCPPrefix;
        name = [NSString stringWithFormat:@"%@ %@", prefix, side > 0 ? @"L" : @"R"];
        color = [kind isEqualToString:MRKindMCP] ? MRColor(0, 220, 220) : MRColor(255, 0, 255);
    } else if ([kind isEqualToString:MRKindV3]) {
        name = MRNameV3; color = MRColor(255, 255, 255); bright = 0;
    } else {
        name = MRNameFH; color = MRColor(255, 255, 255); bright = 0;
    }
    if (![kind isEqualToString:MRKindACPC] && [[NSUserDefaults standardUserDefaults] boolForKey:MRKeySnap] && [pix fImage]) {
        MRImage im = MRImageOfPix(pix);
        if (MRSnapLine(&im, &a, &b, bright, 2.0) > 0) {
            [[points objectAtIndex:0] setPoint:NSMakePoint(a.x, a.y)];
            [[points lastObject] setPoint:NSMakePoint(b.x, b.y)];
        }
    }
    [roi setName:name];
    [roi setColor:color];
    [roi recompute];
    [v needsDisplayUpdate];
    if ([kind isEqualToString:MRKindACPC]) {
        [self disarm:nil];
        if (self.axViewer) { [[self.axViewer window] performClose:nil]; self.axViewer = nil; }
        [self setStatus:@"AC–PC line set. Next: “3rd Ventricle” (the axial images open at the AC–PC level)."];
    }
    [self scheduleResults];
}

#pragma mark Results

- (void)scheduleResults
{
    if (self.resultsPending) return;
    self.resultsPending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.resultsPending = NO;
        [self collectMeasures];
        [self updateResults];
    });
}

- (void)collectMeasures
{
    NSMutableDictionary *sums = [NSMutableDictionary dictionary], *counts = [NSMutableDictionary dictionary];
    double pons = NAN, midbrain = NAN, fh = NAN;
    for (ViewerController *v in @[self.sagViewer ?: [NSNull null], self.scpViewer ?: [NSNull null], self.axViewer ?: [NSNull null]]) {
        if (![v isKindOfClass:[ViewerController class]]) continue;
        for (NSArray *rois in [v roiList:0])
            for (ROI *r in rois) {
                NSString *name = [r name];
                if (![name hasPrefix:@"MRPI "]) continue;
                if ([name isEqualToString:MRNamePons] && [r type] == tCPolygon) pons = [r roiArea] * 100.0;
                else if ([name isEqualToString:MRNameMidbrain] && [r type] == tCPolygon) midbrain = [r roiArea] * 100.0;
                else if ([r type] == tMesure && [[r points] count] >= 2) {
                    double mm = [r MesureLength:NULL] * 10.0;
                    if (!(mm > 0)) continue;
                    if ([name isEqualToString:MRNameFH]) {
                        fh = isfinite(fh) ? MAX(fh, mm) : mm;
                        sums[name] = @([sums[name] doubleValue] + mm);
                        counts[name] = @([counts[name] intValue] + 1);
                        continue;
                    }
                    if ([name hasPrefix:MRNameMCPPrefix] || [name hasPrefix:MRNameSCPPrefix] || [name isEqualToString:MRNameV3]) {
                        sums[name] = @([sums[name] doubleValue] + mm);
                        counts[name] = @([counts[name] intValue] + 1);
                    }
                }
            }
    }
    double (^mean)(NSString *) = ^double(NSString *key) {
        int n = [counts[key] intValue];
        return n ? [sums[key] doubleValue] / n : NAN;
    };
    double (^sides)(NSString *) = ^double(NSString *prefix) {
        double r = mean([prefix stringByAppendingString:@" R"]), l = mean([prefix stringByAppendingString:@" L"]);
        if (isfinite(r) && isfinite(l)) return (r + l) / 2;
        return NAN;   // both sides are needed
    };
    _measures.pons = pons;
    _measures.midbrain = midbrain;
    _measures.mcp = sides(MRNameMCPPrefix);
    _measures.scp = sides(MRNameSCPPrefix);
    _measures.v3 = mean(MRNameV3);
    _measures.fh = fh;
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    for (NSString *k in counts) all[k] = @{@"n": counts[k], @"mean": @([sums[k] doubleValue] / MAX(1, [counts[k] intValue]))};
    self.counts = all;
}

- (NSString *)sideText:(NSString *)prefix
{
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *s in @[@"R", @"L"]) {
        NSDictionary *e = self.counts[[NSString stringWithFormat:@"%@ %@", prefix, s]];
        [parts addObject:e ? [NSString stringWithFormat:@"%@ %@ (%@)", s, MRFormat([e[@"mean"] doubleValue], 1, NO), e[@"n"]]
                           : [NSString stringWithFormat:@"%@ —", s]];
    }
    return [parts componentsJoinedByString:@"  "];
}

- (void)updateResults
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    double cut = [d doubleForKey:MRKeyCutMRPI], cut2 = [d doubleForKey:MRKeyCutMRPI2];
    double mrpi = MRComputeMRPI(&_measures), mrpi2 = MRComputeMRPI2(&_measures), mp = MRComputeMP(&_measures);
    NSDictionary *v3 = self.counts[MRNameV3], *fh = self.counts[MRNameFH];
    NSString *(^flag)(double, double) = ^NSString *(double x, double c) {
        if (!isfinite(x)) return @"";
        return x >= c ? [NSString stringWithFormat:@"  ≥ %.2f: ABOVE CUT-OFF", c] : [NSString stringWithFormat:@"  (< %.2f)", c];
    };
    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"Pons area      %@ mm²\n", MRFormat(_measures.pons, 0, NO)];
    [s appendFormat:@"Midbrain area  %@ mm²   M/P %@\n", MRFormat(_measures.midbrain, 0, NO), MRFormat(mp, 2, NO)];
    [s appendFormat:@"MCP  %@   mean %@ mm\n", [self sideText:MRNameMCPPrefix], MRFormat(_measures.mcp, 1, NO)];
    [s appendFormat:@"SCP  %@   mean %@ mm\n", [self sideText:MRNameSCPPrefix], MRFormat(_measures.scp, 2, NO)];
    [s appendFormat:@"MRPI           %@%@\n", MRFormat(mrpi, 2, NO), flag(mrpi, cut)];
    [s appendFormat:@"3rd ventricle  %@ mm (%@ lines)\n", MRFormat(_measures.v3, 1, NO), v3 ? v3[@"n"] : @0];
    [s appendFormat:@"Frontal horns  %@ mm (%@ lines)\n", MRFormat(_measures.fh, 1, NO), fh ? fh[@"n"] : @0];
    [s appendFormat:@"MRPI 2.0       %@%@", MRFormat(mrpi2, 2, NO), flag(mrpi2, cut2)];
    [self.resultsField setStringValue:s];
}

- (NSString *)reportText
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    BOOL ru = [d integerForKey:MRKeyLanguage] == 0;
    double cut = [d doubleForKey:MRKeyCutMRPI], cut2 = [d doubleForKey:MRKeyCutMRPI2];
    double mrpi = MRComputeMRPI(&_measures), mrpi2 = MRComputeMRPI2(&_measures), mp = MRComputeMP(&_measures);
    if (!isfinite(mrpi)) return nil;
    NSMutableString *s = [NSMutableString string];
    if (ru) {
        [s appendFormat:@"Магнитно-резонансный индекс паркинсонизма (MRPI): площадь моста %@ мм², площадь среднего мозга %@ мм² "
                        @"(отношение средний мозг/мост %@); ширина средних мозжечковых ножек %@ мм, верхних мозжечковых ножек %@ мм. "
                        @"MRPI = %@ — %@ порогового значения %@.",
         MRFormat(_measures.pons, 0, YES), MRFormat(_measures.midbrain, 0, YES), MRFormat(mp, 2, YES),
         MRFormat(_measures.mcp, 1, YES), MRFormat(_measures.scp, 1, YES), MRFormat(mrpi, 2, YES),
         mrpi >= cut ? @"выше" : @"ниже", MRFormat(cut, 2, YES)];
        if (isfinite(mrpi2))
            [s appendFormat:@"\nШирина III желудочка %@ мм, передних рогов боковых желудочков %@ мм; MRPI 2.0 = %@ — %@ порогового значения %@.",
             MRFormat(_measures.v3, 1, YES), MRFormat(_measures.fh, 1, YES), MRFormat(mrpi2, 2, YES),
             mrpi2 >= cut2 ? @"выше" : @"ниже", MRFormat(cut2, 2, YES)];
    } else {
        [s appendFormat:@"Magnetic resonance parkinsonism index (MRPI): pons area %@ mm², midbrain area %@ mm² (midbrain/pons ratio %@); "
                        @"middle cerebellar peduncle width %@ mm, superior cerebellar peduncle width %@ mm. MRPI = %@, %@ the cut-off of %@.",
         MRFormat(_measures.pons, 0, NO), MRFormat(_measures.midbrain, 0, NO), MRFormat(mp, 2, NO),
         MRFormat(_measures.mcp, 1, NO), MRFormat(_measures.scp, 1, NO), MRFormat(mrpi, 2, NO),
         mrpi >= cut ? @"above" : @"below", MRFormat(cut, 2, NO)];
        if (isfinite(mrpi2))
            [s appendFormat:@"\nThird ventricle width %@ mm, frontal horn width %@ mm; MRPI 2.0 = %@, %@ the cut-off of %@.",
             MRFormat(_measures.v3, 1, NO), MRFormat(_measures.fh, 1, NO), MRFormat(mrpi2, 2, NO),
             mrpi2 >= cut2 ? @"above" : @"below", MRFormat(cut2, 2, NO)];
    }
    return s;
}

- (void)copyReport:(id)sender
{
    [self collectMeasures];
    [self updateResults];
    NSString *text = [self reportText];
    if (!text) {
        [self setStatus:@"MRPI needs the pons and midbrain outlines and MCP and SCP lines on both sides."];
        NSBeep(); return;
    }
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    [pb setString:text forType:NSPasteboardTypeString];
    [self saveResults];
    [self setStatus:@"Report copied to the clipboard."];
}

// Keeps a record of each copied result in ~/Library/Application Support/MRPI/<study>.json.
- (void)saveResults
{
    NSString *dir = [[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject]
                     stringByAppendingPathComponent:@"MRPI"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *uid = self.studyUID ?: @"unknown-study";
    NSString *safe = [[uid componentsSeparatedByCharactersInSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789.-abcdefghijklmnopqrstuvwxyz"] invertedSet]]
                      componentsJoinedByString:@"_"];
    NSString *path = [dir stringByAppendingPathComponent:[safe stringByAppendingPathExtension:@"json"]];
    NSMutableDictionary *file = [NSMutableDictionary dictionary];
    NSData *old = [NSData dataWithContentsOfFile:path];
    id parsed = old ? [NSJSONSerialization JSONObjectWithData:old options:NSJSONReadingMutableContainers error:NULL] : nil;
    if ([parsed isKindOfClass:[NSMutableDictionary class]]) file = parsed;
    NSMutableArray *history = [file[@"measurements"] isKindOfClass:[NSMutableArray class]] ? file[@"measurements"] : [NSMutableArray array];
    id (^num)(double) = ^id(double x) { return isfinite(x) ? @(round(x * 100) / 100) : [NSNull null]; };
    NSISO8601DateFormatter *f = [[NSISO8601DateFormatter alloc] init];
    [history addObject:@{@"date": [f stringFromDate:[NSDate date]],
                         @"ponsAreaMM2": num(_measures.pons), @"midbrainAreaMM2": num(_measures.midbrain),
                         @"mcpMM": num(_measures.mcp), @"scpMM": num(_measures.scp),
                         @"thirdVentricleMM": num(_measures.v3), @"frontalHornsMM": num(_measures.fh),
                         @"MRPI": num(MRComputeMRPI(&_measures)), @"MRPI2": num(MRComputeMRPI2(&_measures)),
                         @"lines": self.counts ?: @{}}];
    file[@"studyInstanceUID"] = uid;
    file[@"measurements"] = history;
    NSData *data = [NSJSONSerialization dataWithJSONObject:file options:NSJSONWritingPrettyPrinted error:NULL];
    if (data) [data writeToFile:path atomically:YES];
}

@end

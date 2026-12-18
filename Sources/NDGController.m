//
//  NDGController.m — Neurodegeneration plugin for IsiX DICOM Viewer and Horos
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
//  Compiled with ARC.
//

#import "NDGController.h"
#import <objc/message.h>
#import "MRPICore.h"
#import "NDGDementiaPane.h"
#import "ViewerController.h"
#if __has_include("ViewerController+ROI.h")      // IsiX keeps the ROI methods in a category
#import "ViewerController+ROI.h"
#endif
#import "DCMPix.h"
#import "DCMView.h"
#if __has_include("ViewerController+RetrieveAndView.h")   // IsiX: -changeImageData::::
#import "ViewerController+RetrieveAndView.h"
#endif
#if __has_include("DCMView+WindowLevel.h")         // IsiX keeps the coordinate conversions in a category
#import "DCMView+WindowLevel.h"
#endif
#import "ROI.h"
#import "MyPoint.h"
#import "Notifications.h"

#pragma mark - Names

// What the user is asked to draw next.
static NSString *const MRKindLines = @"lines";
static NSString *const MRKindSeed = @"seed";
static NSString *const MRKindTop = @"top";
static NSString *const MRKindMCP = @"MCP";
static NSString *const MRKindSCP = @"SCP";
static NSString *const MRKindACPC = @"AC-PC";
static NSString *const MRKindV3 = @"3V";
static NSString *const MRKindFH = @"FH";
// Huntington tab: caudate head indices.
static NSString *const NDKindHDFH = @"HD-FH";
static NSString *const NDKindHDCC = @"HD-CC";
static NSString *const NDKindHDIT = @"HD-IT";

// The plugin's ROIs, by name. Lines drawn by the user are renamed to these when finished.
static NSString *const MRNameUpper = @"MRPI pons–midbrain";
static NSString *const MRNameLower = @"MRPI pons–medulla";
static NSString *const MRNameTop = @"MRPI midbrain top";
static NSString *const MRNameLinePrefix = @"MRPI line ";       // while the 2 lines are drawn
static NSString *const MRNameSeedPons = @"MRPI seed pons";
static NSString *const MRNameSeedMidbrain = @"MRPI seed midbrain";
static NSString *const MRKeyLevel = @"MRPIGrowLevel";           // threshold, % of the way from CSF to tissue
static NSString *const MRKeyEraser = @"MRPIEraserRadius";       // mm
static NSString *const MRNamePons = @"MRPI Pons";
static NSString *const MRNameMidbrain = @"MRPI Midbrain";
static NSString *const MRNameFloor = @"MRPI 4V floor";
static NSString *const MRNameACPC = @"MRPI AC-PC";
static NSString *const MRNameMCPPrefix = @"MRPI MCP";      // + " R" / " L"
static NSString *const MRNameSCPPrefix = @"MRPI SCP";
static NSString *const MRNameV3 = @"MRPI 3V";
static NSString *const MRNameFH = @"MRPI FH";
static NSString *const NDNameHDFH = @"HD FH";              // frontal horn width
static NSString *const NDNameHDCC = @"HD CC";              // intercaudate distance
static NSString *const NDNameHDIT = @"HD IT";              // inner table width
static NSString *const NDKeyPane = @"NeurodegenerationPane";   // last tab shown
static NSString *const NDKeyHDSnap = @"NeurodegenerationHDSnap";
static const CGFloat NDPanelWidth = 560, NDTextWidth = 532;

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
// How far past its ends a limiting line still limits (mm).
static const double MRLineReach = 3.0;

static RGBColor MRColor(int r, int g, int b) { RGBColor c = {(unsigned short)(r * 257), (unsigned short)(g * 257), (unsigned short)(b * 257)}; return c; }

#pragma mark - New viewer windows

// +[ViewerController newWindow:::] does not give its caller ownership of the viewer (the viewer
// owns itself and is released when its window closes), but its name starts with "new", so ARC
// assumes it does and releases the viewer once more: IsiX then crashes when the window is closed
// ("-[ViewerController release]: message sent to deallocated instance"). Called through
// objc_msgSend with a plain function type, the result is treated as not owned.
static ViewerController *MRNewViewerWindow(NSMutableArray *pixList, NSMutableArray *fileList, NSData *data)
{
    typedef ViewerController *(*MRNewWindowFn)(id, SEL, NSMutableArray *, NSMutableArray *, NSData *);
    return ((MRNewWindowFn)objc_msgSend)([ViewerController class], @selector(newWindow:::), pixList, fileList, data);
}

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
// Removed ROIs waiting to be released (main thread only), each with the address of its viewer.
// Never read an ROI's curView: IsiX keeps it as an unowned pointer, and reading it while the view
// is being freed puts the freed view in the autorelease pool (a crash when the pool is drained).
static NSMutableArray *MRGraveyard(void)
{
    static NSMutableArray *g = nil;
    if (!g) g = [NSMutableArray array];
    return g;
}

static void MRRemoveFromListOf(NSMutableArray *rois, NSIndexSet *idx, ViewerController *viewer)
{
    if (![idx count]) return;
    NSArray *removed = [rois objectsAtIndexes:idx];
    NSValue *owner = [NSValue valueWithPointer:(__bridge const void *)viewer];
    NSMutableArray *entries = [NSMutableArray array];
    for (ROI *r in removed) [entries addObject:@[r, owner]];
    [MRGraveyard() addObjectsFromArray:entries];
    [rois removeObjectsAtIndexes:idx];
    // Kept for a few seconds: IsiX may still hold an unowned pointer to a removed ROI (the one
    // under the mouse, the last one selected) until its next redraw or mouse event.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [MRGraveyard() removeObjectsInArray:entries];
    });
}

// A viewer is closing: its removed ROIs must not reach its image view later.
static void MRForgetViewer(ViewerController *viewer)
{
    const void *key = (__bridge const void *)viewer;
    for (NSArray *entry in MRGraveyard())
        if ([entry[1] pointerValue] == key) [(ROI *)entry[0] setCurView:nil];
}

static NSString *MRFormat(double v, int decimals, BOOL comma)
{
    if (!isfinite(v)) return @"—";
    NSString *s = [NSString stringWithFormat:@"%.*f", decimals, v];
    return comma ? [s stringByReplacingOccurrencesOfString:@"." withString:@","] : s;
}

#pragma mark - Controller

@interface NDGController ()
{
    MRVolume _volume;
    MRMidPlane _mid;
    MRMeasures _measures;
    MRLine _paintUpper, _paintLower, _paintTop;   // the lines a brush stroke stays within
    BOOL _paintHasTop;
}
@property (strong) ViewerController *candidate;          // the viewer the panel was opened on
@property (strong) ViewerController *target;             // the viewer whose series becomes the sagittal images
@property (strong) ViewerController *sagViewer, *scpViewer, *axViewer;
@property (strong) NSMutableData *volumeData;            // copy of the source series (float)
@property (strong) DCMPix *refPix;                       // a source image, for the new images' metadata
@property (strong) NSArray *refFiles;                    // the source's files (database objects)
@property (assign) BOOL hasSession, busy, resultsPending, regrowPending;
@property (copy) NSString *lastGrowKey;                  // lines, seeds and threshold of the last growing
@property (copy) NSString *frameOfReference, *studyUID, *patientLine;
@property (copy) NSString *armedKind;
@property (strong) ViewerController *armedViewer;
@property (strong) NSHashTable *watched;                 // ROIs being drawn, waiting to be finished
@property (strong) NSDictionary *counts;                 // number of lines of each kind/side
@property (strong) NSPanel *panel;
@property (strong) NSTextField *viewerLabel, *statusLabel, *armedLabel, *resultsField, *cutField, *cut2Field;
@property (strong) NSPopUpButton *midlinePopup, *languagePopup;
@property (strong) NSButton *startButton, *snapBox;
@property (strong) NSMutableDictionary *toolButtons;      // drawing kind → its button, highlighted while active
@property (strong) NSSlider *levelSlider;
@property (strong) NSTextField *levelLabel;
// Eraser: a local mouse monitor on the sagittal viewer while it is on.
@property (strong) NSButton *eraserButton;
@property (strong) NSPopUpButton *eraserPopup;
@property (strong) id eraserMonitor;                    // mouse monitor while the Brush or the Eraser is on
@property (copy) NSString *paintMode;                    // @"brush" or @"eraser"
@property (assign) int paintRegion;                      // brush stroke: 1 pons, 2 midbrain
@property (assign) NSPoint paintStart;                   // where the brush stroke started
@property (strong) NSButton *brushButton;
@property (assign) BOOL stroking;
@property (assign) NSPoint lastErasePoint;
@property (assign) CFAbsoluteTime lastEraseRebuild;
@property (strong) DCMPix *erasePix;
@property (strong) NSMutableData *ponsMask, *midbrainMask;          // the masks being erased
@property (strong) NSData *undoPons, *undoMidbrain;                 // before the last stroke
// Tabs
@property (strong) NSSegmentedControl *paneControl;
@property (strong) NSArray<NSView *> *panes;               // MRPI, Huntington, dementia
@property (strong) NSView *paneHost;
@property (strong) NDGDementiaPane *dementia;
// Huntington tab
@property (strong) ViewerController *hdViewer;             // the viewer the caudate lines are drawn on
@property (strong) NSTextField *hdResultsField, *hdStatusLabel;
@property (strong) NSDictionary *hd;                       // FH, CC, IT (mm) and whether on one image
@property (strong) DCMPix *undoPix;
@end

@implementation NDGController

+ (NDGController *)sharedController
{
    static NDGController *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[NDGController alloc] init]; });
    return shared;
}

- (instancetype)init
{
    if ((self = [super init])) {
        [[NSUserDefaults standardUserDefaults] registerDefaults:@{MRKeySnap: @YES, MRKeyMidline: @0, MRKeyLanguage: @0,
                                                                 MRKeyCutMRPI: @13.55, MRKeyCutMRPI2: @2.18, MRKeyLevel: @50, MRKeyEraser: @2,
                                                                 NDKeyHDSnap: @YES, NDKeyPane: @0}];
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
    [f setPreferredMaxLayoutWidth:NDTextWidth];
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

// A button for a drawing tool: shown pressed and blue while the tool is active;
// clicking it again stops the tool.
// Drawn by the plugin (a layer with its own colour), not as a standard bezel: macOS greys out a
// standard button's colour whenever the panel is not the key window, which it rarely is while
// you draw in the viewer.
- (NSButton *)toolButton:(NSString *)title kind:(NSString *)kind action:(SEL)action
{
    NSButton *b = MRButton(title, self, action);
    [b setButtonType:NSButtonTypeMomentaryChange];
    [b setBordered:NO];
    [b setWantsLayer:YES];
    b.layer.cornerRadius = 5;
    b.layer.borderWidth = 0.5;
    NSSize size = [b intrinsicContentSize];
    [[b.widthAnchor constraintEqualToConstant:size.width + 20] setActive:YES];
    [[b.heightAnchor constraintEqualToConstant:22] setActive:YES];
    if (!self.toolButtons) self.toolButtons = [NSMutableDictionary dictionary];
    self.toolButtons[kind] = b;
    [self styleToolButton:b on:NO];
    return b;
}

- (void)styleToolButton:(NSButton *)b on:(BOOL)on
{
    NSColor *fill = on ? [NSColor systemBlueColor] : [NSColor colorWithWhite:0.5 alpha:0.15];
    NSColor *edge = on ? [NSColor systemBlueColor] : [NSColor colorWithWhite:0.5 alpha:0.45];
    NSColor *text = on ? [NSColor whiteColor] : [NSColor labelColor];
    b.layer.backgroundColor = fill.CGColor;
    b.layer.borderColor = edge.CGColor;
    NSFont *font = on ? [NSFont boldSystemFontOfSize:[NSFont smallSystemFontSize]] : [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    [ps setAlignment:NSTextAlignmentCenter];
    [b setAttributedTitle:[[NSAttributedString alloc] initWithString:[b title]
                                                          attributes:@{NSForegroundColorAttributeName: text, NSFontAttributeName: font,
                                                                       NSParagraphStyleAttributeName: ps}]];
}

- (void)updateToolButtons
{
    for (NSString *kind in self.toolButtons) {
        NSButton *b = self.toolButtons[kind];
        BOOL on = ([kind isEqualToString:@"eraser"] || [kind isEqualToString:@"brush"])
                  ? (self.eraserMonitor != nil && [kind isEqualToString:self.paintMode ?: @""])
                  : [kind isEqualToString:self.armedKind ?: @""];
        [self styleToolButton:b on:on];
    }
}

static NSStackView *NDColumn(NSArray *views)
{
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    [stack setOrientation:NSUserInterfaceLayoutOrientationVertical];
    [stack setAlignment:NSLayoutAttributeLeading];
    [stack setSpacing:7];
    [stack setEdgeInsets:NSEdgeInsetsMake(10, 14, 12, 14)];
    [stack setTranslatesAutoresizingMaskIntoConstraints:NO];
    [[stack.widthAnchor constraintEqualToConstant:NDPanelWidth] setActive:YES];
    return stack;
}

// Tab 1: MRPI and MRPI 2.0 (progressive supranuclear palsy).
- (NSView *)buildMRPIPane
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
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
    [self.resultsField setPreferredMaxLayoutWidth:NDTextWidth];

    self.cutField = MRNumberField([d doubleForKey:MRKeyCutMRPI], self, @selector(optionChanged:));
    self.cut2Field = MRNumberField([d doubleForKey:MRKeyCutMRPI2], self, @selector(optionChanged:));
    self.levelSlider = [NSSlider sliderWithValue:[d doubleForKey:MRKeyLevel] minValue:20 maxValue:80 target:self action:@selector(levelChanged:)];
    [self.levelSlider setControlSize:NSControlSizeSmall];
    [self.levelSlider setContinuous:YES];
    [[self.levelSlider.widthAnchor constraintEqualToConstant:220] setActive:YES];
    self.levelLabel = MRLabel(@"");
    [self updateLevelLabel];
    self.brushButton = [self toolButton:@"Brush" kind:@"brush" action:@selector(toggleBrush:)];
    self.eraserButton = [self toolButton:@"Eraser" kind:@"eraser" action:@selector(toggleEraser:)];
    NSInteger radius = [d integerForKey:MRKeyEraser];
    NSArray *radii = @[@1, @2, @3, @5];
    self.eraserPopup = MRPopup(@[@"radius 1 mm", @"radius 2 mm", @"radius 3 mm", @"radius 5 mm"],
                               MAX(0, (NSInteger)[radii indexOfObject:@(radius)]), self, @selector(optionChanged:));

    return NDColumn(@[
        self.viewerLabel,
        MRHeading(@"1. Planes"),
        MRLabel(@"Open a 3D T1-weighted series (slices ≤ 1.5 mm), then start. The plugin opens sagittal images "
                @"aligned to the midline; the middle image is the midsagittal plane."),
        MRRow(@[self.midlinePopup, self.startButton]),
        MRHeading(@"2. Pons and midbrain (midsagittal image)"),
        MRLabel(@"Draw 2 lines across the brainstem, in either order: midbrain–pons (superior pontine notch to the "
                @"inferior edge of the quadrigeminal plate) and pons–medulla (through the inferior pontine notch). Then click "
                @"a seed in the pons and one in the midbrain: each grows as a brush ROI up to the CSF, never across a line. "
                @"Only if the midbrain grows up into the diencephalon, add the optional top line. Moving a line, a seed or "
                @"the threshold grows them again."),
        MRRow(@[[self toolButton:@"Draw 2 Lines" kind:MRKindLines action:@selector(armLines:)],
                [self toolButton:@"Place Seeds" kind:MRKindSeed action:@selector(armSeeds:)],
                [self toolButton:@"Top Line (optional)" kind:MRKindTop action:@selector(armTop:)]]),
        MRRow(@[self.levelLabel, self.levelSlider]),
        MRRow(@[self.brushButton, self.eraserButton, self.eraserPopup, MRButton(@"Undo Stroke", self, @selector(undoErase:))]),
        MRHeading(@"3. Cerebellar peduncles"),
        MRLabel(@"MCP: on a parasagittal image, a line from the upper to the lower border, both sides. "
                @"SCP: on the oblique coronal images (parallel to the blue floor line), a line from the medial to the "
                @"lateral border, 3 consecutive images per side. Sides are assigned automatically."),
        MRRow(@[[self toolButton:@"Draw MCP" kind:MRKindMCP action:@selector(armMCP:)],
                [self toolButton:@"Draw SCP" kind:MRKindSCP action:@selector(armSCP:)]]),
        MRHeading(@"4. MRPI 2.0 (optional)"),
        MRLabel(@"Draw the AC–PC line on the midsagittal image; axial images parallel to it open. Third ventricle: "
                @"3 lines across it at the AC–PC level (front, middle, back). Frontal horns: their largest "
                @"left-to-right width."),
        MRRow(@[[self toolButton:@"Draw AC–PC" kind:MRKindACPC action:@selector(armACPC:)],
                [self toolButton:@"3rd Ventricle" kind:MRKindV3 action:@selector(armV3:)],
                [self toolButton:@"Frontal Horns" kind:MRKindFH action:@selector(armFH:)]]),
        MRRow(@[self.snapBox, MRButton(@"Stop Drawing", self, @selector(disarm:))]),
        self.armedLabel,
        self.statusLabel,
        MRHeading(@"Results"),
        self.resultsField,
        MRRow(@[MRLabel(@"Cut-offs: MRPI ≥"), self.cutField, MRLabel(@"MRPI 2.0 ≥"), self.cut2Field]),
        MRRow(@[MRButton(@"Copy MRPI Report", self, @selector(copyReport:))])]);
}

static NSTextField *NDSourceLabel(NSString *s)
{
    NSTextField *f = MRLabel(s);
    [f setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize] - 1]];
    [f setTextColor:[NSColor secondaryLabelColor]];
    return f;
}

// Tab 2: Huntington's disease, caudate head indices on one axial image.
- (NSView *)buildHuntingtonPane
{
    NSImage *scheme = NDGReferenceImage(@"ref-huntington");
    NSImageView *iv = [NSImageView imageViewWithImage:scheme ?: [[NSImage alloc] initWithSize:NSMakeSize(1, 1)]];
    [iv setImageScaling:NSImageScaleProportionallyDown];
    [iv setTranslatesAutoresizingMaskIntoConstraints:NO];
    CGFloat h = scheme ? MIN(300, NDTextWidth * scheme.size.height / MAX(1, scheme.size.width)) : 1;
    [[iv.widthAnchor constraintEqualToConstant:NDTextWidth] setActive:YES];
    [[iv.heightAnchor constraintEqualToConstant:h] setActive:YES];

    self.hdResultsField = [NSTextField wrappingLabelWithString:@""];
    [self.hdResultsField setFont:[NSFont monospacedSystemFontOfSize:[NSFont smallSystemFontSize] weight:NSFontWeightRegular]];
    [self.hdResultsField setSelectable:YES];
    [self.hdResultsField setPreferredMaxLayoutWidth:NDTextWidth];
    self.hdStatusLabel = MRLabel(@"");
    [self.hdStatusLabel setTextColor:[NSColor secondaryLabelColor]];

    NSButton *snap = [NSButton checkboxWithTitle:@"Snap FH and CC to the ventricle walls" target:self action:@selector(hdSnapChanged:)];
    [snap setControlSize:NSControlSizeSmall];
    [snap setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [snap setState:[[NSUserDefaults standardUserDefaults] boolForKey:NDKeyHDSnap] ? NSControlStateValueOn : NSControlStateValueOff];

    return NDColumn(@[
        MRHeading(@"Huntington's disease: caudate head atrophy"),
        MRLabel(@"Open an axial T1, T2 or CT series (or the MRPI tab's AC–PC axial images) and go to the image that shows "
                @"the heads of the caudate nuclei best, usually at the level of the foramina of Monro, parallel to AC–PC. "
                @"Draw the 3 lines on that one image, in this order (the next tool is selected for you):"),
        iv,
        NDSourceLabel(@"Diagram: F. Gaillard, Radiopaedia.org, case rID 10768 (CC BY-NC-SA 3.0), cropped."),
        MRLabel(@"FH: the largest width of the frontal horns, from the lateral tip of one to the other.\n"
                @"CC: the least distance between the heads of the caudate nuclei (medial borders).\n"
                @"IT: from the inner table of the skull to the inner table, along the same line as CC."),
        MRRow(@[[self toolButton:@"Frontal Horns (FH)" kind:NDKindHDFH action:@selector(armHDFH:)],
                [self toolButton:@"Intercaudate (CC)" kind:NDKindHDCC action:@selector(armHDCC:)],
                [self toolButton:@"Inner Table (IT)" kind:NDKindHDIT action:@selector(armHDIT:)],
                MRButton(@"Stop Drawing", self, @selector(disarm:))]),
        snap,
        self.hdStatusLabel,
        MRHeading(@"Results"),
        self.hdResultsField,
        MRLabel(@"Normal ranges (Ho et al., AJNR 1995): FH/CC 2.2–2.6 (falls with age as the frontal horns enlarge); "
                @"CC/IT 0.09–0.12. Caudate atrophy lowers FH/CC towards 1 and raises CC/IT. "
                @"Not specific to Huntington's disease."),
        MRRow(@[MRButton(@"Copy Huntington Report", self, @selector(copyHDReport:)),
                MRButton(@"Clear Lines", self, @selector(clearHD:))])]);
}

- (void)buildPanel
{
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    self.panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, NDPanelWidth, 640)
                                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskUtilityWindow
                                              backing:NSBackingStoreBuffered defer:NO];
    [self.panel setTitle:@"Neurodegeneration"];
    [self.panel setFloatingPanel:YES];
    [self.panel setLevel:NSFloatingWindowLevel];
    [self.panel setHidesOnDeactivate:NO];
    [self.panel setReleasedWhenClosed:NO];
    [self.panel setDelegate:self];

    self.languagePopup = MRPopup(@[@"Русский", @"English"], [d integerForKey:MRKeyLanguage], self, @selector(optionChanged:));
    self.paneControl = [NSSegmentedControl segmentedControlWithLabels:@[@"MRPI (PSP)", @"Huntington", @"Dementia scales"]
                                                         trackingMode:NSSegmentSwitchTrackingSelectOne
                                                               target:self action:@selector(paneChanged:)];
    [self.paneControl setSegmentStyle:NSSegmentStyleAutomatic];
    self.dementia = [[NDGDementiaPane alloc] initWithWidth:NDPanelWidth textWidth:NDTextWidth];
    __weak NDGController *weakSelf = self;
    self.dementia.layoutChanged = ^{
        NDGController *me = weakSelf;
        if (me && [me.paneControl selectedSegment] == 2) [me showPane:2];
    };
    self.panes = @[[self buildMRPIPane], [self buildHuntingtonPane], [self.dementia view]];

    NSStackView *top = MRRow(@[self.paneControl, MRLabel(@"Report:"), self.languagePopup]);
    [top setTranslatesAutoresizingMaskIntoConstraints:NO];
    NSBox *line = [[NSBox alloc] init];
    [line setBoxType:NSBoxSeparator];
    [line setTranslatesAutoresizingMaskIntoConstraints:NO];
    self.paneHost = [[NSView alloc] init];
    [self.paneHost setTranslatesAutoresizingMaskIntoConstraints:NO];

    NSView *content = [self.panel contentView];
    [content addSubview:top];
    [content addSubview:line];
    [content addSubview:self.paneHost];
    [NSLayoutConstraint activateConstraints:@[
        [top.topAnchor constraintEqualToAnchor:content.topAnchor constant:10],
        [top.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
        [line.topAnchor constraintEqualToAnchor:top.bottomAnchor constant:8],
        [line.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [line.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [self.paneHost.topAnchor constraintEqualToAnchor:line.bottomAnchor],
        [self.paneHost.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [self.paneHost.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [self.paneHost.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [content.widthAnchor constraintEqualToConstant:NDPanelWidth]]];
    NSInteger pane = MAX(0, MIN(2, [d integerForKey:NDKeyPane]));
    [self.paneControl setSelectedSegment:pane];
    [self showPane:pane];
    [self updateResults];
    [self updateHDResults];
}

// Shows one tab; the panel takes that tab's height, keeping its top edge where it is.
- (void)showPane:(NSInteger)index
{
    if (index < 0 || index >= (NSInteger)[self.panes count]) return;
    for (NSView *v in [[self.paneHost subviews] copy]) [v removeFromSuperview];
    NSView *pane = self.panes[(NSUInteger)index];
    [self.paneHost addSubview:pane];
    [NSLayoutConstraint activateConstraints:@[
        [pane.topAnchor constraintEqualToAnchor:self.paneHost.topAnchor],
        [pane.leadingAnchor constraintEqualToAnchor:self.paneHost.leadingAnchor],
        [pane.trailingAnchor constraintEqualToAnchor:self.paneHost.trailingAnchor],
        [pane.bottomAnchor constraintEqualToAnchor:self.paneHost.bottomAnchor]]];
    NSView *content = [self.panel contentView];
    [content layoutSubtreeIfNeeded];
    NSSize size = [content fittingSize];
    NSRect frame = [self.panel frame];
    NSRect want = [self.panel frameRectForContentRect:NSMakeRect(0, 0, NDPanelWidth, size.height)];
    want.origin = NSMakePoint(frame.origin.x, NSMaxY(frame) - want.size.height);
    // Keep it on the screen.
    NSRect screen = [[self.panel screen] ?: [NSScreen mainScreen] visibleFrame];
    if (want.origin.y < NSMinY(screen)) want.origin.y = NSMinY(screen);
    [self.panel setFrame:want display:YES animate:NO];
}

- (void)paneChanged:(id)sender
{
    NSInteger index = [self.paneControl selectedSegment];
    [[NSUserDefaults standardUserDefaults] setInteger:index forKey:NDKeyPane];
    [self disarm:nil];
    [self stopEraser];
    [self showPane:index];
}

// Age from the study of this viewer (date of birth and study date), or -1.
static NSInteger NDAgeOfViewer(ViewerController *v, NSString **uidOut)
{
    if (uidOut) *uidOut = nil;
    NSInteger age = -1;
    @try {
        NSArray *files = [v fileList:[v curMovieIndex]];
        id study = [files count] ? [[files objectAtIndex:0] valueForKeyPath:@"series.study"] : nil;
        id birth = [study valueForKey:@"dateOfBirth"], date = [study valueForKey:@"date"];
        id uid = [study valueForKey:@"studyInstanceUID"];
        if (uidOut && [uid isKindOfClass:[NSString class]]) *uidOut = uid;
        if ([birth isKindOfClass:[NSDate class]]) {
            NSDate *when = [date isKindOfClass:[NSDate class]] ? date : [NSDate date];
            NSDateComponents *c = [[NSCalendar currentCalendar] components:NSCalendarUnitYear fromDate:birth toDate:when options:0];
            if ([c year] >= 0 && [c year] < 130) age = [c year];
        }
    } @catch (NSException *e) {}
    return age;
}

- (void)showForViewer:(ViewerController *)viewer
{
    if (!self.panel) [self buildPanel];
    if (viewer && ![self isOwnViewer:viewer]) self.candidate = viewer;
    [self.viewerLabel setStringValue:[NSString stringWithFormat:@"Series: %@", [[self.candidate window] title] ?: @"—"]];
    if (!self.hasSession) [self setStatus:@"Choose how to find the midline, then click “Start”."];
    if (self.candidate) {
        NSString *uid = nil;
        NSInteger age = NDAgeOfViewer(self.candidate, &uid);
        [self.dementia setStudy:uid age:age];
    }
    if (![self.panel isVisible]) {
        NSRect vf = [[(viewer ?: self.candidate) window] frame];
        [self.panel setFrameTopLeftPoint:NSMakePoint(NSMaxX(vf) - NSWidth([self.panel frame]) - 20, NSMaxY(vf) - 40)];
        [self showPane:[self.paneControl selectedSegment]];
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
    NSArray *radii = @[@1, @2, @3, @5];
    NSInteger ri = [self.eraserPopup indexOfSelectedItem];
    if (ri >= 0 && ri < (NSInteger)[radii count]) [d setInteger:[radii[(NSUInteger)ri] integerValue] forKey:MRKeyEraser];
    double c1 = [[[self.cutField stringValue] stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue];
    double c2 = [[[self.cut2Field stringValue] stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue];
    if (c1 > 0) [d setDouble:c1 forKey:MRKeyCutMRPI];
    if (c2 > 0) [d setDouble:c2 forKey:MRKeyCutMRPI2];
    [self updateResults];
    [self updateHDResults];
    [self.dementia updateResults];
}

- (void)viewerClosed:(NSNotification *)note
{
    id v = [note object];
    if ([v isKindOfClass:[ViewerController class]]) MRForgetViewer(v);
    if (v == self.sagViewer) {
        [self stopEraser];
        self.sagViewer = nil;
        self.erasePix = self.undoPix = nil;
        self.ponsMask = self.midbrainMask = nil;
        self.undoPons = self.undoMidbrain = nil;
    }
    if (v == self.scpViewer) self.scpViewer = nil;
    if (v == self.axViewer) self.axViewer = nil;
    if (v == self.armedViewer) [self disarm:nil];
    if (v == self.candidate) self.candidate = nil;
    if (v == self.target) self.target = nil;
    if (v == self.hdViewer) { self.hdViewer = nil; [self scheduleResults]; }
    if (self.hasSession) [self scheduleResults];
}

- (void)windowWillClose:(NSNotification *)note
{
    [self disarm:nil];
    [self stopEraser];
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
    // Started again in the window that already shows the sagittal images: its volume is reused.
    BOOL reuse = v && v == self.sagViewer && self.volumeData;
    if (!v || ([self isOwnViewer:v] && !reuse)) { [self setStatus:@"Open the 3D T1-weighted series and choose Plugins › Neurodegeneration from its window."]; NSBeep(); return; }
    if (self.busy) return;
    [self disarm:nil];
    [self stopEraser];
    if (!reuse) {
        NSString *error = [self loadVolumeFrom:v];
        if (error) { [self setStatus:error]; NSBeep(); return; }
    }
    self.target = v;
    // A new session: close the other images of the previous one.
    for (ViewerController *old in @[self.sagViewer ?: [NSNull null], self.scpViewer ?: [NSNull null], self.axViewer ?: [NSNull null]])
        if ([old isKindOfClass:[ViewerController class]] && old != v) [[old window] performClose:nil];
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
    return [self openStack:plane step:step count:count show:index title:title inPlaceOf:nil];
}

// inPlace: show the images in this viewer instead of a new window, when it can.
- (ViewerController *)openStack:(MRPlane)plane step:(MRVec)step count:(long)count show:(long)index title:(NSString *)title
                      inPlaceOf:(ViewerController *)inPlace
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
        // No imageObjectID: the image would be tied to a database image of another size and geometry.
        if ([ref annotationsDictionary]) [p setAnnotationsDictionary:[[ref annotationsDictionary] mutableCopy]];
        [p setSavedWL:[ref wl]];
        [p setSavedWW:[ref ww]];
        [pixList addObject:p];
        [fileList addObject:[srcFiles objectAtIndex:MIN((NSUInteger)k, [srcFiles count] - 1)]];
    }
    NSData *data = [[NSData alloc] initWithBytesNoCopy:vol length:sizeof(float) * (size_t)(size * count) freeWhenDone:YES];
    ViewerController *v = nil;
    ViewerController *host = inPlace;
    if (host && [[ViewerController getDisplayed2DViewers] containsObject:host] && [host maxMovieIndex] <= 1) {
        // As IsiX's own Resample does: the viewer is marked post-processed, then shows the new images.
        [[host imageView] stopROIEditingForce:YES];
        [host setPostprocessed:YES];
        [host changeImageData:pixList :fileList :data :NO];
        if ([host pixList:0] == pixList) v = host;   // else the series is in use by other windows (MPR…)
    }
    if (!v) {
        v = MRNewViewerWindow(pixList, fileList, data);
        [v setPostprocessed:YES];      // derived images, as IsiX marks its own resampled series
    }
    if (v && index >= 0 && index < count) [v setImageIndex:index];
    if (v && title && v != host) [[v window] setTitle:title];   // the viewer may replace it with the series name later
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
    ViewerController *v = [self openStack:plane step:_mid.n count:MRSagCount show:MRSagMiddle title:@"MRPI — sagittal (midline)"
                                inPlaceOf:self.target];
    if (!v) { [self setStatus:@"IsiX did not open the sagittal images."]; NSBeep(); return; }
    self.sagViewer = v;
    self.hasSession = YES;
    NSString *how = isfinite(_mid.score) ? [NSString stringWithFormat:@"Midline found (symmetry %.2f).", _mid.score] : @"Midline: the image you showed.";
    BOOL here = v == self.target;
    [self setStatus:[NSString stringWithFormat:@"%@ %@ %ld sagittal images 1 mm apart, on the middle one: the midsagittal plane. "
                     @"If a neighbouring image shows the aqueduct better, scroll to it; then draw the 2 lines.%@",
                     how, here ? @"This window now shows" : @"A new window shows", MRSagCount,
                     here ? @" (To see the original series again, open it from the database.)" : @""]];
    [self armLines:nil];
}

#pragma mark Drawing: arming and finishing ROIs

- (void)arm:(NSString *)kind viewer:(ViewerController *)v message:(NSString *)message
{
    [self stopEraser];
    self.armedKind = kind;
    self.armedViewer = v;
    [v setROIToolTag:[kind isEqualToString:MRKindSeed] ? t2DPoint : tMesure];
    [[v window] makeKeyAndOrderFront:nil];
    [self.armedLabel setStringValue:message ?: @""];
    [self updateToolButtons];
}

- (void)disarm:(id)sender
{
    self.armedKind = nil;
    self.armedViewer = nil;
    [self.armedLabel setStringValue:@""];
    [self updateToolButtons];
}

- (BOOL)needSession
{
    if (self.hasSession && self.sagViewer) return YES;
    [self setStatus:@"Start first (step 1): the sagittal images are needed."];
    NSBeep();
    return NO;
}

- (void)armLines:(id)sender
{
    if (sender && [self.armedKind isEqualToString:MRKindLines]) { [self disarm:nil]; return; }
    // Whatever happens below (a refusal included), the buttons end up showing the active tool.
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateToolButtons]; });
    if (![self needSession]) return;
    // New lines replace the old ones, with everything grown from them.
    [self removeROIsNamed:[self step2Names] fromViewer:self.sagViewer];
    self.lastGrowKey = nil;
    [self.sagViewer needsDisplayUpdate];
    [self scheduleResults];
    [self arm:MRKindLines viewer:self.sagViewer
      message:@"Drawing: 2 lines across the brainstem — midbrain–pons and pons–medulla (either order)."];
}

- (NSArray *)step2Names
{
    return @[MRNameUpper, MRNameLower, MRNameTop, [MRNameLinePrefix stringByAppendingString:@"1"],
             MRNameSeedPons, MRNameSeedMidbrain, MRNamePons, MRNameMidbrain, MRNameFloor];
}

- (void)armTop:(id)sender
{
    if (sender && [self.armedKind isEqualToString:MRKindTop]) { [self disarm:nil]; return; }
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateToolButtons]; });
    if (![self needSession]) return;
    [self arm:MRKindTop viewer:self.sagViewer
      message:@"Drawing: the top of the midbrain tegmentum, across the brainstem (it replaces an earlier top line; delete it to go without)."];
}

- (void)armSeeds:(id)sender
{
    if (sender && [self.armedKind isEqualToString:MRKindSeed]) { [self disarm:nil]; return; }
    // Whatever happens below (a refusal included), the buttons end up showing the active tool.
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateToolButtons]; });
    if (![self needSession]) return;
    [self arm:MRKindSeed viewer:self.sagViewer
      message:@"Placing seeds: click inside the pons, then inside the midbrain tegmentum (a new click moves that seed)."];
}

- (void)armMCP:(id)sender
{
    if (sender && [self.armedKind isEqualToString:MRKindMCP]) { [self disarm:nil]; return; }
    // Whatever happens below (a refusal included), the buttons end up showing the active tool.
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateToolButtons]; });
    if (![self needSession]) return;
    long cur = [[self.sagViewer imageView] curImage];
    if (labs(cur - MRSagMiddle) < 8) [self.sagViewer setImageIndex:MRSagMiddle - 16];
    [self arm:MRKindMCP viewer:self.sagViewer
      message:@"Drawing: MCP lines on parasagittal images, from the upper to the lower border; scroll to the other side for the second."];
}

- (void)armSCP:(id)sender
{
    if (sender && [self.armedKind isEqualToString:MRKindSCP]) { [self disarm:nil]; return; }
    // Whatever happens below (a refusal included), the buttons end up showing the active tool.
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateToolButtons]; });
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
    if (sender && [self.armedKind isEqualToString:MRKindACPC]) { [self disarm:nil]; return; }
    // Whatever happens below (a refusal included), the buttons end up showing the active tool.
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateToolButtons]; });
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
    if (sender && [self.armedKind isEqualToString:MRKindV3]) { [self disarm:nil]; return; }
    // Whatever happens below (a refusal included), the buttons end up showing the active tool.
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateToolButtons]; });
    if (![self needSession] || ![self ensureAxial]) return;
    [self.axViewer setImageIndex:MRAxZero];
    [self arm:MRKindV3 viewer:self.axViewer
      message:@"Drawing: third ventricle, 3 left-to-right lines (front, middle, back) at the AC–PC level."];
}

- (void)armFH:(id)sender
{
    if (sender && [self.armedKind isEqualToString:MRKindFH]) { [self disarm:nil]; return; }
    // Whatever happens below (a refusal included), the buttons end up showing the active tool.
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateToolButtons]; });
    if (![self needSession] || ![self ensureAxial]) return;
    long cur = [[self.axViewer imageView] curImage];
    if (cur <= MRAxZero + 3) [self.axViewer setImageIndex:MRAxZero + 18];
    [self arm:MRKindFH viewer:self.axViewer
      message:@"Drawing: frontal horns, one line at their largest left-to-right width (lateral wall to lateral wall)."];
}

#pragma mark Huntington tab: drawing

// The viewer for the caudate lines: the frontmost 2D viewer, unless it shows the plugin's sagittal
// or oblique coronal images (then the plugin's AC–PC axial images, if they are open).
- (ViewerController *)hdTargetViewer
{
    ViewerController *v = [ViewerController frontMostDisplayed2DViewer];
    if (!v || v == self.sagViewer || v == self.scpViewer) {
        NSArray *displayed = [ViewerController getDisplayed2DViewers];
        if (self.axViewer && [displayed containsObject:self.axViewer]) return self.axViewer;
        if (self.hdViewer && [displayed containsObject:self.hdViewer]) return self.hdViewer;
        if (self.candidate && self.candidate != self.sagViewer && [displayed containsObject:self.candidate]) return self.candidate;
        return nil;
    }
    return v;
}

- (void)armHD:(NSString *)kind sender:(id)sender message:(NSString *)message
{
    if (sender && [self.armedKind isEqualToString:kind]) { [self disarm:nil]; return; }
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateToolButtons]; });
    ViewerController *v = [self hdTargetViewer];
    if (!v) {
        [self.hdStatusLabel setStringValue:@"Open an axial series (or the AC–PC axial images of the MRPI tab) first."];
        NSBeep(); return;
    }
    if (self.hdViewer && v != self.hdViewer && [[ViewerController getDisplayed2DViewers] containsObject:self.hdViewer])
        [self removeROIsNamed:@[NDNameHDFH, NDNameHDCC, NDNameHDIT] fromViewer:self.hdViewer];   // one viewer at a time
    if (v != self.hdViewer) { self.hdViewer = v; [self scheduleResults]; }
    [self arm:kind viewer:v message:nil];
    [self.hdStatusLabel setStringValue:message];
}

- (void)armHDFH:(id)sender
{
    [self armHD:NDKindHDFH sender:sender message:@"Drawing FH: the largest width of the frontal horns, lateral tip to lateral tip."];
}

- (void)armHDCC:(id)sender
{
    [self armHD:NDKindHDCC sender:sender message:@"Drawing CC: the least distance between the caudate heads, on the same image."];
}

- (void)armHDIT:(id)sender
{
    [self armHD:NDKindHDIT sender:sender message:@"Drawing IT: inner table to inner table of the skull, along the CC line, on the same image."];
}

- (void)hdSnapChanged:(NSButton *)sender
{
    [[NSUserDefaults standardUserDefaults] setBool:[sender state] == NSControlStateValueOn forKey:NDKeyHDSnap];
}

- (void)clearHD:(id)sender
{
    [self disarm:nil];
    if (self.hdViewer) {
        [self removeROIsNamed:@[NDNameHDFH, NDNameHDCC, NDNameHDIT] fromViewer:self.hdViewer];
        [self.hdViewer needsDisplayUpdate];
    }
    [self.hdStatusLabel setStringValue:@""];
    [self scheduleResults];
}

// A finished caudate line: named, snapped (FH, CC), replacing the earlier line of its kind;
// then the next tool is selected.
- (void)finishHDLine:(ROI *)roi kind:(NSString *)kind pix:(DCMPix *)pix viewer:(ViewerController *)v
{
    NSString *name = [kind isEqualToString:NDKindHDFH] ? NDNameHDFH : [kind isEqualToString:NDKindHDCC] ? NDNameHDCC : NDNameHDIT;
    // The colours of the diagram: FH blue, CC red, IT purple.
    RGBColor color = [kind isEqualToString:NDKindHDFH] ? MRColor(60, 170, 255) : [kind isEqualToString:NDKindHDCC] ? MRColor(255, 80, 50) : MRColor(170, 100, 255);
    [self removeROIsNamed:@[name] fromViewer:v];
    NSArray *points = [roi points];
    if (![kind isEqualToString:NDKindHDIT] && [[NSUserDefaults standardUserDefaults] boolForKey:NDKeyHDSnap] && [pix fImage] && ![pix isRGB]) {
        MRPt a = MRPtOf([points objectAtIndex:0]), b = MRPtOf([points lastObject]);
        MRImage im = MRImageOfPix(pix);
        // CSF inside the line, tissue beyond its ends: the ends move to the ventricle walls.
        if (MRSnapLine(&im, &a, &b, 0, 2.0) > 0) {
            [[points objectAtIndex:0] setPoint:NSMakePoint(a.x, a.y)];
            [[points lastObject] setPoint:NSMakePoint(b.x, b.y)];
        }
    }
    [roi setName:name];
    [roi setColor:color];
    [roi recompute];
    [v needsDisplayUpdate];
    if ([kind isEqualToString:NDKindHDFH]) [self armHDCC:nil];
    else if ([kind isEqualToString:NDKindHDCC]) [self armHDIT:nil];
    else { [self disarm:nil]; [self.hdStatusLabel setStringValue:@"FH, CC and IT drawn. Drag any end to adjust; the indices update."]; }
    [self scheduleResults];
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
        MRRemoveFromListOf(rois, idx, v);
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
    NSString *name = [roi name];
    if ([name hasPrefix:@"HD "]) { [self scheduleResults]; return; }
    if (!self.hasSession) return;
    if ([name isEqualToString:MRNameUpper] || [name isEqualToString:MRNameLower] || [name isEqualToString:MRNameTop] ||
        [name isEqualToString:MRNameSeedPons] || [name isEqualToString:MRNameSeedMidbrain]) [self scheduleRegrow];
    if ([name hasPrefix:@"MRPI"]) [self scheduleResults];
}

- (void)roiRemoved:(NSNotification *)note
{
    if (self.hdViewer) [self scheduleResults];
    if (!self.hasSession) return;
    [self scheduleResults];
    // A deleted top line (or seed) changes what is grown; growRegions does nothing unless the
    // lines, seeds or threshold differ from the last growing, so the plugin's own removals are no-ops.
    [self scheduleRegrow];
}

// A ROI the user has started to draw while a kind is armed: watch it until it is finished.
// Nothing is changed inside the notification (the viewer may be walking its ROI list).
- (void)considerROI:(ROI *)roi
{
    if (!self.armedKind || ![roi isKindOfClass:[ROI class]] || [[roi name] hasPrefix:@"MRPI"] || [[roi name] hasPrefix:@"HD "]) return;
    ViewerController *v = self.armedViewer;
    if (!v || ![self viewer:v holdsROI:roi pix:NULL]) return;     // (curView is never read: see MRGraveyard)
    long want = [self.armedKind isEqualToString:MRKindSeed] ? t2DPoint : tMesure;
    if ((long)[roi type] != want || [self.watched containsObject:roi]) return;
    [self.watched addObject:roi];
    [self poll:roi kind:self.armedKind viewer:v tries:0];
}

- (void)poll:(ROI *)roi kind:(NSString *)kind viewer:(ViewerController *)v tries:(int)tries
{
    __weak ROI *weakROI = roi;
    __weak ViewerController *weakViewer = v;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        ROI *r = weakROI;
        ViewerController *v = weakViewer;
        if (!r || ![self.watched containsObject:r]) return;
        if (!v || ![[ViewerController getDisplayed2DViewers] containsObject:v]) { [self.watched removeObject:r]; return; }
        DCMPix *pix = nil;
        if (![self viewer:v holdsROI:r pix:&pix] || !pix) { [self.watched removeObject:r]; return; }
        BOOL drawing = [r ROImode] == ROI_drawing || [NSEvent pressedMouseButtons] != 0;
        BOOL ready = NO;
        if (!drawing) ready = [kind isEqualToString:MRKindSeed] || ([[r points] count] >= 2 && [r MesureLength:NULL] * 10.0 >= 0.5);
        if (ready) {
            [self.watched removeObject:r];
            if ([kind isEqualToString:MRKindLines]) [self adoptLine:r pix:pix];
            else if ([kind isEqualToString:MRKindSeed]) [self adoptSeed:r pix:pix];
            else if ([kind isEqualToString:MRKindTop]) [self adoptTop:r];
            else if ([kind hasPrefix:@"HD-"]) [self finishHDLine:r kind:kind pix:pix viewer:v];
            else [self finishLine:r kind:kind pix:pix viewer:v];
        } else if (tries < 3000) {
            [self poll:r kind:kind viewer:v tries:tries + 1];
        } else {
            [self.watched removeObject:r];
        }
    });
}

#pragma mark Step 2: pons and midbrain

static MRLine MRLineOf(ROI *line)
{
    MRLine l = {MRPtOf([[line points] objectAtIndex:0]), MRPtOf([[line points] lastObject])};
    return l;
}

static MRPt MRSeedOf(ROI *point)
{
    NSPoint p = [point rect].origin;
    MRPt q = {p.x, p.y};
    return q;
}

// The first line is kept as "MRPI line 1"; the second completes the pair, and the two are named
// by height: the higher is midbrain–pons, the lower pons–medulla.
- (void)adoptLine:(ROI *)line pix:(DCMPix *)pix
{
    ViewerController *v = self.sagViewer;
    ROI *first = nil; DCMPix *firstPix = nil;
    [self findROINamed:[MRNameLinePrefix stringByAppendingString:@"1"] inViewer:v roi:&first pix:&firstPix list:NULL];
    [line setColor:MRColor(255, 255, 0)];
    [line setThickness:1.5];
    [line setDisplayTextualData:NO];        // no length label: the lines are limits, not measurements
    if (!first || firstPix != pix) {
        [self removeROIsNamed:@[[MRNameLinePrefix stringByAppendingString:@"1"]] fromViewer:v];
        [line setName:[MRNameLinePrefix stringByAppendingString:@"1"]];
        [v needsDisplayUpdate];
        [self.armedLabel setStringValue:@"Drawing: line 2 of 2."];
        return;
    }
    MRPlane pl = MRPlaneOfPix(pix);
    MRLine la = MRLineOf(first), lb = MRLineOf(line);
    double za = MRPlaneTo3D(&pl, (MRPt){(la.a.x + la.b.x) / 2, (la.a.y + la.b.y) / 2}).z;
    double zb = MRPlaneTo3D(&pl, (MRPt){(lb.a.x + lb.b.x) / 2, (lb.a.y + lb.b.y) / 2}).z;
    ROI *upperLine = za >= zb ? first : line, *lowerLine = za >= zb ? line : first;
    [upperLine setName:MRNameUpper];
    [lowerLine setName:MRNameLower];
    [v needsDisplayUpdate];
    [self armSeeds:nil];
    [self setStatus:@"Lines set: the higher is midbrain–pons, the lower pons–medulla. Now click a seed in the pons and one in the midbrain."];
}

- (void)adoptTop:(ROI *)line
{
    [self removeROIsNamed:@[MRNameTop] fromViewer:self.sagViewer];
    [line setName:MRNameTop];
    [line setColor:MRColor(255, 255, 160)];
    [line setThickness:1.5];
    [line setDisplayTextualData:NO];
    [self disarm:nil];
    [self.sagViewer needsDisplayUpdate];
    [self growRegions:NO];
}

// The two borders on this image (required) and the optional top line (*hasTop).
- (BOOL)linesOn:(DCMPix *)pix upper:(MRLine *)upper lower:(MRLine *)lower top:(MRLine *)top hasTop:(BOOL *)hasTop
{
    ROI *u = nil, *l = nil, *t = nil;
    DCMPix *pu = nil, *pl = nil, *pt = nil;
    [self findROINamed:MRNameUpper inViewer:self.sagViewer roi:&u pix:&pu list:NULL];
    [self findROINamed:MRNameLower inViewer:self.sagViewer roi:&l pix:&pl list:NULL];
    [self findROINamed:MRNameTop inViewer:self.sagViewer roi:&t pix:&pt list:NULL];
    if (!u || !l || pu != pix || pl != pix) return NO;
    if ([[u points] count] < 2 || [[l points] count] < 2) return NO;
    *upper = MRLineOf(u); *lower = MRLineOf(l);
    *hasTop = t && pt == pix && [[t points] count] >= 2;
    if (*hasTop) *top = MRLineOf(t);
    return YES;
}

- (void)removeROI:(ROI *)roi fromViewer:(ViewerController *)v
{
    for (NSMutableArray *rois in [v roiList:0]) {
        NSUInteger i = [rois indexOfObjectIdenticalTo:roi];
        if (i != NSNotFound) MRRemoveFromListOf(rois, [NSIndexSet indexSetWithIndex:i], v);
    }
    [v needsDisplayUpdate];
}

- (void)adoptSeed:(ROI *)point pix:(DCMPix *)pix
{
    ViewerController *v = self.sagViewer;
    MRLine upper, lower, top;
    BOOL hasTop = NO;
    if (![self linesOn:pix upper:&upper lower:&lower top:&top hasTop:&hasTop]) {
        [self removeROI:point fromViewer:v];
        [self setStatus:@"Draw the 2 lines on this image first (“Draw 2 Lines”), then place the seeds on the same image."];
        NSBeep(); return;
    }
    MRImage im = MRImageOfPix(pix);
    int region = MRClassifySeed(&im, MRSeedOf(point), upper, lower, hasTop ? &top : NULL);
    if (!region) {
        [self removeROI:point fromViewer:v];
        [self setStatus:@"That seed is outside the pons and the midbrain: click between the lines."];
        NSBeep(); return;
    }
    NSString *name = region == 1 ? MRNameSeedPons : MRNameSeedMidbrain;
    [self removeROIsNamed:@[name] fromViewer:v];            // a new click moves the seed
    [point setName:name];
    [point setColor:region == 1 ? MRColor(255, 60, 60) : MRColor(255, 170, 0)];
    [point setDisplayTextualData:NO];
    ROI *other = nil;
    [self findROINamed:region == 1 ? MRNameSeedMidbrain : MRNameSeedPons inViewer:v roi:&other pix:NULL list:NULL];
    if (other) [self disarm:nil];
    else [self.armedLabel setStringValue:region == 1 ? @"Placing seeds: now click inside the midbrain tegmentum." : @"Placing seeds: now click inside the pons."];
    [self growRegions:YES];
}

- (void)updateLevelLabel
{
    [self.levelLabel setStringValue:[NSString stringWithFormat:@"Threshold %.0f %%", [self.levelSlider doubleValue]]];
}

- (void)levelChanged:(id)sender
{
    [[NSUserDefaults standardUserDefaults] setDouble:round([self.levelSlider doubleValue]) forKey:MRKeyLevel];
    [self updateLevelLabel];
    if (self.hasSession) [self growRegions:NO];
}

// A line or a seed moved: grow again once the mouse is released.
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
        [self growRegions:NO];
    });
}

static NSString *MRKeyOf(MRLine l)
{
    return [NSString stringWithFormat:@"%.2f,%.2f,%.2f,%.2f", l.a.x, l.a.y, l.b.x, l.b.y];
}

// Grows the pons and the midbrain from their seeds, limited by the three lines, as brush ROIs.
// force: even if no line, seed or threshold changed since the last time (that would undo the
// user's brush corrections for nothing).
- (void)growRegions:(BOOL)force
{
    ViewerController *v = self.sagViewer;
    if (!v) return;
    ROI *ponsSeed = nil, *midSeed = nil;
    DCMPix *pix = nil, *midPix = nil;
    NSMutableArray *list = nil, *midList = nil;
    [self findROINamed:MRNameSeedPons inViewer:v roi:&ponsSeed pix:&pix list:&list];
    [self findROINamed:MRNameSeedMidbrain inViewer:v roi:&midSeed pix:&midPix list:&midList];
    if (!ponsSeed) { pix = midPix; list = midList; }
    if (!pix || !list || ![pix fImage] || (ponsSeed && midSeed && midPix != pix)) return;
    MRLine upper, lower, top;
    BOOL hasTop = NO;
    if (![self linesOn:pix upper:&upper lower:&lower top:&top hasTop:&hasTop]) return;
    double level = round([self.levelSlider doubleValue]) / 100.0;
    NSString *key = [NSString stringWithFormat:@"%@|%@|%@|%@|%@|%.2f", MRKeyOf(upper), MRKeyOf(lower), hasTop ? MRKeyOf(top) : @"-",
                     ponsSeed ? MRKeyOf((MRLine){MRSeedOf(ponsSeed), MRSeedOf(ponsSeed)}) : @"-",
                     midSeed ? MRKeyOf((MRLine){MRSeedOf(midSeed), MRSeedOf(midSeed)}) : @"-", level];
    if (!force && [key isEqualToString:self.lastGrowKey ?: @""]) return;
    self.lastGrowKey = key;

    MRImage im = MRImageOfPix(pix);
    MRLine limits[3] = {upper, lower, hasTop ? top : lower};
    long w = [pix pwidth], h = [pix pheight];
    unsigned char *mask = (unsigned char *)calloc((size_t)(w * h), 1);
    NSMutableArray *messages = [NSMutableArray array];
    [self removeROIsNamed:@[MRNameFloor] fromViewer:v];
    // Regions on other images (an earlier midsagittal choice) go; those on this image are updated.
    for (NSMutableArray *rois in [v roiList:0]) {
        if (rois == list) continue;
        NSIndexSet *idx = [rois indexesOfObjectsPassingTest:^BOOL(ROI *r, NSUInteger i, BOOL *stop) {
            return [[r name] isEqualToString:MRNamePons] || [[r name] isEqualToString:MRNameMidbrain];
        }];
        MRRemoveFromListOf(rois, idx, v);
    }
    struct { ROI *seed; NSString *name; RGBColor color; NSString *label; } regions[2] = {
        {ponsSeed, MRNamePons, MRColor(255, 60, 60), @"Pons"}, {midSeed, MRNameMidbrain, MRColor(255, 170, 0), @"Midbrain"}};
    for (int i = 0; i < 2; i++) {
        if (!regions[i].seed) continue;
        char msg[200] = "";
        double thr = 0;
        // The lines limit only alongside themselves (and 3 mm past their ends): extended, the
        // midbrain–pons line would cut through the front of the pons beyond the pontine notch.
        long n = MRGrowLimited(&im, MRSeedOf(regions[i].seed), limits, hasTop ? 3 : 2, MRLineReach, level, mask, &thr, msg, (int)sizeof msg);
        if (n <= 0) memset(mask, 0, (size_t)(w * h));             // removes the old region
        [self putMask:mask named:regions[i].name color:regions[i].color pix:pix list:list];
        if (n <= 0) { [messages addObject:[NSString stringWithFormat:@"%@: %@", regions[i].label, [NSString stringWithUTF8String:msg] ?: @""]]; continue; }
        double area = n * im.sx * im.sy;
        if (i == 0 && (area < 250 || area > 1100)) [messages addObject:[NSString stringWithFormat:@"Pons area %.0f mm² is unusual: check it.", area]];
        if (i == 1 && (area < 40 || area > 300)) [messages addObject:[NSString stringWithFormat:@"Midbrain area %.0f mm² is unusual: check it and the top line.", area]];
        if (i == 0) {
            MRLine fl;
            if (MRFloorFromPons(&im, mask, upper, lower, hasTop ? &top : NULL, &fl)) {
                MRPt f[2] = {fl.a, fl.b};
                ROI *fr = [self newROI:tMesure pix:pix viewer:v name:MRNameFloor color:MRColor(60, 140, 255)];
                [fr setPoints:MRPointsArray(f, 2)];
                [fr setDisplayTextualData:NO];
                [list addObject:fr];
            }
        }
    }
    free(mask);
    self.undoPons = self.undoMidbrain = nil;       // the regions were replaced: nothing to undo
    [v needsDisplayUpdate];
    NSString *extra = [messages count] ? [[messages componentsJoinedByString:@" "] stringByAppendingString:@" "] : @"";
    if (ponsSeed && midSeed)
        [self setStatus:[NSString stringWithFormat:@"%@Pons (red) and midbrain (orange) grown between the lines at a threshold of %.0f %%. "
                         @"If the midbrain includes the tectal plate or a mammillary body, raise the threshold until they drop out. "
                         @"Move a line, a seed or the slider to grow them again; correct small errors with the Eraser "
                         @"(they are kept until the next growing). The blue line is the floor of the fourth ventricle. Next: “Draw MCP”.",
                         extra, level * 100]];
    else [self setStatus:[NSString stringWithFormat:@"%@Now click a seed in the %@.", extra, ponsSeed ? @"midbrain" : @"pons"]];
    if ([messages count]) NSBeep();
    [self scheduleResults];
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

#pragma mark Eraser

// Distance (mm) from a point to the nearest pixel of a mask, if within maxMM; else INFINITY.
static double MRDistanceToMask(const unsigned char *mask, long w, long h, MRPt p, double sx, double sy, double maxMM)
{
    long rx = (long)ceil(maxMM / sx) + 1, ry = (long)ceil(maxMM / sy) + 1;
    long cx = (long)floor(p.x), cy = (long)floor(p.y);
    double best = INFINITY;
    for (long y = cy - ry; y <= cy + ry; y++)
        for (long x = cx - rx; x <= cx + rx; x++) {
            if (x < 0 || y < 0 || x >= w || y >= h || !mask[y * w + x]) continue;
            double d = hypot((x + 0.5 - p.x) * sx, (y + 0.5 - p.y) * sy);
            if (d <= maxMM && d < best) best = d;
        }
    return best;
}

// Puts a full-image mask into an existing brush ROI without replacing the ROI object, if every
// pixel of the mask lies inside the ROI's texture box (always true after erasing). The texture
// keeps its size and position; the viewer frees the old one. NO if it does not fit or is empty.
static BOOL MRUpdateBrushInPlace(ROI *r, const unsigned char *mask, long w, long h)
{
    int tw = [r textureWidth], th = [r textureHeight], ox = [r textureUpLeftCornerX], oy = [r textureUpLeftCornerY];
    if (!r || [r type] != tPlain || tw <= 0 || th <= 0 || ![r textureBuffer]) return NO;
    long any = 0;
    for (long p = 0; p < w * h; p++) {
        if (!mask[p]) continue;
        long x = p % w, y = p / w;
        if (x < ox || y < oy || x >= ox + tw || y >= oy + th) return NO;
        any = 1;
    }
    if (!any) return NO;
    unsigned char *t = (unsigned char *)malloc((size_t)tw * (size_t)th);
    if (!t) return NO;
    for (int y = 0; y < th; y++)
        for (int x = 0; x < tw; x++) {
            long X = x + ox, Y = y + oy;
            t[y * tw + x] = (X < w && Y < h && mask[Y * w + X]) ? 255 : 0;
        }
    [r setTexture:t width:tw height:th];   // takes ownership of t
    return YES;
}

// A brush ROI of the mask (w·h bytes, nonzero inside), for this image; nil if the mask is empty.
- (ROI *)brushFromMask:(const unsigned char *)mask pix:(DCMPix *)pix name:(NSString *)name color:(RGBColor)color
{
    long w = [pix pwidth], h = [pix pheight], any = 0;
    unsigned char *tex = (unsigned char *)malloc((size_t)(w * h));
    for (long p = 0; p < w * h; p++) { tex[p] = mask[p] ? 255 : 0; any |= mask[p]; }
    ROI *r = nil;
    if (any)
        r = [[ROI alloc] initWithTexture:tex textWidth:(int)w textHeight:(int)h textName:name
                               positionX:0 positionY:0 spacingX:[pix pixelSpacingX] spacingY:[pix pixelSpacingY]
                             imageOrigin:NSMakePoint([pix originX], [pix originY])];
    free(tex);
    if (!r) return nil;
    [r setPix:pix];
    [r setCurView:[self.sagViewer imageView]];
    [r setName:name];
    [r setColor:color];
    [r setOpacity:0.45];
    [r setDisplayTextualData:NO];          // the areas are in the panel
    return r;
}

// The full-image mask of a brush ROI (its texture may cover only part of the image).
static void MRMaskFromBrush(ROI *r, unsigned char *mask, long w, long h)
{
    unsigned char *t = [r textureBuffer];
    int tw = [r textureWidth], th = [r textureHeight], ox = [r textureUpLeftCornerX], oy = [r textureUpLeftCornerY];
    if (!t || tw <= 0 || th <= 0) return;
    for (int y = 0; y < th; y++)
        for (int x = 0; x < tw; x++) {
            if (!t[y * tw + x]) continue;
            long X = x + ox, Y = y + oy;
            if (X >= 0 && Y >= 0 && X < w && Y < h) mask[Y * w + X] = 1;
        }
}

- (void)toggleEraser:(id)sender { [self togglePaint:@"eraser"]; }
- (void)toggleBrush:(id)sender { [self togglePaint:@"brush"]; }

// The Brush adds pixels to the region where its stroke starts, never past that region's lines;
// the Eraser removes pixels from both regions. Clicking the active one again stops it.
- (void)togglePaint:(NSString *)mode
{
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateToolButtons]; });
    if (self.eraserMonitor && [self.paintMode isEqualToString:mode]) { [self stopEraser]; return; }
    if (!self.eraserMonitor) {
        if (![self needSession]) { [self updateToolButtons]; return; }
        [self disarm:nil];
        __weak NDGController *weakSelf = self;
        self.eraserMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp
                                                                   handler:^NSEvent *(NSEvent *e) { return [weakSelf eraserEvent:e]; }];
    }
    self.paintMode = mode;
    [self.sagViewer setROIToolTag:tWL];                    // no ROI tool under the brush or eraser
    [self updateToolButtons];
    [[self.sagViewer window] makeKeyAndOrderFront:nil];
    [self.armedLabel setStringValue:[mode isEqualToString:@"brush"]
        ? @"Painting: start next to the pons or the midbrain and drag to add pixels to it (never across a line or into the other region). Click “Brush” again to stop."
        : @"Erasing: drag over the pons or midbrain on the midsagittal image to remove pixels. Click “Eraser” again to stop."];
}

- (void)stopEraser
{
    if (self.eraserMonitor) [NSEvent removeMonitor:self.eraserMonitor];
    self.eraserMonitor = nil;
    if (self.stroking) [self rebuildErasedROIs];
    self.stroking = NO;
    [self updateToolButtons];
    if ([[self.armedLabel stringValue] hasPrefix:@"Erasing"] || [[self.armedLabel stringValue] hasPrefix:@"Painting"]) [self.armedLabel setStringValue:@""];
}

- (NSEvent *)eraserEvent:(NSEvent *)e
{
    ViewerController *v = self.sagViewer;
    DCMView *view = [v imageView];
    if (!v || !view || [e window] != [view window]) return e;
    NSPoint vp = [view convertPoint:[e locationInWindow] fromView:nil];
    NSPoint ip = [view ConvertFromNSView2GL:vp];
    if ([e type] == NSEventTypeLeftMouseDown) {
        if (!NSPointInRect(vp, [view bounds]) || ![self beginStrokeAt:ip]) return e;
    }
    if (!self.stroking) return e;
    [self eraseFrom:[e type] == NSEventTypeLeftMouseDown ? ip : self.lastErasePoint to:ip];
    self.lastErasePoint = ip;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if ([e type] == NSEventTypeLeftMouseUp) {
        self.stroking = NO;
        [self rebuildErasedROIs];
    } else if (now - self.lastEraseRebuild > 0.05) {
        self.lastEraseRebuild = now;
        [self rebuildErasedROIs];
    }
    return nil;   // the viewer does not see the brush's or eraser's clicks
}

// Starts a stroke on the current image: the eraser needs a grown region there; the brush needs
// the 2 lines there and a start next to a region (or between the lines), which picks the region it paints.
- (BOOL)beginStrokeAt:(NSPoint)start
{
    BOOL brush = [self.paintMode isEqualToString:@"brush"];
    ViewerController *v = self.sagViewer;
    long cur = [[v imageView] curImage];
    NSArray *perSlice = [v roiList:0], *pixList = [v pixList:0];
    if (cur < 0 || cur >= (long)[perSlice count] || cur >= (long)[pixList count]) return NO;
    DCMPix *pix = [pixList objectAtIndex:(NSUInteger)cur];
    long w = [pix pwidth], h = [pix pheight];
    NSMutableData *pons = [NSMutableData dataWithLength:(NSUInteger)(w * h)], *mid = [NSMutableData dataWithLength:(NSUInteger)(w * h)];
    BOOL found = NO;
    for (ROI *r in [perSlice objectAtIndex:(NSUInteger)cur]) {
        if ([r type] != tPlain) continue;
        if ([[r name] isEqualToString:MRNamePons]) { MRMaskFromBrush(r, [pons mutableBytes], w, h); found = YES; }
        else if ([[r name] isEqualToString:MRNameMidbrain]) { MRMaskFromBrush(r, [mid mutableBytes], w, h); found = YES; }
    }
    if (brush) {
        if (![self linesOn:pix upper:&_paintUpper lower:&_paintLower top:&_paintTop hasTop:&_paintHasTop]) {
            [self setStatus:@"The brush works on the image with the 2 lines: scroll to it."];
            return NO;
        }
        MRImage im = MRImageOfPix(pix);
        MRPt p0 = {start.x, start.y};
        self.paintStart = start;
        // The region next to the start of the stroke (within 5 mm), else the one the lines say.
        double dp = MRDistanceToMask([pons bytes], w, h, p0, im.sx, im.sy, 5.0);
        double dm = MRDistanceToMask([mid bytes], w, h, p0, im.sx, im.sy, 5.0);
        if (isfinite(dp) || isfinite(dm)) self.paintRegion = (isfinite(dp) && (!isfinite(dm) || dp <= dm)) ? 1 : 2;
        else self.paintRegion = MRClassifySeed(&im, p0, _paintUpper, _paintLower, _paintHasTop ? &_paintTop : NULL);
        if (!self.paintRegion) {
            [self setStatus:@"Start the brush stroke in or next to the pons or the midbrain."];
            return NO;
        }
        // The painted region's ROI gets a texture covering the whole image once, so that the
        // stroke can then update it in place however far it reaches.
        NSMutableArray *list = [perSlice objectAtIndex:(NSUInteger)cur];
        if (self.paintRegion == 1) [self replaceFull:[pons bytes] named:MRNamePons color:MRColor(255, 60, 60) pix:pix list:list];
        else [self replaceFull:[mid bytes] named:MRNameMidbrain color:MRColor(255, 170, 0) pix:pix list:list];
    } else if (!found) {
        [self setStatus:@"Nothing to erase on this image: the eraser works on the grown pons and midbrain of the midsagittal image."];
        return NO;
    }
    self.erasePix = pix;
    self.ponsMask = pons;
    self.midbrainMask = mid;
    self.undoPons = [pons copy];
    self.undoMidbrain = [mid copy];
    self.undoPix = pix;
    self.stroking = YES;
    self.lastEraseRebuild = 0;
    return YES;
}

- (void)eraseFrom:(NSPoint)a to:(NSPoint)b
{
    DCMPix *pix = self.erasePix;
    long w = [pix pwidth], h = [pix pheight];
    double sx = [pix pixelSpacingX] > 0 ? [pix pixelSpacingX] : 1, sy = [pix pixelSpacingY] > 0 ? [pix pixelSpacingY] : 1;
    double rmm = (double)MAX(1, [[NSUserDefaults standardUserDefaults] integerForKey:MRKeyEraser]);
    double len = hypot((b.x - a.x) * sx, (b.y - a.y) * sy);
    int steps = MAX(1, (int)ceil(len / (0.3 * MIN(sx, sy))));
    unsigned char *m1 = [self.ponsMask mutableBytes], *m2 = [self.midbrainMask mutableBytes];
    long rx = (long)ceil(rmm / sx) + 1, ry = (long)ceil(rmm / sy) + 1;
    BOOL brush = [self.paintMode isEqualToString:@"brush"];
    int region = self.paintRegion;
    unsigned char *target = region == 1 ? m1 : m2, *other = region == 1 ? m2 : m1;
    MRImage im = MRImageOfPix(pix);
    MRLine lines[3] = {_paintUpper, _paintLower, _paintTop};
    // The allowed side of each line is the region's own: for the pons, the side of the upper
    // line facing the lower one and the sides of the lower and top lines facing the upper one;
    // for the midbrain, the side of the upper line facing the top line, and so on.
    MRPt mu = {(_paintUpper.a.x + _paintUpper.b.x) / 2, (_paintUpper.a.y + _paintUpper.b.y) / 2};
    MRPt ml = {(_paintLower.a.x + _paintLower.b.x) / 2, (_paintLower.a.y + _paintLower.b.y) / 2};
    int nLines = _paintHasTop ? 3 : 2;
    int ref[3] = {region == 1 ? MRSegmentSide(&im, _paintUpper, -1, ml) : -MRSegmentSide(&im, _paintUpper, -1, ml),
                  MRSegmentSide(&im, _paintLower, -1, mu),
                  _paintHasTop ? MRSegmentSide(&im, _paintTop, -1, mu) : 0};
    for (int i = 0; i <= steps; i++) {
        double t = (double)i / steps, cx = a.x + (b.x - a.x) * t, cy = a.y + (b.y - a.y) * t;
        for (long y = (long)floor(cy) - ry; y <= (long)floor(cy) + ry; y++)
            for (long x = (long)floor(cx) - rx; x <= (long)floor(cx) + rx; x++) {
                if (x < 0 || y < 0 || x >= w || y >= h) continue;
                if (hypot((x + 0.5 - cx) * sx, (y + 0.5 - cy) * sy) > rmm) continue;
                if (brush) {
                    // Not into the other region, and not to the wrong side of a line alongside it.
                    if (target[y * w + x] || other[y * w + x]) continue;
                    MRPt q = {x + 0.5, y + 0.5};
                    BOOL ok = YES;
                    for (int k = 0; k < nLines && ok; k++) {
                        int sq = MRSegmentSide(&im, lines[k], MRLineReach, q);
                        if (sq != 0 && sq != ref[k]) ok = NO;
                    }
                    if (ok) target[y * w + x] = 1;
                } else {
                    m1[y * w + x] = 0;
                    m2[y * w + x] = 0;
                }
            }
    }
}

// Replaces the pons and midbrain brush ROIs of the erased image with the masks.
- (void)rebuildErasedROIs
{
    [self replaceRegionsOn:self.erasePix pons:[self.ponsMask bytes] midbrain:[self.midbrainMask bytes]];
}

- (void)replaceRegionsOn:(DCMPix *)pix pons:(const unsigned char *)pons midbrain:(const unsigned char *)mid
{
    ViewerController *v = self.sagViewer;
    if (!v || !pix || !pons || !mid) return;
    NSUInteger s = [[v pixList:0] indexOfObjectIdenticalTo:pix];
    NSArray *perSlice = [v roiList:0];
    if (s == NSNotFound || s >= [perSlice count]) return;
    NSMutableArray *list = [perSlice objectAtIndex:s];
    [self putMask:pons named:MRNamePons color:MRColor(255, 60, 60) pix:pix list:list];
    [self putMask:mid named:MRNameMidbrain color:MRColor(255, 170, 0) pix:pix list:list];
    [v needsDisplayUpdate];
    [self scheduleResults];
}

// Replaces the region's ROI with one whose texture covers the whole image (once, at the start of a
// brush stroke); nothing if the region is empty and has no ROI.
- (void)replaceFull:(const unsigned char *)mask named:(NSString *)name color:(RGBColor)color pix:(DCMPix *)pix list:(NSMutableArray *)list
{
    NSIndexSet *old = [list indexesOfObjectsPassingTest:^BOOL(ROI *r, NSUInteger i, BOOL *stop) {
        return [[r name] isEqualToString:name] && ([r type] == tPlain || [r type] == tCPolygon);
    }];
    long w = [pix pwidth], h = [pix pheight];
    unsigned char *full = (unsigned char *)calloc((size_t)(w * h), 1);
    memcpy(full, mask, (size_t)(w * h));
    full[0] = 1;                                   // never empty: one corner pixel, taken out below
    ROI *r = [self brushFromMask:full pix:pix name:name color:color];
    free(full);
    if (!r) return;
    unsigned char *t = (unsigned char *)malloc((size_t)(w * h));
    for (long p = 0; p < w * h; p++) t[p] = mask[p] ? 255 : 0;
    [r setTexture:t width:(int)w height:(int)h];   // full-size texture at (0, 0); takes ownership of t
    MRRemoveFromListOf(list, old, self.sagViewer);
    [list addObject:r];
}

// The region's brush ROI on this image shows the mask: updated in place when possible (no ROI is
// removed under the mouse), else replaced; removed when the mask is empty.
- (void)putMask:(const unsigned char *)mask named:(NSString *)name color:(RGBColor)color pix:(DCMPix *)pix list:(NSMutableArray *)list
{
    long w = [pix pwidth], h = [pix pheight];
    NSIndexSet *old = [list indexesOfObjectsPassingTest:^BOOL(ROI *r, NSUInteger i, BOOL *stop) {
        return [[r name] isEqualToString:name] && ([r type] == tPlain || [r type] == tCPolygon);
    }];
    if ([old count] == 1) {
        ROI *r = [list objectAtIndex:[old firstIndex]];
        if (MRUpdateBrushInPlace(r, mask, w, h)) {
            [[NSNotificationCenter defaultCenter] postNotificationName:OsirixROIChangeNotification object:r userInfo:nil];
            return;
        }
    }
    MRRemoveFromListOf(list, old, self.sagViewer);
    ROI *r = [self brushFromMask:mask pix:pix name:name color:color];
    if (r) [list addObject:r];
}

- (void)undoErase:(id)sender
{
    if (!self.undoPons || !self.undoMidbrain || !self.undoPix || self.stroking) { NSBeep(); return; }
    self.ponsMask = [self.undoPons mutableCopy];
    self.midbrainMask = [self.undoMidbrain mutableCopy];
    self.erasePix = self.undoPix;
    [self replaceRegionsOn:self.undoPix pons:[self.undoPons bytes] midbrain:[self.undoMidbrain bytes]];
    self.undoPons = self.undoMidbrain = nil;
    [self setStatus:@"Last brush or eraser stroke undone."];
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
                if (i != NSNotFound) MRRemoveFromListOf(rois, [NSIndexSet indexSetWithIndex:i], v);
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
        [self collectHD];
        [self updateHDResults];
    });
}

- (void)collectMeasures
{
    NSMutableDictionary *sums = [NSMutableDictionary dictionary], *counts = [NSMutableDictionary dictionary];
    double pons = NAN, midbrain = NAN, fh = NAN;
    NSArray *displayed = [ViewerController getDisplayed2DViewers];
    for (ViewerController *v in @[self.sagViewer ?: [NSNull null], self.scpViewer ?: [NSNull null], self.axViewer ?: [NSNull null]]) {
        // A viewer that is closing is left alone: its ROIs are being freed.
        if (![v isKindOfClass:[ViewerController class]] || ![displayed containsObject:v]) continue;
        for (NSArray *rois in [v roiList:0])
            for (ROI *r in rois) {
                NSString *name = [r name];
                if (![name hasPrefix:@"MRPI "]) continue;
                BOOL area = [r type] == tCPolygon || [r type] == tPlain;
                if ([name isEqualToString:MRNamePons] && area) pons = [r roiArea] * 100.0;
                else if ([name isEqualToString:MRNameMidbrain] && area) midbrain = [r roiArea] * 100.0;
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

#pragma mark Huntington tab: results

// FH, CC and IT from the Huntington viewer: the lines of the image holding most of them.
- (void)collectHD
{
    NSMutableDictionary *hd = [NSMutableDictionary dictionary];
    ViewerController *v = self.hdViewer;
    if (v && [[ViewerController getDisplayed2DViewers] containsObject:v]) {
        NSArray *perSlice = [v roiList:0];
        NSMutableDictionary *where = [NSMutableDictionary dictionary];
        for (NSUInteger sl = 0; sl < [perSlice count]; sl++)
            for (ROI *r in [perSlice objectAtIndex:sl]) {
                NSString *name = [r name];
                if (![name hasPrefix:@"HD "] || [r type] != tMesure || [[r points] count] < 2) continue;
                double mm = [r MesureLength:NULL] * 10.0;
                if (!(mm > 0)) continue;
                hd[name] = @(mm);
                where[name] = @(sl);
            }
        NSSet *slices = [NSSet setWithArray:[where allValues]];
        hd[@"sameImage"] = @([slices count] <= 1);
    }
    self.hd = hd;
}

static double NDRatio(NSNumber *a, NSNumber *b) { return (a && b && [b doubleValue] > 0) ? [a doubleValue] / [b doubleValue] : NAN; }

- (void)updateHDResults
{
    double fh = self.hd[NDNameHDFH] ? [self.hd[NDNameHDFH] doubleValue] : NAN;
    double cc = self.hd[NDNameHDCC] ? [self.hd[NDNameHDCC] doubleValue] : NAN;
    double it = self.hd[NDNameHDIT] ? [self.hd[NDNameHDIT] doubleValue] : NAN;
    double r1 = NDRatio(self.hd[NDNameHDFH], self.hd[NDNameHDCC]), r2 = NDRatio(self.hd[NDNameHDCC], self.hd[NDNameHDIT]);
    NSString *(^flag)(double, double, double) = ^NSString *(double x, double lo, double hi) {
        if (!isfinite(x)) return @"";
        if (x < lo) return @"  BELOW the normal range";
        if (x > hi) return @"  ABOVE the normal range";
        return @"  (normal range)";
    };
    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"FH  frontal horns       %@ mm\n", MRFormat(fh, 1, NO)];
    [s appendFormat:@"CC  intercaudate        %@ mm\n", MRFormat(cc, 1, NO)];
    [s appendFormat:@"IT  inner table         %@ mm\n", MRFormat(it, 1, NO)];
    [s appendFormat:@"FH/CC  %@   normal 2.2–2.6%@\n", MRFormat(r1, 2, NO), flag(r1, 2.2, 2.6)];
    [s appendFormat:@"CC/IT  %@  normal 0.09–0.12%@", MRFormat(r2, 3, NO), flag(r2, 0.09, 0.12)];
    if (self.hd[@"sameImage"] && ![self.hd[@"sameImage"] boolValue])
        [s appendString:@"\nNote: the lines are not all on the same image."];
    [self.hdResultsField setStringValue:s];
}

- (NSString *)hdReportText
{
    BOOL ru = [[NSUserDefaults standardUserDefaults] integerForKey:MRKeyLanguage] == 0;
    NSNumber *fh = self.hd[NDNameHDFH], *cc = self.hd[NDNameHDCC], *it = self.hd[NDNameHDIT];
    if (!fh || !cc) return nil;
    double r1 = NDRatio(fh, cc), r2 = NDRatio(cc, it);
    NSString *(^cmp)(double, double, double) = ^NSString *(double x, double lo, double hi) {
        if (ru) return x < lo ? @"ниже нормы" : x > hi ? @"выше нормы" : @"в пределах нормы";
        return x < lo ? @"below the normal range" : x > hi ? @"above the normal range" : @"within the normal range";
    };
    NSMutableString *s = [NSMutableString string];
    if (ru) {
        [s appendFormat:@"Ширина передних рогов боковых желудочков (FH) %@ мм, расстояние между головками хвостатых ядер (CC) %@ мм",
         MRFormat([fh doubleValue], 1, YES), MRFormat([cc doubleValue], 1, YES)];
        if (it) [s appendFormat:@", расстояние между внутренними пластинками костей свода черепа (IT) %@ мм", MRFormat([it doubleValue], 1, YES)];
        [s appendFormat:@". Индекс FH/CC = %@ (%@; норма 2,2–2,6)", MRFormat(r1, 2, YES), cmp(r1, 2.2, 2.6)];
        if (isfinite(r2)) [s appendFormat:@", индекс CC/IT = %@ (%@; норма 0,09–0,12)", MRFormat(r2, 3, YES), cmp(r2, 0.09, 0.12)];
        [s appendString:@"."];
    } else {
        [s appendFormat:@"Frontal horn width (FH) %@ mm, intercaudate distance (CC) %@ mm",
         MRFormat([fh doubleValue], 1, NO), MRFormat([cc doubleValue], 1, NO)];
        if (it) [s appendFormat:@", inner table width (IT) %@ mm", MRFormat([it doubleValue], 1, NO)];
        [s appendFormat:@". FH/CC ratio %@ (%@; normal 2.2–2.6)", MRFormat(r1, 2, NO), cmp(r1, 2.2, 2.6)];
        if (isfinite(r2)) [s appendFormat:@", CC/IT ratio %@ (%@; normal 0.09–0.12)", MRFormat(r2, 3, NO), cmp(r2, 0.09, 0.12)];
        [s appendString:@"."];
    }
    return s;
}

- (void)copyHDReport:(id)sender
{
    [self collectHD];
    [self updateHDResults];
    NSString *text = [self hdReportText];
    if (!text) { [self.hdStatusLabel setStringValue:@"Draw at least FH and CC first."]; NSBeep(); return; }
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    [pb setString:text forType:NSPasteboardTypeString];
    [self.hdStatusLabel setStringValue:@"Report copied to the clipboard."];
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

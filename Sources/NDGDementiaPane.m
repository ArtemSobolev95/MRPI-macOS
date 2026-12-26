//
//  NDGDementiaPane.m — Neurodegeneration plugin for IsiX DICOM Viewer and Horos
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
//  Compiled with ARC.
//

#import "NDGDementiaPane.h"

static NSString *const NDKeyScale = @"NeurodegenerationDementiaScale";
static NSString *const NDKeyRegion = @"NeurodegenerationKippsRegion";    // region whose reference images are shown
static NSString *const NDKeyLanguage = @"MRPIReportLanguage";     // shared with the other tabs: 0 Russian, 1 English

NSImage *NDGReferenceImage(NSString *name)
{
    NSString *dir = [[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject]
                     stringByAppendingPathComponent:@"Neurodegeneration/References"];
    for (NSString *ext in @[@"png", @"jpg", @"jpeg"]) {
        NSString *path = [dir stringByAppendingPathComponent:[name stringByAppendingPathExtension:ext]];
        if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
            NSImage *im = [[NSImage alloc] initWithContentsOfFile:path];
            if (im) return im;
        }
    }
    NSBundle *b = [NSBundle bundleForClass:[NDGDementiaPane class]];
    NSString *path = [b pathForResource:name ofType:@"png"];
    return path ? [[NSImage alloc] initWithContentsOfFile:path] : nil;
}

#pragma mark - Clickable image

@interface NDGImageView : NSImageView
@property (weak) id clickTarget;
@property (assign) SEL clickAction;
@end

@implementation NDGImageView
- (void)mouseDown:(NSEvent *)event
{
    if (self.clickTarget && self.clickAction) [NSApp sendAction:self.clickAction to:self.clickTarget from:self];
}
- (void)resetCursorRects { [self addCursorRect:[self bounds] cursor:[NSCursor pointingHandCursor]]; }
@end

#pragma mark - Scales

// One rated item: a side or a region of a scale.
typedef struct { const char *key, *en, *ru; int max; } NDItem;

typedef struct {
    const char *key;            // MTA, ERICA, PA, GCA, KIPPS
    const char *segment;        // tab title
    const char *title;
    const char *image;          // reference image resource
    const char *how;            // how to rate
    const char *grades;
    const char *cutoff;         // interpretation
    const char *source;         // image source and licence
    NDItem items[6];
    int nItems;
} NDScale;

static const NDScale NDScales[] = {
    {"MTA", "MTA", "Medial temporal lobe atrophy (MTA), Scheltens et al. 1992",
     "ref-mta",
     "Coronal T1, perpendicular to the long axis of the hippocampus, through the hippocampal body at the level of the "
     "anterior pons. Each side is rated separately.",
     "0  no CSF around the hippocampus: choroid fissure, temporal horn and hippocampal height normal\n"
     "1  widened choroid fissure only\n"
     "2  also a widened temporal horn and slight loss of hippocampal height\n"
     "3  moderate loss of hippocampal volume (height)\n"
     "4  severe loss of hippocampal volume",
     "Abnormal: ≥ 2 under 75 years, ≥ 3 at 75 or older (each side).",
     "Images: Velickaite V et al., Eur Radiol 2018;28(4):1739–47, Fig. 1 (CC BY 4.0). Click to enlarge.",
     {{"R", "right", "справа", 4}, {"L", "left", "слева", 4}}, 2},
    {"ERICA", "ERICA", "Entorhinal cortex atrophy (ERICA), Enkirch et al. 2018",
     "ref-erica",
     "Coronal T1, perpendicular to the hippocampus, from the uncus–amygdala level back to the hippocampal head: the "
     "entorhinal cortex and parahippocampal gyrus above the tentorium. Each side is rated separately.",
     "0  normal volume of the entorhinal cortex and parahippocampal gyrus\n"
     "1  mild atrophy, widened collateral sulcus\n"
     "2  moderate atrophy: the entorhinal cortex moves away from the tentorium (“tentorial cleft”)\n"
     "3  severe atrophy, wide separation from the tentorium",
     "ERICA ≥ 2 suggests Alzheimer's disease (Enkirch et al., Radiology 2018).",
     "Images: Montenegro MLV et al., Arq Neuropsiquiatr 2026;84(11), Fig. 2 (CC BY). Click to enlarge.",
     {{"R", "right", "справа", 3}, {"L", "left", "слева", 3}}, 2},
    {"PA", "Koedam (PA)", "Posterior atrophy (PA), Koedam et al. 2011",
     "ref-koedam",
     "Sagittal, axial and coronal images: posterior cingulate sulcus (PCS), parieto-occipital sulcus (POS), precuneus "
     "(PRE) and parietal cortex (PAR). Each side is rated separately.",
     "0  closed posterior cingulate and parieto-occipital sulci, no atrophy\n"
     "1  mild widening of these sulci, mild atrophy of the parietal lobes and precuneus\n"
     "2  substantial widening of the sulci, substantial atrophy of the parietal lobes and precuneus\n"
     "3  end-stage: evident widening of both sulci, knife-blade atrophy of the parietal lobes and precuneus",
     "In the original study a mean score > 1 was counted as abnormal.",
     "Images: Koedam ELGE et al., Eur Radiol 2011;21(12):2618–25, Fig. 1, rearranged (CC BY-NC). Click to enlarge.",
     {{"R", "right", "справа", 3}, {"L", "left", "слева", 3}}, 2},
    {"GCA", "GCA", "Global cortical atrophy (GCA), Pasquier et al. 1996",
     "ref-gca",
     "Axial images (FLAIR or T1), the whole cortex: the width of the sulci and the volume of the gyri. "
     "The examples show the frontal subscale (GCA-F); the global score uses the same grades.",
     "0  no cortical atrophy\n"
     "1  mild: opening of the sulci\n"
     "2  moderate: volume loss of the gyri\n"
     "3  severe: knife-blade atrophy",
     "Interpret against age: grade 1 is common in older people; ≥ 2 is definite atrophy.",
     "Images: Mårtensson G et al., NeuroImage Clin 2019;23:101872, Fig. 1 (CC BY 4.0). Click to enlarge.",
     {{"G", "global", "общая", 3}}, 1},
    {"KIPPS", "Kipps", "Lobar atrophy in frontotemporal dementia, Kipps et al. 2007",
     "ref-kipps",
     "", "",                    // per region, see NDKippsRegions
     "Controls were rated 0–1 in every region; 2–4 is atrophy.",
     "",
     {{"FR", "frontal right", "лобная доля справа", 4}, {"FL", "frontal left", "лобная доля слева", 4},
      {"ATR", "anterior temporal right", "передние отделы височной доли справа", 4},
      {"ATL", "anterior temporal left", "передние отделы височной доли слева", 4},
      {"PTR", "posterior temporal right", "задние отделы височной доли справа", 4},
      {"PTL", "posterior temporal left", "задние отделы височной доли слева", 4}}, 6},
};
static const int NDScaleCount = (int)(sizeof(NDScales) / sizeof(NDScales[0]));

// Kipps: every region has its own slice, grades and reference images.
typedef struct { const char *segment, *image, *how, *grades, *source; } NDRegion;

static const NDRegion NDKippsRegions[] = {
    {"Frontal", "ref-kipps-frontal",
     "Coronal T1, slice I: the last slice through the temporal pole before the temporal stem joins the frontal and "
     "temporal lobes. The lower row (orbital cortex) is further forward, where the temporal pole first appears. "
     "Each side is rated separately.",
     "0  normal\n"
     "1  mild orbital or superomedial atrophy\n"
     "2  definite sulcal widening or flattened basal ganglia\n"
     "3  severe: white matter reduced, basal ganglia concave\n"
     "4  cortex a ribbon",
     "Images: Go C et al., Dement Neuropsychol 2012;6(1):12–17, Fig. 1 (CC BY 4.0), rated with the related scale of "
     "Davies et al. 2009, which grades the frontal regions separately. Click to enlarge."},
    {"Anterior temporal", "ref-kipps",
     "Coronal T1, slice I: the last slice through the temporal pole before the temporal stem joins the frontal and "
     "temporal lobes. Each side is rated separately.",
     "0  normal\n"
     "1  slight sulcal prominence\n"
     "2  sulci definitely widened\n"
     "3  gyri ribbon-like\n"
     "4  temporal pole a thin line or absent",
     "Images: rating protocol of Harper L et al., Brain 2016;139(4):1211–25, supplementary material (CC BY 4.0). "
     "Click to enlarge."},
    {"Posterior temporal", "ref-kipps-posterior",
     "Coronal T1, slice II: the slice that shows the lateral geniculate nuclei best. Each side is rated separately.",
     "0  normal\n"
     "1  temporal horn a rim around the hippocampus\n"
     "2  temporal horn dilated, hippocampus slightly small\n"
     "3  small hippocampus in a large temporal horn\n"
     "4  extreme atrophy",
     "Images: not Kipps' own examples (not openly licensed) but patients with the same MTA grade, at the hippocampal body: "
     "0–3 Velickaite V et al., Eur Radiol 2018;28(4):1739–47, Fig. 1; 4 Molinder A et al., BMC Neurol 2021;21:289, "
     "Fig. 1d (both CC BY 4.0). Click to enlarge."},
};
static const int NDRegionCount = (int)(sizeof(NDKippsRegions) / sizeof(NDKippsRegions[0]));

static NSString *S(const char *c) { return c ? [NSString stringWithUTF8String:c] : @""; }

static NSTextField *NDLabel(NSString *s, CGFloat width)
{
    NSTextField *f = [NSTextField wrappingLabelWithString:s];
    [f setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [f setPreferredMaxLayoutWidth:width];
    return f;
}

static NSStackView *NDRow(NSArray *views)
{
    NSStackView *s = [NSStackView stackViewWithViews:views];
    [s setOrientation:NSUserInterfaceLayoutOrientationHorizontal];
    [s setSpacing:6];
    return s;
}

@interface NDGDementiaPane ()
@property (assign) CGFloat width, textWidth;
@property (strong) NSStackView *stack;
@property (strong) NSSegmentedControl *scaleControl, *regionControl;
@property (strong) NDGImageView *imageView;
@property (strong) NSLayoutConstraint *imageHeight;
@property (strong) NSTextField *titleLabel, *howLabel, *gradesLabel, *cutoffLabel, *sourceLabel, *resultsField, *statusLabel;
@property (strong) NSTextField *ageField;
@property (strong) NSStackView *scoreBox;
@property (strong) NSMutableDictionary *scores;      // "MTA.R" -> @2
@property (copy) NSString *studyUID;
@property (strong) NSPanel *zoomPanel;
@end

@implementation NDGDementiaPane

- (instancetype)initWithWidth:(CGFloat)width textWidth:(CGFloat)textWidth
{
    if ((self = [super init])) {
        _width = width;
        _textWidth = textWidth;
        _scores = [NSMutableDictionary dictionary];
        [[NSUserDefaults standardUserDefaults] registerDefaults:@{NDKeyScale: @0, NDKeyRegion: @0}];
        [self build];
    }
    return self;
}

- (NSView *)view { return self.stack; }

- (void)build
{
    NSMutableArray *labels = [NSMutableArray array];
    for (int i = 0; i < NDScaleCount; i++) [labels addObject:S(NDScales[i].segment)];
    self.scaleControl = [NSSegmentedControl segmentedControlWithLabels:labels trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                 target:self action:@selector(scaleChanged:)];
    [self.scaleControl setControlSize:NSControlSizeSmall];
    [self.scaleControl setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];

    // Kipps only: which region's images and grades are shown (all scores stay visible).
    NSMutableArray *regions = [NSMutableArray array];
    for (int i = 0; i < NDRegionCount; i++) [regions addObject:S(NDKippsRegions[i].segment)];
    self.regionControl = [NSSegmentedControl segmentedControlWithLabels:regions trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                  target:self action:@selector(regionChanged:)];
    [self.regionControl setControlSize:NSControlSizeSmall];
    [self.regionControl setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [self.regionControl setSelectedSegment:MAX(0, MIN(NDRegionCount - 1, [[NSUserDefaults standardUserDefaults] integerForKey:NDKeyRegion]))];

    self.titleLabel = [NSTextField labelWithString:@""];
    [self.titleLabel setFont:[NSFont boldSystemFontOfSize:[NSFont smallSystemFontSize] + 1]];

    self.imageView = [[NDGImageView alloc] init];
    [self.imageView setImageScaling:NSImageScaleProportionallyUpOrDown];
    [self.imageView setImageFrameStyle:NSImageFrameNone];
    [self.imageView setTranslatesAutoresizingMaskIntoConstraints:NO];
    [self.imageView setToolTip:@"Click to see the reference image at full size"];
    self.imageView.clickTarget = self;
    self.imageView.clickAction = @selector(enlarge:);
    [[self.imageView.widthAnchor constraintEqualToConstant:self.textWidth] setActive:YES];
    self.imageHeight = [self.imageView.heightAnchor constraintEqualToConstant:300];
    [self.imageHeight setActive:YES];

    self.sourceLabel = NDLabel(@"", self.textWidth);
    [self.sourceLabel setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize] - 1]];
    [self.sourceLabel setTextColor:[NSColor secondaryLabelColor]];
    self.howLabel = NDLabel(@"", self.textWidth);
    self.gradesLabel = NDLabel(@"", self.textWidth);
    [self.gradesLabel setFont:[NSFont monospacedSystemFontOfSize:[NSFont smallSystemFontSize] weight:NSFontWeightRegular]];
    self.cutoffLabel = NDLabel(@"", self.textWidth);
    [self.cutoffLabel setTextColor:[NSColor systemBlueColor]];

    self.scoreBox = [NSStackView stackViewWithViews:@[]];
    [self.scoreBox setOrientation:NSUserInterfaceLayoutOrientationVertical];
    [self.scoreBox setAlignment:NSLayoutAttributeLeading];
    [self.scoreBox setSpacing:4];

    self.ageField = [NSTextField textFieldWithString:@""];
    [self.ageField setControlSize:NSControlSizeSmall];
    [self.ageField setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [self.ageField setPlaceholderString:@"—"];
    [self.ageField setTarget:self];
    [self.ageField setAction:@selector(ageChanged:)];
    [[self.ageField.widthAnchor constraintEqualToConstant:44] setActive:YES];

    self.resultsField = [NSTextField wrappingLabelWithString:@""];
    [self.resultsField setFont:[NSFont monospacedSystemFontOfSize:[NSFont smallSystemFontSize] weight:NSFontWeightRegular]];
    [self.resultsField setSelectable:YES];
    [self.resultsField setPreferredMaxLayoutWidth:self.textWidth];
    self.statusLabel = NDLabel(@"", self.textWidth);
    [self.statusLabel setTextColor:[NSColor secondaryLabelColor]];

    NSButton *copy = [NSButton buttonWithTitle:@"Copy Dementia Report" target:self action:@selector(copyReport:)];
    NSButton *clear = [NSButton buttonWithTitle:@"Clear Scores" target:self action:@selector(clearScores:)];
    for (NSButton *b in @[copy, clear]) { [b setControlSize:NSControlSizeSmall]; [b setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]]; }

    NSTextField *resultsHeading = [NSTextField labelWithString:@"Scores"];
    [resultsHeading setFont:[NSFont boldSystemFontOfSize:[NSFont smallSystemFontSize] + 1]];

    self.stack = [NSStackView stackViewWithViews:@[
        self.scaleControl, self.titleLabel, self.regionControl, self.imageView, self.sourceLabel, self.howLabel, self.gradesLabel,
        self.cutoffLabel, self.scoreBox,
        NDRow(@[NDLabel(@"Age:", 40), self.ageField, NDLabel(@"years (from the study; used for the MTA cut-off)", 360)]),
        resultsHeading, self.resultsField, self.statusLabel, NDRow(@[copy, clear])]];
    [self.stack setOrientation:NSUserInterfaceLayoutOrientationVertical];
    [self.stack setAlignment:NSLayoutAttributeLeading];
    [self.stack setSpacing:7];
    [self.stack setEdgeInsets:NSEdgeInsetsMake(10, 14, 12, 14)];
    [self.stack setTranslatesAutoresizingMaskIntoConstraints:NO];
    [[self.stack.widthAnchor constraintEqualToConstant:self.width] setActive:YES];

    NSInteger scale = MAX(0, MIN(NDScaleCount - 1, [[NSUserDefaults standardUserDefaults] integerForKey:NDKeyScale]));
    [self.scaleControl setSelectedSegment:scale];
    [self showScale:scale];
    [self updateResults];
}

- (const NDScale *)current
{
    NSInteger i = [self.scaleControl selectedSegment];
    return &NDScales[MAX(0, MIN(NDScaleCount - 1, i))];
}

- (void)scaleChanged:(id)sender
{
    NSInteger i = [self.scaleControl selectedSegment];
    [[NSUserDefaults standardUserDefaults] setInteger:i forKey:NDKeyScale];
    [self showScale:i];
    if (self.layoutChanged) self.layoutChanged();
}

- (void)regionChanged:(id)sender
{
    [[NSUserDefaults standardUserDefaults] setInteger:[self.regionControl selectedSegment] forKey:NDKeyRegion];
    [self showScale:[self.scaleControl selectedSegment]];
    if (self.layoutChanged) self.layoutChanged();
}

// The Kipps region shown, or NULL for the other scales.
- (const NDRegion *)currentRegion
{
    if (strcmp(self.current->key, "KIPPS") != 0) return NULL;
    return &NDKippsRegions[MAX(0, MIN(NDRegionCount - 1, [self.regionControl selectedSegment]))];
}

- (void)showScale:(NSInteger)index
{
    const NDScale *sc = &NDScales[index];
    [self.titleLabel setStringValue:S(sc->title)];
    const NDRegion *region = [self currentRegion];
    [self.regionControl setHidden:region == NULL];
    NSImage *im = NDGReferenceImage(S(region ? region->image : sc->image));
    [self.imageView setImage:im];
    CGFloat h = 60;
    if (im && im.size.width > 0) h = MIN(330, self.textWidth * im.size.height / im.size.width);
    [self.imageHeight setConstant:ceil(h)];
    [self.sourceLabel setStringValue:S(region ? region->source : sc->source)];
    [self.howLabel setStringValue:S(region ? region->how : sc->how)];
    [self.gradesLabel setStringValue:S(region ? region->grades : sc->grades)];
    [self.cutoffLabel setStringValue:S(sc->cutoff)];

    for (NSView *v in [[self.scoreBox arrangedSubviews] copy]) { [self.scoreBox removeArrangedSubview:v]; [v removeFromSuperview]; }
    NSMutableArray *row = [NSMutableArray arrayWithObject:NDLabel(@"Score:", 44)];
    for (int k = 0; k < sc->nItems; k++) {
        const NDItem *it = &sc->items[k];
        NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        [p setControlSize:NSControlSizeSmall];
        [p setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
        [p addItemWithTitle:@"—"];
        for (int g = 0; g <= it->max; g++) [p addItemWithTitle:[NSString stringWithFormat:@"%d", g]];
        NSString *key = [NSString stringWithFormat:@"%s.%s", sc->key, it->key];
        NSNumber *v = self.scores[key];
        [p selectItemAtIndex:v ? [v integerValue] + 1 : 0];
        [p setIdentifier:key];
        [p setTarget:self];
        [p setAction:@selector(scoreChanged:)];
        NSString *name = sc->nItems == 1 ? @"" : [S(it->en) capitalizedString];
        if (sc->nItems == 2) name = [S(it->en) isEqualToString:@"right"] ? @"Right" : @"Left";
        if ([name length]) [row addObject:NDLabel(name, 160)];
        [row addObject:p];
        // Kipps: one row per region (right and left).
        if (sc->nItems == 6 && k % 2 == 1) {
            [self.scoreBox addArrangedSubview:NDRow(row)];
            row = [NSMutableArray arrayWithObject:NDLabel(@"", 44)];
        }
    }
    if (sc->nItems != 6) [self.scoreBox addArrangedSubview:NDRow(row)];
    [self updateResults];
}

- (void)scoreChanged:(NSPopUpButton *)p
{
    NSInteger i = [p indexOfSelectedItem];
    if (i <= 0) [self.scores removeObjectForKey:[p identifier]];
    else self.scores[[p identifier]] = @(i - 1);
    [self updateResults];
}

- (void)ageChanged:(id)sender { [self updateResults]; }

- (NSInteger)age
{
    NSInteger a = [[self.ageField stringValue] integerValue];
    return (a > 0 && a < 130) ? a : -1;
}

- (void)setStudy:(NSString *)studyUID age:(NSInteger)age
{
    if (studyUID && ![studyUID isEqualToString:self.studyUID ?: @""]) {
        [self.scores removeAllObjects];
        self.studyUID = studyUID;
        [self.ageField setStringValue:age >= 0 ? [NSString stringWithFormat:@"%ld", (long)age] : @""];
        [self showScale:[self.scaleControl selectedSegment]];
    } else if (age >= 0 && ![[self.ageField stringValue] length]) {
        [self.ageField setStringValue:[NSString stringWithFormat:@"%ld", (long)age]];
    }
    [self updateResults];
}

- (void)clearScores:(id)sender
{
    [self.scores removeAllObjects];
    [self showScale:[self.scaleControl selectedSegment]];
    [self.statusLabel setStringValue:@""];
}

- (NSNumber *)score:(const char *)scale item:(const char *)item
{
    return self.scores[[NSString stringWithFormat:@"%s.%s", scale, item]];
}

// MTA threshold for this age: 2 under 75, 3 at 75 or older.
- (int)mtaCutoff { NSInteger a = [self age]; return (a >= 75) ? 3 : 2; }

#pragma mark Results and report

- (void)updateResults
{
    NSMutableString *s = [NSMutableString string];
    NSString *(^v)(NSNumber *) = ^NSString *(NSNumber *n) { return n ? [n stringValue] : @"—"; };
    NSNumber *mr = [self score:"MTA" item:"R"], *ml = [self score:"MTA" item:"L"];
    int cut = [self mtaCutoff];
    [s appendFormat:@"MTA     R %@  L %@", v(mr), v(ml)];
    if (mr || ml) {
        BOOL ab = [mr intValue] >= cut || [ml intValue] >= cut;
        [s appendFormat:@"   %@ (≥ %d%@)", ab ? @"ABNORMAL" : @"normal", cut, [self age] >= 0 ? [NSString stringWithFormat:@" at %ld y", (long)[self age]] : @", age unknown"];
    }
    NSNumber *er = [self score:"ERICA" item:"R"], *el = [self score:"ERICA" item:"L"];
    [s appendFormat:@"\nERICA   R %@  L %@", v(er), v(el)];
    if (er || el) [s appendString:([er intValue] >= 2 || [el intValue] >= 2) ? @"   ≥ 2: suggests AD" : @"   (< 2)"];
    NSNumber *pr = [self score:"PA" item:"R"], *pl = [self score:"PA" item:"L"];
    [s appendFormat:@"\nPA      R %@  L %@", v(pr), v(pl)];
    if (pr && pl) [s appendFormat:@"   mean %.1f%@", ([pr doubleValue] + [pl doubleValue]) / 2, ([pr doubleValue] + [pl doubleValue]) / 2 > 1 ? @" (> 1)" : @""];
    [s appendFormat:@"\nGCA     %@", v([self score:"GCA" item:"G"])];
    [s appendFormat:@"\nKipps   frontal R %@ L %@ · ant. temporal R %@ L %@ · post. temporal R %@ L %@",
     v([self score:"KIPPS" item:"FR"]), v([self score:"KIPPS" item:"FL"]), v([self score:"KIPPS" item:"ATR"]),
     v([self score:"KIPPS" item:"ATL"]), v([self score:"KIPPS" item:"PTR"]), v([self score:"KIPPS" item:"PTL"])];
    [self.resultsField setStringValue:s];
    // The MTA interpretation follows the age.
    if (self.current == &NDScales[0])
        [self.cutoffLabel setStringValue:[NSString stringWithFormat:@"%@%@", S(NDScales[0].cutoff),
                                          [self age] >= 0 ? [NSString stringWithFormat:@" For %ld years: ≥ %d.", (long)[self age], cut] : @""]];
}

- (NSString *)reportText
{
    BOOL ru = [[NSUserDefaults standardUserDefaults] integerForKey:NDKeyLanguage] == 0;
    NSMutableArray *parts = [NSMutableArray array];
    NSInteger age = [self age];
    NSString *(^pair)(NSNumber *, NSNumber *) = ^NSString *(NSNumber *r, NSNumber *l) {
        NSMutableArray *p = [NSMutableArray array];
        if (r) [p addObject:[NSString stringWithFormat:ru ? @"справа %@" : @"right %@", r]];
        if (l) [p addObject:[NSString stringWithFormat:ru ? @"слева %@" : @"left %@", l]];
        return [p componentsJoinedByString:@", "];
    };
    NSNumber *mr = [self score:"MTA" item:"R"], *ml = [self score:"MTA" item:"L"];
    if (mr || ml) {
        int cut = [self mtaCutoff];
        BOOL ab = [mr intValue] >= cut || [ml intValue] >= cut;
        NSString *ageText = age >= 0 ? [NSString stringWithFormat:ru ? @" для возраста %ld лет" : @" for the age of %ld", (long)age] : @"";
        if (ru) [parts addObject:[NSString stringWithFormat:@"медиальная височная атрофия (MTA, Scheltens) %@ — %@ (патология%@: ≥ %d)",
                                  pair(mr, ml), ab ? @"выше возрастной нормы" : @"в пределах возрастной нормы", ageText, cut]];
        else [parts addObject:[NSString stringWithFormat:@"medial temporal lobe atrophy (MTA, Scheltens) %@, %@ (abnormal%@: ≥ %d)",
                               pair(mr, ml), ab ? @"abnormal for age" : @"normal for age", ageText, cut]];
    }
    NSNumber *er = [self score:"ERICA" item:"R"], *el = [self score:"ERICA" item:"L"];
    if (er || el) {
        BOOL ab = [er intValue] >= 2 || [el intValue] >= 2;
        if (ru) [parts addObject:[NSString stringWithFormat:@"атрофия энторинальной коры (ERICA) %@%@", pair(er, el),
                                  ab ? @" (≥ 2 — характерно для болезни Альцгеймера)" : @""]];
        else [parts addObject:[NSString stringWithFormat:@"entorhinal cortex atrophy (ERICA) %@%@", pair(er, el),
                               ab ? @" (≥ 2, suggestive of Alzheimer's disease)" : @""]];
    }
    NSNumber *pr = [self score:"PA" item:"R"], *pl = [self score:"PA" item:"L"];
    if (pr || pl)
        [parts addObject:[NSString stringWithFormat:ru ? @"задняя (теменная) атрофия (PA, Koedam) %@" : @"posterior atrophy (PA, Koedam) %@", pair(pr, pl)]];
    NSNumber *g = [self score:"GCA" item:"G"];
    if (g) [parts addObject:[NSString stringWithFormat:ru ? @"глобальная корковая атрофия (GCA, Pasquier) %@" : @"global cortical atrophy (GCA, Pasquier) %@", g]];
    NSMutableArray *k = [NSMutableArray array];
    const char *regions[3][3] = {{"F", "лобные доли", "frontal"}, {"AT", "передние отделы височных долей", "anterior temporal"},
                                 {"PT", "задние отделы височных долей", "posterior temporal"}};
    for (int i = 0; i < 3; i++) {
        NSNumber *r = [self score:"KIPPS" item:[[NSString stringWithFormat:@"%sR", regions[i][0]] UTF8String]];
        NSNumber *l = [self score:"KIPPS" item:[[NSString stringWithFormat:@"%sL", regions[i][0]] UTF8String]];
        if (r || l) [k addObject:[NSString stringWithFormat:@"%@ %@", S(regions[i][ru ? 1 : 2]), pair(r, l)]];
    }
    if ([k count]) [parts addObject:[NSString stringWithFormat:ru ? @"лобарная атрофия по Kipps: %@" : @"lobar atrophy (Kipps): %@",
                                     [k componentsJoinedByString:@"; "]]];
    if (![parts count]) return nil;
    NSString *body = [parts componentsJoinedByString:@"; "];
    return [NSString stringWithFormat:ru ? @"Визуальные шкалы атрофии: %@." : @"Visual rating scales of atrophy: %@.", body];
}

- (void)copyReport:(id)sender
{
    NSString *text = [self reportText];
    if (!text) { [self.statusLabel setStringValue:@"Choose at least one score first."]; NSBeep(); return; }
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    [pb setString:text forType:NSPasteboardTypeString];
    [self.statusLabel setStringValue:@"Report copied to the clipboard."];
}

#pragma mark Enlarged reference image

- (void)enlarge:(id)sender
{
    NSImage *im = [self.imageView image];
    if (!im) return;
    NSSize size = im.size;
    // Image pixels, not points: these images are 1x.
    NSImageRep *rep = [[im representations] firstObject];
    if (rep && [rep pixelsWide] > 0) size = NSMakeSize([rep pixelsWide], [rep pixelsHigh]);
    // One image pixel per screen pixel (Retina: 2 pixels per point); small images up to 1 point
    // per pixel; never larger, so the image is not blurred by enlarging it.
    NSScreen *scr = [self.imageView.window screen] ?: [NSScreen mainScreen];
    NSRect screen = [scr visibleFrame];
    CGFloat backing = MAX(1.0, [scr backingScaleFactor]);
    CGFloat scale = 1.0 / backing;
    if (size.width * scale < 700) scale = MIN(1.0, 700 / size.width);
    scale = MIN(scale, MIN(NSWidth(screen) * 0.9 / size.width, NSHeight(screen) * 0.85 / size.height));
    NSSize show = NSMakeSize(floor(size.width * scale), floor(size.height * scale));
    if (!self.zoomPanel) {
        self.zoomPanel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, show.width, show.height)
                                                    styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskUtilityWindow
                                                      backing:NSBackingStoreBuffered defer:NO];
        [self.zoomPanel setReleasedWhenClosed:NO];
        [self.zoomPanel setFloatingPanel:YES];
        [self.zoomPanel setLevel:NSFloatingWindowLevel];
        [self.zoomPanel setHidesOnDeactivate:NO];
        NSImageView *iv = [[NSImageView alloc] init];
        [iv setImageScaling:NSImageScaleProportionallyUpOrDown];
        [self.zoomPanel setContentView:iv];
    }
    [(NSImageView *)[self.zoomPanel contentView] setImage:im];
    const NDRegion *region = [self currentRegion];
    [self.zoomPanel setTitle:region ? [NSString stringWithFormat:@"%@ (%@) — reference images", S(self.current->title), [S(region->segment) lowercaseString]]
                                    : [NSString stringWithFormat:@"%@ — reference images", S(self.current->title)]];
    [self.zoomPanel setContentSize:show];
    [self.zoomPanel center];
    [self.zoomPanel makeKeyAndOrderFront:nil];
}

@end

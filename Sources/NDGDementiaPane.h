//
//  NDGDementiaPane.h — Neurodegeneration plugin for IsiX DICOM Viewer and Horos
//
//  The "Dementia scales" tab: visual rating scales of atrophy (MTA, ERICA, posterior atrophy
//  (Koedam), global cortical atrophy (GCA) and Kipps lobar atrophy), each with reference images
//  from the literature, its grades, a score for each side and a report sentence.
//
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//  The reference images keep their own licences (see Sources/References/README.md).
//

#import <Cocoa/Cocoa.h>

/// A reference image of the plugin: ~/Library/Application Support/Neurodegeneration/References/<name>.png
/// (or .jpg) when the user has put one there, else the one in the plugin bundle.
FOUNDATION_EXPORT NSImage *NDGReferenceImage(NSString *name);

@interface NDGDementiaPane : NSObject

- (instancetype)initWithWidth:(CGFloat)width textWidth:(CGFloat)textWidth;
- (NSView *)view;
/// A new study clears the scores; the age (years, -1 if unknown) fills the age field.
- (void)setStudy:(NSString *)studyUID age:(NSInteger)age;
- (void)updateResults;
/// Called when the pane's height changes (another scale is shown).
@property (copy) void (^layoutChanged)(void);

@end

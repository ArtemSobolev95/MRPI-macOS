//
//  NDGFilter.m — Neurodegeneration plugin for IsiX DICOM Viewer and Horos
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//

#import "NDGFilter.h"
#import "NDGController.h"

@implementation NDGFilter

- (void) initPlugin
{
    [NDGController sharedController];
}

- (long) filterImage:(NSString*) menuName
{
    [[NDGController sharedController] showForViewer:viewerController];
    return 0;
}

@end

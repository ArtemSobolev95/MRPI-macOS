MRPI for IsiX — version @VERSION@
==============================

Guided, semi-automatic Magnetic Resonance Parkinsonism Index (MRPI) and MRPI 2.0 on a 3D
T1-weighted series. The plugin finds the midsagittal plane, outlines the pons and midbrain,
builds the oblique coronal (SCP) and axial (AC-PC) images, snaps your lines to the edges,
assigns sides and calculates the indices. You place the landmarks and check every outline.

  MRPI     = (pons area / midbrain area) x (MCP width / SCP width)
  MRPI 2.0 = MRPI x (third ventricle width / frontal horn width)

A measurement aid, not a diagnosis: check every outline and line before reporting.


REQUIREMENTS
------------
- macOS 15 (Sequoia) or later, Apple silicon or Intel.
- IsiX DICOM Viewer 6 or later, the GitHub build
  (https://github.com/ThalesMMS/IsiX-DICOM-Viewer-macOS/releases); the App Store version loads
  no plugins.


INSTALL
-------
1. Quit IsiX.
2. Double-click "Install MRPI.command". If macOS blocks it: System Settings >
   Privacy & Security > "Open Anyway", then double-click it again.
3. Open IsiX. Plugins > Plugins Manager should list MRPI as loaded.

To remove it: delete ~/Library/Application Support/IsiX/Plugins/MRPI.osirixplugin


HOW TO USE
----------
Open a 3D T1-weighted series (slices <= 1.5 mm), then Plugins > ROI Tools >
MRPI (Parkinsonism Index). In the panel:

1. "Start: Sagittal Images": a new series of sagittal images aligned to the midline opens on
   the midsagittal image.
2. Draw 2 lines across the brainstem on the midsagittal image, in either order: midbrain-pons
   (superior pontine notch to the inferior edge of the quadrigeminal plate) and pons-medulla
   (through the inferior pontine notch). Then click a seed in the pons and one in the midbrain:
   each grows as a brush ROI (pons red, midbrain orange) up to the CSF, never across a line.
   Only if the midbrain grows up into the diencephalon, add "Top Line (optional)". Moving a
   line, a seed or the threshold slider grows them again;
   correct with the plugin's Brush (adds to the region where the stroke starts, within its
   lines) and Eraser; "Undo Stroke" takes back a stroke.
   If the midbrain includes the tectal plate or a
   mammillary body, raise the threshold until they drop out. The blue line is the floor of
   the fourth ventricle.
3. "Draw MCP": a line across each middle cerebellar peduncle (upper to lower border) on a
   parasagittal image. "Draw SCP": oblique coronal images parallel to the floor of the fourth
   ventricle open; measure each superior cerebellar peduncle (medial to lateral border) on 3
   consecutive images, starting where the inferior colliculi and the SCPs separate.
4. MRPI 2.0: "Draw AC-PC" on the midsagittal image; axial images open. "3rd Ventricle": 3 lines
   at the AC-PC level. "Frontal Horns": their largest left-to-right width.

Results update as you edit. "Copy Report" copies a sentence (Russian or English). Cut-offs
(default MRPI >= 13.55, Quattrone 2008; MRPI 2.0 >= 2.18, Quattrone 2018) can be changed in
the panel. Each copied result is kept in ~/Library/Application Support/MRPI/.

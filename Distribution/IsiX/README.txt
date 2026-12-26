Neurodegeneration (formerly MRPI) for IsiX — version @VERSION@
============================================================

Three tabs: (1) MRPI (PSP): guided, semi-automatic Magnetic Resonance Parkinsonism Index
(MRPI) and MRPI 2.0 on a 3D T1-weighted series; (2) Huntington: FH/CC and CC/IT caudate
indices; (3) Dementia scales: MTA, ERICA, posterior atrophy (Koedam), GCA and Kipps, with
reference images, grades, scores and a report sentence.

MRPI tab: The plugin finds the midsagittal plane, outlines the pons and midbrain,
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
2. Double-click "Install Neurodegeneration.command" (it replaces an installed MRPI plugin). If macOS blocks it: System Settings >
   Privacy & Security > "Open Anyway", then double-click it again.
3. Open IsiX. Plugins > Plugins Manager should list Neurodegeneration as loaded.

To remove it: delete ~/Library/Application Support/IsiX/Plugins/Neurodegeneration.osirixplugin


HOW TO USE
----------
Open a 3D T1-weighted series (slices <= 1.5 mm), then Plugins > ROI Tools >
Neurodegeneration, tab "MRPI (PSP)". In the panel:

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


HUNTINGTON TAB
--------------
On one axial image through the caudate heads draw FH (largest width of the frontal horns), CC
(least distance between the caudate heads) and IT (inner table to inner table along CC).
FH/CC (normal 2.2-2.6) and CC/IT (normal 0.09-0.12; Ho et al., AJNR 1995) are shown and copied.


DEMENTIA SCALES TAB
-------------------
Choose MTA, ERICA, Koedam (PA), GCA or Kipps; click the reference images to enlarge them; pick a
score per side; "Copy Dementia Report". For Kipps, a switch shows the frontal, anterior temporal or
posterior temporal images (the last are examples with the same MTA grade, not Kipps' own). The MTA cut-off follows the patient's age. The reference
images come from open-access papers (CC BY / CC BY-NC; sources are shown under each image). Your
own images with the same names in ~/Library/Application Support/Neurodegeneration/References/
replace them.

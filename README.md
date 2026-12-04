# MRPI for IsiX and Horos (macOS)

Guided, semi-automatic measurement of the **Magnetic Resonance Parkinsonism Index (MRPI)** and
**MRPI 2.0** on a 3D T1-weighted series, for the **IsiX DICOM Viewer** and **Horos**.

The plugin sets up the measurement planes, grows the pons and midbrain from your seeds within your lines, snaps your calipers to
the edges, assigns sides and calculates the indices. You place the lines and seeds and check
every outline and line.

    MRPI     = (pons area / midbrain area) × (MCP width / SCP width)          Quattrone 2008
    MRPI 2.0 = MRPI × (third ventricle width / frontal horn width)              Quattrone 2018

> A measurement aid, not a diagnosis. MRPI values depend on the method, the scanner and the
> cohort. Published cut-offs come from manual measurements in selected cohorts. Check every
> outline and line before you report a value.

## Download

Current version: **1.1**. Click the package for your viewer:

| Viewer | Download | macOS | Mac |
|---|---|---|---|
| IsiX DICOM Viewer 6+ (GitHub build) | [**MRPI-IsiX-1.1.zip**](https://github.com/ArtemSobolev95/MRPI-macOS/raw/main/downloads/MRPI-IsiX-1.1.zip) | 15 or later | Apple silicon and Intel |
| Horos 4.0.x (3.3.x untested) | [**MRPI-Horos-1.1.zip**](https://github.com/ArtemSobolev95/MRPI-macOS/raw/main/downloads/MRPI-Horos-1.1.zip) | 11 or later | Apple silicon and Intel |

The App Store version of IsiX loads no plugins; use the
[GitHub build of IsiX](https://github.com/ThalesMMS/IsiX-DICOM-Viewer-macOS/releases).

### Install

1. Quit the viewer.
2. Unzip the package and double-click **Install MRPI.command**.
   If macOS says the developer cannot be verified: System Settings › Privacy & Security ›
   *Open Anyway*, then double-click it again.
3. Open the viewer. *Plugins › Plugins Manager* should list MRPI as loaded.

## What it does, step by step

Open a **3D T1-weighted series** (MPRAGE, BRAVO, TFE…, slices ≤ 1.5 mm, any acquisition
plane), then *Plugins › ROI Tools › MRPI (Parkinsonism Index)*. A panel opens.

1. **Planes: click "Start: Sagittal Images".** The plugin finds the midsagittal plane from the
   head's left–right symmetry (tilts up to ±15°). It then replaces the images **in the same window** with 61 sagittal
   images aligned to that plane, 1 mm apart, and shows the middle one. To see the original series
   again, open it from the database. If the series is also open in another window, such as MPR,
   the sagittal images open in a new window instead. If the head is straight in a sagittal
   acquisition, you can choose *Midline: the current sagittal image* instead.
2. **Pons and midbrain: 2 lines, 2 seeds.** On the midsagittal image, draw 2 lines across the
   brainstem with the line tool (already selected), in either order:
   - **midbrain–pons**: superior pontine notch to the inferior edge of the quadrigeminal plate;
   - **pons–medulla**: through the inferior pontine notch (by the method, parallel to the first).

   Optionally, with **Top Line (optional)**, the **top of the midbrain tegmentum**. Usually the CSF
   of the third ventricle and interpeduncular cistern stops the midbrain by itself; add the top
   line only if the midbrain grows up into the diencephalon. Delete it to go without.

   The plugin tells the two lines apart by height. Then click a **seed** in the pons and one in the midbrain
   (the 2D point tool is selected for you). Each region grows from its seed as a **brush ROI**:
   pons red, midbrain orange. It grows over tissue brighter than the **threshold**, which you set
   with the slider (20–80 % of the way from CSF to the tissue at the seed, default 50 %). A region
   **never crosses the lines** alongside them and up to 3 mm past their ends; farther out the
   CSF separates the regions. (Extended indefinitely, the midbrain–pons line would cut through the
   front of the pons beyond the superior pontine notch.) Bridges thinner than about 2 mm
   (the superior medullary velum, for example) are cut, holes are filled, and the tectum stays
   out behind the aqueduct. **Moving a line, a seed or the slider grows both regions again**
   once you release the mouse. Correct small errors with the plugin's **Brush** and **Eraser**
   (radius 1, 2, 3 or 5 mm), dragging over the midsagittal image:
   - the **Brush** adds pixels to the region next to where the stroke starts (pons or midbrain,
     within 5 mm), never into the other region or to the wrong side of a line;
   - the **Eraser** removes pixels from both regions;
   - **Undo Stroke** takes back the last stroke.

   Corrections are kept until the next growing. Clicking a new seed in a region moves that
   region's seed.

   **Tectal plate and mammillary bodies.** At about 1 mm resolution the aqueduct, or the CSF at
   the top of the interpeduncular fossa, can be bridged by partial volume. The midbrain may then
   include the tectal plate or a mammillary body, which the method excludes. **Raise the
   threshold** until they drop out: the thin partial-volume bridges go first. The slider keeps
   its last value for the next case.

   The lines, seeds, regions and floor line carry **no labels** on the image, to keep it
   readable. The areas are shown in the panel.

   The plugin also fits the **floor of the fourth ventricle** to the straight middle part of the
   back of the grown pons (blue line), which sets the plane of the SCP images. Drag it if needed.
3. **Cerebellar peduncles.**
   - **Draw MCP**: the viewer moves 16 mm off the midline. Scroll to the parasagittal image that
     best shows the MCP. Draw a line from its upper to its lower border, then do the other side.
   - **Draw SCP**: the plugin opens oblique coronal images parallel to the floor of the fourth
     ventricle (0.4 mm pixels, 1 mm apart). Go backwards to the first image where the inferior
     colliculi and the SCPs separate. Measure each SCP from its medial to its lateral border, at
     the middle of the peduncle, on 3 consecutive images per side. The plugin averages them.
4. **MRPI 2.0 (optional).** Draw the **AC–PC** line on the midsagittal image. The plugin opens
   axial images parallel to it, starting at the AC–PC level.
   - **3rd Ventricle**: draw 3 left-to-right lines at the AC–PC level (front, middle, back). They
     are averaged.
   - **Frontal Horns**: draw a line at their largest left-to-right width, higher up. The largest
     line counts.

**Sides** come from each line's position relative to the midsagittal plane. A line drawn on the
midline is rejected. With *Snap lines to the nearest edges* on, each end of a line moves to the
strongest edge within ±2 mm along it. For peduncles, that's where tissue meets CSF or a
darker border; for ventricles, where CSF meets tissue. Turn snapping off to keep your lines
exactly as drawn.

The **Results** box updates as you edit any outline or line. It shows the areas, each side's
mean width (with the number of lines), M/P, MRPI and MRPI 2.0, flagged against the cut-offs.
**Copy Report** puts a sentence on the clipboard, in Russian (decimal comma) or English.
Each copy is also recorded in `~/Library/Application Support/MRPI/<StudyInstanceUID>.json`.

You can also draw the regions yourself, with the closed polygon or the brush tool on the
midsagittal image. Name them `MRPI Pons` and `MRPI Midbrain`; they are then used like the
plugin's own.

### Cut-offs (editable in the panel)

| Index | Default | Meaning | Source |
|---|---|---|---|
| MRPI | ≥ 13.55 | PSP vs Parkinson's disease | Quattrone et al., Radiology 2008 |
| MRPI 2.0 | ≥ 2.18 | PSP-parkinsonism vs Parkinson's disease / controls | Quattrone et al., Parkinsonism Relat Disord 2018 |

Other published values include MRPI ≥ 12.85 (PSP vs MSA-P, Quattrone 2008) and MRPI 2.0 ≥ 2.50
(PSP-Richardson syndrome, Quattrone 2018). Automated methods have their own cut-offs, for
example MRPI 13.88 and MRPI 2.0 2.70 (Quattrone et al., Mov Disord 2022). Specificity falls
over about 80 years of age, and in normal-pressure hydrocephalus MRPI 2.0 overlaps with PSP.

### Notes and limits

- The sagittal images replace the series in its own window; the oblique coronal and axial images
  open in new windows, so that the sagittal images stay visible. All of them are **in-memory series**: they are
  not saved in the database. Closing them loses the ROIs drawn on them, but the last copied
  result stays in the JSON record. For the SCP or axial images to be rebuilt (after you move the
  floor line, for example), close their window and click the button again.
- Reformatted images are interpolated (trilinear) from the original voxels; they are as sharp as
  the acquisition allows.
- Growing is simple thresholding, not a trained model. Expect to touch it up, for example where
  the basilar artery is bright after contrast, or when the aqueduct isn't visible.
- The midline search assumes a roughly symmetric head. With large lesions or a strong
  asymmetry, use *the current sagittal image*.

## Build from source

Needs the Xcode command line tools (full Xcode for `ibtool`).

    ./build.sh install                 # IsiX build, installed in ~/Library/Application Support/IsiX/Plugins
    TARGET=horos ./build.sh install    # Horos build
    TARGET=isix ./package.sh; TARGET=horos ./package.sh   # → dist/*.zip

Or double-click **Build and install for IsiX.command**.

The image processing (`Sources/MRPICore.c`) is plain C, with tests on synthetic phantoms. They
cover the midline search, the outlines of a tilted brainstem phantom, edge snapping and the
indices. Run them on any machine with:

    cc -O2 -I Sources Tests/test_core.c Sources/MRPICore.c -lm -o test_core && ./test_core

## Licence

MRPI: BSD 3-Clause, © 2026 Artem Sobolev (see [LICENSE](LICENSE)).
`third_party/` holds viewer headers under the LGPL v3 (see `third_party/COPYING.LESSER`).

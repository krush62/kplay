# Case for the kplay audio player

A 3D-printed case in the style of the iMac G3: 131 mm wide, 101 mm high and 103 mm deep, with the screen leaning back 12°.

![Front](images/front.png)
![Back](images/back.png)
![Nameplate](images/nameplate.png)
![Display and brackets from behind](images/inside.png)

- The three display buttons are pressed through short extensions on top.
- The USB ports are in a recess on the left side, seen from the front.
- The SD card is in a recess on the right side, which is also open from below.
- The back plate has openings for TOSLINK, RCA and USB-C power, and a hole for the power button.
- A nameplate with raised letters sits in a recess below the screen, 48 x 8.4 mm and 0.8 mm deep. Its text is `NAME` in the script.
- Air enters through the floor and the two lower slots on each side of the nameplate, and leaves through the handle's recess.
- The top slot on each side is only a groove, because the display's glass is right behind it. `SLOTS = False` in the script leaves all of them out.
- Ethernet and HDMI are not accessible while the case is closed.

It has not been printed yet. The fit is only checked against the CAD models.

## Measure first

Three sizes are guesses. They are at the top of `kplay_case.py`.

| Setting | Assumed | How to measure |
| --- | --- | --- |
| `HAT_GAP` | 20 mm | Top of the Pi's circuit board to the underside of the HiFiBerry's board |
| `ARMOR_BOTTOM` | 6 mm | Underside of the armour case to the underside of the Pi's circuit board |
| `POWER_BUTTONS` | 7, 12, 16 mm | Diameter of the power button's thread |

`HAT_GAP` and `POWER_BUTTONS` only change the back plate, so print that part last. `ARMOR_BOTTOM` also changes the shell.

## Parts to print

The files are in `out/`. The STL files are already turned the right way for printing.

| File | Count | Notes |
| --- | --- | --- |
| `shell.stl` | 1 | Tree supports for the ceilings of the two side recesses |
| `bezel.stl` | 1 | Front face down |
| `back_plate_*mm.stl` | 1 | Pick the size of your power button |
| `bracket_top_x2.stl` | 2 | Hold the display at the top |
| `bracket_bottom_x2.stl` | 2 | The longer ones, for the bottom |
| `nameplate.stl` | 1 | Letters up. Change the colour at 0.8 mm, where the letters start (after layer 4 at 0.2 mm) |
| `button_x3.stl` | 3 | Use a brim, and print a spare or two |

### Filament

The standard colours are three matte PETG filaments from Nobufil (1.75 mm, 1 kg rolls, in stock on 2026-12-26):

| Filament | Parts |
| --- | --- |
| [PETG Matt Industrial Petrol](https://www.nobufil.com/product-page/petg-filament-matt-industrial-petrol) | Shell |
| [PETG Matt Black](https://www.nobufil.com/product-page/petg-filament-matt-black) | Bezel, back plate, nameplate |
| [PETG Matt Industrial Beige](https://www.nobufil.com/product-page/petg-filament-matt-industrial-beige) | Buttons, letters on the nameplate |

The brackets are not visible, so they can have any colour. All parts together need at most about 210 g. The manufacturer recommends 235 °C for the nozzle, 75 °C for the bed and a textured PEI sheet.

This is variant 36 in [COLORS_MATTE.md](COLORS_MATTE.md), which has seven more combinations of the shop's matte filaments. [COLORS.md](COLORS.md) shows 30 others, and [COLORS_APP.md](COLORS_APP.md) four in the colours of the app.

PETG is a better choice than PLA, because the case encloses a passively cooled Pi. Use 0.2 mm layers and 3 walls.

## Other parts

- 4 M2.5 screws for the Pi, 4 mm longer than the armour case's own (16 mm if those are 12 mm)
- 4 M2.5 x 6 screws for the display
- 4 M2.5 x 10 screws to fix the brackets to the bezel
- 4 M3 x 8 countersunk screws for the back plate
- 2 M3 x 10 countersunk screws for the bezel
- 4 rubber feet, 10 mm across and at least 3 mm high, so air reaches the slots in the floor
- Possibly a longer 15-pin DSI cable. The path is about 135 mm, so the supplied 160 mm cable has little slack. A replacement needs its contacts on the same sides as the supplied one.

The screws cut their own thread in the plastic.

## Assembly

1. Lay the bezel face down. Push the three buttons into their holes from the inside.
2. Lay the display in and fix it with the four brackets: the short screws go into the display, the long ones into the bezel. Check that the buttons click.
3. Take the SD card out. Remove the armour case's four screws, but keep its halves together.
4. Connect the DSI cable to the Pi. Slide the Pi with the HiFiBerry into the shell from the front, USB ports to the left.
5. Fix it from below with the four longer M2.5 screws.
6. Mount the power button in the back plate and connect it. Screw on the back plate.
7. Connect the DSI cable to the display. Hook in the bezel at the top, swing it shut and fix it with two screws from below.
8. Glue in the nameplate with a thin layer of glue. Tape would make it stand out of the recess.
9. Stick on the feet and insert the SD card.

## Changing the case

The script needs FreeCAD 1.0. Run this in the project folder. It rebuilds `out/` and lists any overlaps between the parts and the models in `reference/`:

```powershell
& "C:\Program Files\FreeCAD 1.0\bin\python.exe" -B -c "import sys; sys.path[:0] = [r'C:\Program Files\FreeCAD 1.0\bin', r'C:\Program Files\FreeCAD 1.0\lib', 'case']; import FreeCAD, kplay_case; kplay_case.main()"
```

An overlap of about 0.02 mm³ between the shell and the armour case is where it rests on its supports. The armour case is only a block model made from its listed size of 85 x 56 x 25 mm.

## Reference models

- Display: Waveshare's STEP file and drawing.
- HiFiBerry: the Digi+ 1.3 model that HiFiBerry links from the Digi2 Pro datasheet. On photos of the Digi2 Pro, TOSLINK and RCA are within about 1 mm of it.
- Raspberry Pi 4B: `Raspberry Pi 4 Model B.STEP` from GrabCAD is not in git because of its size and license. Without it, the script skips that check.

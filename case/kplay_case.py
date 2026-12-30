"""Parametric case for the kplay audio player, in the style of the iMac G3.

Run it with FreeCAD's own Python (see README.md). It writes STEP and STL files to
case/out/ and checks the parts against the models in case/reference/.

World axes, in mm: x to the right seen from the front, y to the back, z up,
z = 0 is the underside. The bezel and the display use their own frame: u right,
v up along the tilted screen, h towards the viewer, h = 0 is the front face.
"""
import math
import os

import FreeCAD
import MeshPart
import Part
from FreeCAD import Vector as V

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "out")
REF = os.path.join(HERE, "reference")

# ---- Measure these on your own hardware ------------------------------------
HAT_GAP = 20.0          # top of the Pi's board to the underside of the HiFiBerry
ARMOR_BOTTOM = 6.0      # underside of the armour case to the underside of the Pi's board
POWER_BUTTONS = (7.0, 12.0, 16.0)  # hole sizes: one back plate is written for each

# ---- General ----------------------------------------------------------------
TILT = 12.0             # lean of the screen in degrees
WALL = 2.6
FLOOR = 3.0
M3_TAP = 2.7            # M3 screws cut their own thread in this hole
M3_CLEAR = 3.4
M25_CLEAR = 2.9
M25_TAP = 2.15          # the same for M2.5

# ---- Bezel (u, v, h). The display's drawing origin is u = v = 0 -------------
HALF_W = 65.5
V_TOP, V_BOT = 45.0, -55.0
CORNER = 17.0
DEPTH = 20.0            # front face to the joint with the shell
LIP = 2.0               # material in front of the glass
LCD_H = -(LIP + 0.85)   # shift of the display model: its glass front is z = 0.7, plus 0.15 of play
STANDOFF_H = LCD_H - 12.7
LCD_HOLES = [(sx * 56.5, v) for sx in (-1, 1) for v in (32.11, -35.89)]
BOSS_U = 52.5            # screws that hold the brackets, above and below the display
BOSSES = [(sx * BOSS_U, v) for sx in (-1, 1) for v in (39.6, -46.6)]
BRAND = (24.0, -47.8, -39.4, 1.2)  # recess for the nameplate: half width, v from, v to, depth
SLOTS = True             # air slots on both sides of the name
SLOTS_U = (28.0, 48.0)
SLOTS_V = (-47.0, -43.6, -40.2)
SLOT_HEIGHT = 1.6
PLATE_THICK = 0.4        # the nameplate is thin, so the recess stays visible
PLATE_GAP = 0.2          # between the nameplate and the edge of the recess
NAME = "kplay"           # raised letters on the nameplate
NAME_HEIGHT = 7.0       # from the bottom of the y to the top of the k
NAME_DEPTH = 1.2        # height of the letters above the plate: they stand out of the recess by 0.4
NAME_GAP = 0.28         # space between the letters as in the font, NAME_BOLD adds 0.2
NAME_BOLD = -0.1        # moves the outlines in, so a 0.4 mm nozzle keeps the slit in the a open
FONT = "Hello Angel.otf"  # by Darrell Flood, free for personal use: install it, it is not in the repo
KEYS_U = (25.5, 35.5, 45.5)
KEY_H = LCD_H - 10.6

# ---- Electronics ------------------------------------------------------------
PI_FRONT, PI_BACK = 38.0, 94.0
BOSS_Z = 8.0            # the armour case rests on bosses this high
PCB_Z = BOSS_Z + ARMOR_BOTTOM
PCB_TOP = PCB_Z + 1.6
HAT_Z = PCB_TOP + HAT_GAP
PI_HOLES = [(x, y) for x in (39.0, -19.0) for y in (PI_BACK - 3.5, PI_BACK - 52.5)]

# ---- Shell: y of the bottom edge, tilt, height, half width, corner radius ---
Y_JOINT = DEPTH * math.cos(math.radians(TILT))
SECTIONS = [
    (Y_JOINT, TILT, V_TOP - V_BOT, HALF_W, CORNER),
    (42.0, 9.0, 95.8, 64.7, 19.0),
    (66.0, 5.0, 88.0, 62.8, 21.0),
    (88.0, 2.0, 79.0, 59.8, 20.5),
    (98.0, 0.0, 74.5, 57.0, 19.5),
    (103.5, 0.0, 71.0, 54.0, 18.0),
]
Y_END = 103.5
PLATE_T = 3.0
PLATE = (48.0, 7.0, 66.0, 10.0)      # half width, z from, z to, corner radius
PLATE_SCREWS = [(sx * 42.5, z) for sx in (-1, 1) for z in (12.5, 60.5)]
TAB_X, TAB_Y = 22.0, 25.0            # screws that hold the bezel at the bottom, out of sight of the slots
HOOK_X = 41.0


def rrect(w, v0, v1, r, h=0.0, u0=0.0):
    """Wire of a rounded rectangle in the local XY plane, always 8 edges in the same order."""
    c = [(u0 + w - r, v1 - r, 0), (u0 - w + r, v1 - r, 90), (u0 - w + r, v0 + r, 180), (u0 + w - r, v0 + r, 270)]
    pts = []
    for cu, cv, a in c:
        pts.append([V(cu + r * math.cos(math.radians(a + d)), cv + r * math.sin(math.radians(a + d)), h) for d in (0, 45, 90)])
    edges = []
    for i in range(4):
        edges.append(Part.Arc(*pts[i]).toShape())
        edges.append(Part.makeLine(pts[i][2], pts[(i + 1) % 4][0]))
    return Part.Wire(edges)


def prism(wire, dh):
    return Part.Face(wire).extrude(V(0, 0, dh))


def box(x0, x1, y0, y1, z0, z1):
    return Part.makeBox(x1 - x0, y1 - y0, z1 - z0, V(x0, y0, z0))


def cyl(r, p, d, length):
    return Part.makeCylinder(r, length, V(*p), V(*d))


def fuse(shapes):
    s = shapes[0].fuse(shapes[1:]) if len(shapes) > 1 else shapes[0]
    return s.removeSplitter()


def plane_placement(y, tilt, z=0.0):
    """Maps (u, v, h) to the world for a plane whose bottom edge is at (y, z), leaning back by tilt."""
    return FreeCAD.Placement(V(0, y, z), FreeCAD.Rotation(V(1, 0, 0), 90.0 - tilt))


Z_FRONT = DEPTH * math.sin(math.radians(TILT))
_s, _c = math.sin(math.radians(TILT)), math.cos(math.radians(TILT))
BEZEL_PL = FreeCAD.Placement(V(0, -V_BOT * _s, Z_FRONT - V_BOT * _c), FreeCAD.Rotation(V(1, 0, 0), 90.0 - TILT))


def to_world(s):
    s = s.copy()
    s.Placement = BEZEL_PL.multiply(s.Placement)
    return s


def outline(inset, h):
    return rrect(HALF_W - inset, V_BOT + inset, V_TOP - inset, CORNER - inset, h)


def lip_outline(gap, bottom, h):
    """Section of the lip inside the shell. The bottom is higher, because the shell's floor is
    thicker than its walls and level, while the lip leans down with the screen."""
    i = WALL + gap
    return rrect(HALF_W - i, V_BOT + i + bottom, V_TOP - i, CORNER - i, h)


# ------------------------------------------------------------------- bezel ----
def make_bezel():
    outer = prism(outline(0, 0), -DEPTH)
    front = [e for e in outer.Edges if abs(e.BoundBox.ZMin) < 1e-6 and abs(e.BoundBox.ZMax) < 1e-6]
    outer = outer.makeFillet(3.5, front)
    # The cavity's front edge is chamfered so the wall keeps its thickness behind the round edge.
    cavity = Part.makeLoft([outline(4.6, -LIP), outline(WALL, -LIP - 2.5), outline(WALL, -DEPTH - 1)], True, True)
    body = outer.cut(cavity)
    add = []
    # Rim that locates the glass, open at the bottom for the display's flex cable.
    rim = prism(rrect(62.6, -43.6, 38.2, 1.5, -LIP + 0.01), -3.0).cut(prism(rrect(60.75, -41.6, 36.4, 0.4, 0), -20))
    add.append(rim.cut(box(33.5, 45.0, -46, -39, -20, 0)).cut(box(-36.5, -13.5, -46, -39, -20, 0)))
    # The way in for the display, which everything but the rim keeps clear of.
    way_in = prism(rrect(60.9, -42.9, 36.5, 0.4, -LIP - 3.0), -40)
    for u, v in BOSSES:
        add.append(cyl(2.9, (u, v, -LIP + 0.01), (0, 0, -1), -STANDOFF_H - LIP + 0.01))
    # Block that guides the three button extensions.
    add.append(box(20.0, 49.3, 39.4, V_TOP - 1, -18.4, -LIP + 0.01))
    # Lip that slides into the shell.
    ring = prism(outline(WALL - 0.1, -15.9), -DEPTH + 15.9)
    ring = ring.fuse(Part.makeLoft([lip_outline(0.25, 0.7, -DEPTH + 1), lip_outline(0.5, 1.6, -DEPTH - 4)], True, True))
    ring = ring.cut(Part.makeLoft([outline(WALL, -15.8), lip_outline(2.1, 1.6, -19.0), lip_outline(2.1, 1.6, -30)], True, True))
    # No lip at the corners, where the display and its brackets pass close by.
    for sx in (-1, 1):
        for v0, v1 in ((22, 50), (-60, -28)):
            ring = ring.cut(box(min(sx * 47.5, sx * 70), max(sx * 47.5, sx * 70), v0, v1, -40, -10))
    ring = ring.cut(way_in)
    # The handle's recess comes down between the hooks.
    ring = ring.cut(box(-34.5, 34.5, 40, 50, -40, -DEPTH - 0.01))
    add.append(ring)
    # Hooks at the top. They drop towards the back like the shell's roof does.
    for sx in (-1, 1):
        x, t = sx * HOOK_X - 6, V_TOP - WALL
        pts = [(t - 0.35, -DEPTH + 0.5), (t - 0.9, -24.6), (t + 0.3, -25.9), (t + 0.3, -27.2), (t - 1.2, -28.8), (t - 1.2, -29.5),
               (t - 3.2, -29.5), (t - 2.1, -DEPTH + 0.5)]
        wire = Part.makePolygon([V(x, v, h) for v, h in pts + pts[:1]])
        add.append(Part.Face(wire).extrude(V(12, 0, 0)))
    body = fuse([body] + [a.common(prism(outline(0.8, 0), -40)) for a in add])

    cut = [bracket_space(top, side) for top in (True, False) for side in (1, -1)]
    cut.append(prism(rrect(60.75, -41.6, 36.4, 0.4, -LIP), -5))  # room for the glass
    # Window with a bevel, so a finger reaches the edge of the picture.
    cut.append(Part.makeLoft([rrect(55.1, -33.5, 33.5, 1.0, -LIP - 0.01), rrect(55.1, -33.5, 33.5, 1.0, -LIP + 0.6),
                              rrect(57.1, -35.5, 35.5, 3.0, 0.61)], True, True))
    for u, v in BOSSES:
        cut.append(cyl(M25_TAP / 2, (u, v, STANDOFF_H), (0, 0, 1), 11.0))
    for u in KEYS_U:
        cut.append(cyl(2.85, (u, 38, KEY_H), (0, 1, 0), 15))
    # Recess for the nameplate.
    w, v0, v1, deep = BRAND
    cut.append(prism(rrect(w, v0, v1, 2.0, 0.1), -deep - 0.1))
    if SLOTS:
        u0, u1 = SLOTS_U
        for sx in (-1, 1):
            for v in SLOTS_V:
                # The display's glass is right behind the top slot, so that one is only a groove.
                depth = 0.8 if v == max(SLOTS_V) else 8.0
                cut.append(prism(rrect((u1 - u0) / 2, v - SLOT_HEIGHT / 2, v + SLOT_HEIGHT / 2, SLOT_HEIGHT / 2 - 0.01, 0.1,
                                       sx * (u0 + u1) / 2), -depth - 0.1))
    body = to_world(body.cut(cut))

    # Tabs above the shell's floor for the two screws from below.
    tabs = [box(sx * TAB_X - 4.5, sx * TAB_X + 4.5, 10, TAB_Y + 5, FLOOR + 0.25, FLOOR + 8.25) for sx in (-1, 1)]
    inside = to_world(prism(outline(1.0, -LIP), -DEPTH + LIP).fuse(prism(outline(WALL + 0.6, -LIP), -60)))
    floor = rrect(HALF_W - WALL - 1.5, FLOOR + 0.25, 100, CORNER - WALL)
    floor.Placement = plane_placement(0, 0)
    inside = inside.common(Part.Face(floor).extrude(V(0, 60, 0)))
    body = fuse([body] + [t.common(inside) for t in tabs])
    # Behind the joint nothing may reach into the shell's floor.
    body = body.cut(to_world(Part.makeBox(200, 200, 60, V(-100, -120, -DEPTH - 60))).common(box(-100, 100, 0, 100, -10, FLOOR + 0.25)))
    return body.cut([cyl(M3_TAP / 2, (sx * TAB_X, TAB_Y, 0), (0, 0, 1), 10.2) for sx in (-1, 1)])


def bracket_ends(top):
    return (56.5, 32.11 if top else -35.89), (BOSS_U, 39.6 if top else -46.6)


def bracket_bar(top, thick, grow=0.0):
    """Outline of a bracket on the right side, extruded backwards from the display's standoffs."""
    (u0, v0), (u1, v1) = bracket_ends(top)
    length, angle = math.hypot(u1 - u0, v1 - v0), math.degrees(math.atan2(v1 - v0, u1 - u0))
    w = 3.6 + grow
    s = prism(rrect(length / 2 + w, -w, w, w - 0.1, 0, length / 2), -thick)
    s.Placement = FreeCAD.Placement(V(u0, v0, STANDOFF_H), FreeCAD.Rotation(V(0, 0, 1), angle))
    return s.common(prism(outline(WALL + 0.3 - grow, 0), -60))


def bracket_space(top, side):
    s = bracket_bar(top, 30.0, 0.3)
    return s if side > 0 else s.mirror(V(0, 0, 0), V(1, 0, 0))


def make_bracket(top):
    """Holds one corner of the display, in place on the right side."""
    s = bracket_bar(top, 3.0)
    (u0, v0), (u1, v1) = bracket_ends(top)
    return s.cut([cyl(M25_CLEAR / 2, (u, v, 0), (0, 0, -1), 40) for u, v in ((u0, v0), (u1, v1))])


def bracket_places():
    out = []
    for top in (True, False):
        b = make_bracket(top)
        out += [to_world(b), to_world(b.mirror(V(0, 0, 0), V(1, 0, 0)))]
    return out


def make_key():
    """One button extension along +z, tip at z = 0."""
    tip = Part.makeCylinder(1.4, 1.8)
    flange = Part.makeCylinder(3.5, 1.2, V(0, 0, 1.6))
    stem = Part.makeCylinder(2.6, 6.9, V(0, 0, 2.7))
    s = fuse([tip, flange, stem])
    top = [e for e in s.Edges if e.BoundBox.ZMin > 9.5]
    return s.makeFillet(0.9, top)


def key_places():
    out = []
    for u in KEYS_U:
        k = make_key()
        k.Placement = FreeCAD.Placement(V(u, 36.25, KEY_H), FreeCAD.Rotation(V(1, 0, 0), -90))
        out.append(to_world(k))
    return out


def font_path():
    """The font among the user's and the system's installed fonts."""
    folders = [os.path.join(os.environ.get(k, ""), *f) for k, f in (("LOCALAPPDATA", ("Microsoft", "Windows", "Fonts")), ("WINDIR", ("Fonts",)))]
    folders += [os.path.expanduser("~/.local/share/fonts"), os.path.expanduser("~/.fonts"), HERE]
    for folder in folders:
        path = os.path.join(folder, FONT)
        if os.path.exists(path):
            return path.replace("\\", "/")
    raise FileNotFoundError("Font not installed: " + FONT)


def polygon(edges, near=0.02):
    """Closed polygon along connected edges, without the tiny steps that make a solid invalid."""
    pts = []
    for e in edges:
        line = e.discretize(2 if "Line" in e.Curve.TypeId else 16)
        for q in line[::-1] if e.Orientation == "Reversed" else line:
            if not pts or q.distanceToPoint(pts[-1]) > near:
                pts.append(q)
    while pts[-1].distanceToPoint(pts[0]) <= near:
        pts.pop()
    return Part.Face(Part.makePolygon(pts + pts[:1]))


def letter_outlines():
    """The wires of each letter with the font's own curves, outline first, centred on (0, 0)."""
    letters = [Part.makeFace(wires, "Part::FaceMakerBullseye") for wires in Part.makeWireString(NAME, font_path(), 10, 0)]
    boxes = [f.BoundBox for f in letters]
    low, high = min(b.YMin for b in boxes), max(b.YMax for b in boxes)
    scale = NAME_HEIGHT / (high - low)
    x = -(sum(b.XLength for b in boxes) * scale + NAME_GAP * (len(boxes) - 1)) / 2
    out = []
    for f, b in zip(letters, boxes):
        m = FreeCAD.Matrix()
        m.scale(scale, scale, 1)
        f = f.copy()
        f.translate(V(-b.XMin, -(low + high) / 2, 0))
        f = f.transformGeometry(m)
        f.translate(V(x, 0, 0))
        out.append(sorted(f.Wires, key=lambda w: -w.BoundBox.DiagonalLength))
        x += b.XLength * scale + NAME_GAP
    return out


def make_letters():
    """The letters of the name, standing on the nameplate, in the bezel's frame."""
    w, v0, v1, deep = BRAND
    placed = []
    for wires in letter_outlines():
        # One wire at a time: offsetting the whole face would treat the hole in the p like an outline.
        faces = [polygon(polygon(q.OrderedEdges).makeOffset2D(-NAME_BOLD if i else NAME_BOLD).Wires[0].OrderedEdges) for i, q in enumerate(wires)]
        f = faces[0].cut(faces[1:]) if len(faces) > 1 else faces[0]
        f.translate(V(0, (v0 + v1) / 2, -deep + PLATE_THICK))
        placed.append(f.extrude(V(0, 0, NAME_DEPTH)))
    return Part.makeCompound(placed)


def make_nameplate():
    """Thin plate for the recess with the raised letters. It covers the recess's floor, which prints over air."""
    w, v0, v1, deep = BRAND
    g = PLATE_GAP
    plate = prism(rrect(w - g, v0 + g, v1 - g, 2.0 - g, -deep), PLATE_THICK)
    return fuse([plate] + make_letters().Solids)


def write_svg(path):
    """The name as a vector drawing in mm, without the inset that the printed letters have."""
    letters = letter_outlines()
    boxes = [wires[0].BoundBox for wires in letters]
    x0, y1 = min(b.XMin for b in boxes), max(b.YMax for b in boxes)
    width, height = max(b.XMax for b in boxes) - x0, y1 - min(b.YMin for b in boxes)

    def point(q):
        return "%.4f %.4f" % (q.x - x0, y1 - q.y)
    lines = []
    for wires in letters:
        d = []
        for wire in wires:
            start = True
            for e in wire.OrderedEdges:
                curves = [c.getPoles() for c in e.Curve.toBSpline(e.FirstParameter, e.LastParameter).toBezier()]
                if e.Orientation == "Reversed":
                    curves = [c[::-1] for c in curves[::-1]]
                if start:
                    d.append("M" + point(curves[0][0]))
                    start = False
                d += ["LQC"[len(c) - 2] + " ".join(point(q) for q in c[1:]) for c in curves]
            d.append("Z")
        lines.append('  <path d="%s"/>' % "".join(d))
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write('<svg xmlns="http://www.w3.org/2000/svg" width="%.4fmm" height="%.4fmm" viewBox="0 0 %.4f %.4f" fill-rule="evenodd">\n'
                '  <title>%s</title>\n%s\n</svg>\n' % (width, height, width, height, NAME, "\n".join(lines)))


# ------------------------------------------------------------------- shell ----
def section(y, tilt, height, w, r, inset=0.0, z0=0.0):
    wire = rrect(w - inset, z0, height - inset, r - inset)
    wire.Placement = plane_placement(y, tilt)
    return wire


# Local frame of the handle on the sloping back: X across, Y down the slope, Z out of the surface.
HANDLE_ANGLE = 27.0
HANDLE_AT = V(0, 70.0, 90.6)


def handle_frame(s):
    s = s.copy()
    s.Placement = FreeCAD.Placement(HANDLE_AT, FreeCAD.Rotation(V(1, 0, 0), -HANDLE_ANGLE)).multiply(s.Placement)
    return s


def bay(x_wall, y0, y1, z0, z1, flare, grow, side):
    """Recess in the side of the case that gets wider towards the outside."""
    x_far = 80.0
    d = x_far - x_wall
    wires = []
    for x, f in ((x_wall - grow, 0.0), (x_far, 1.0)):
        g = grow
        ya, yb = y0 - g - f * flare[0] * d, y1 + g + f * flare[1] * d
        za, zb = z0 - g - f * flare[2] * d, z1 + g + f * flare[3] * d
        w = rrect((yb - ya) / 2, za, zb, 4.0 + g, 0, (ya + yb) / 2)
        w.Placement = FreeCAD.Placement(V(side * x, 0, 0), FreeCAD.Rotation(V(0, 1, 0), V(0, 0, 1), V(1, 0, 0), "ZXY"))
        wires.append(w)
    return Part.makeLoft(wires, True, True)


USB_BAY = dict(x_wall=49.2, y0=57.0, y1=94.5, z0=PCB_TOP - 3.0, z1=PCB_TOP + 19.0, flare=(0.55, 0.0, 0.0, 0.45), side=-1)
SD_BAY = dict(x_wall=45.3, y0=54.0, y1=78.0, z0=-20.0, z1=PCB_Z + 9.0, flare=(0.5, 0.35, 0.0, 0.45), side=1)


def make_shell():
    outer = Part.makeLoft([section(*s) for s in SECTIONS], True, False)
    inner_sections = [section(y, t, h, w, r, WALL, FLOOR) for y, t, h, w, r in SECTIONS[:4]]
    first = section(Y_JOINT - 2.0, *SECTIONS[0][1:], WALL, FLOOR - 0.35)
    front = Part.makeLoft([first, inner_sections[0]], True, True)
    main = Part.makeLoft(inner_sections, True, False)
    w, z0, z1, r = PLATE
    throat = rrect(w - 2.5, z0 + 2.5, z1 - 2.5, r - 2.5)
    throat.Placement = plane_placement(Y_END - PLATE_T - 2.0, 0)
    back = Part.makeLoft([inner_sections[3], throat], True, True)
    end = throat.copy()
    end.translate(V(0, 5, 0))
    inner = [front, main, back, Part.makeLoft([throat, end], True, True)]
    s = outer.cut(inner)

    # Recesses for the USB ports, the SD card and the handle, each with its own lining.
    # The recess's walls lean, so none of them hangs over by much when the shell prints face down.
    def recess(g):
        return handle_frame(Part.makeLoft([rrect(31 + g, y0 - g, y1 + g, 7 + g, z) for y0, y1, z in
                                           ((-23.0, 11.5, -16.0 - g), (-17.4, 27.5, 14.0))], True, True))
    pocket, lining = recess(0), recess(2.2)
    linings = [bay(grow=2.0, **USB_BAY), bay(grow=2.0, **SD_BAY), lining]
    add = [x.common(outer) for x in linings]
    # Supports for the armour case, with a slope below them so they print without supports.
    for x, y in PI_HOLES:
        add.append(cyl(4.5, (x, y, 1.0), (0, 0, 1), BOSS_Z - 1.0))
        rib = Part.makePolygon([V(x - 4.5, y, 1), V(x - 4.5, y - 11.5, 1), V(x - 4.5, y - 4.5, BOSS_Z), V(x - 4.5, y, BOSS_Z), V(x - 4.5, y, 1)])
        add.append(Part.Face(rib).extrude(V(9, 0, 0)))
    # Corners that take the back plate's screws, sloped for the same reason.
    for x, z in PLATE_SCREWS:
        sx, sz = math.copysign(1, x), math.copysign(1, z - 37)
        base = rrect(5.0, z - 5, z + 5, 4.0, 0, x)
        far = rrect(5.0, z - 5 + sz * 7, z + 5 + sz * 7, 4.0, 0, x + sx * 7)
        base.Placement = plane_placement(Y_END - PLATE_T, 0)
        mid = base.copy()
        mid.translate(V(0, -5.5, 0))
        far.Placement = plane_placement(Y_END - PLATE_T - 14.0, 0)
        add.append(Part.makeLoft([base, mid], True, True).common(outer))
        add.append(Part.makeLoft([mid, far], True, True).common(outer))
    s = fuse([s] + add)

    cut = [bay(grow=0.0, **USB_BAY), bay(grow=0.0, **SD_BAY)]
    # Room for the armour case next to the lower screw corners.
    cut.append(box(-43.1, 43.1, 80, PI_BACK + 0.6, BOSS_Z + 0.001, BOSS_Z + 26))
    bar = Part.makePolygon([V(-40, y, z) for y, z in ((1.4, 14.0), (6.5, 14.0), (6.5, -5.5), (-9.0, -5.5), (1.4, 14.0))])
    handle_bar = handle_frame(Part.Face(bar).extrude(V(80, 0, 0)))
    cut.append(pocket.cut(handle_bar))
    cut.append(box(-60, -40, PI_BACK - 35.9, PI_BACK - 0.3, PCB_TOP - 0.6, PCB_TOP + 17.2))
    cut.append(box(40, 55, 54.0, 78.0, PCB_Z - 10.0, PCB_Z + 7.0))
    # Seat of the back plate.
    seat = rrect(w + 0.25, z0 - 0.25, z1 + 0.25, r + 0.25)
    seat.Placement = plane_placement(Y_END - PLATE_T, 0)
    cut.append(Part.Face(seat).extrude(V(0, 10, 0)))
    for x, z in PLATE_SCREWS:
        cut.append(cyl(M3_TAP / 2, (x, Y_END, z), (0, -1, 0), PLATE_T + 8.0))
    # Screws from below: four for the Pi, two for the bezel.
    for x, y in PI_HOLES:
        cut.append(cyl(M25_CLEAR / 2, (x, y, -1), (0, 0, 1), 20))
        cut.append(cyl(2.7, (x, y, -1), (0, 0, 1), BOSS_Z - 4.0 + 1))
    for sx in (-1, 1):
        cut.append(cyl(M3_CLEAR / 2, (sx * TAB_X, TAB_Y, -1), (0, 0, 1), 10))
        cut.append(Part.makeCone(3.3, 1.7, 1.7, V(sx * TAB_X, TAB_Y, -0.01)))
    # Air in below the Pi, out through the handle's recess.
    for i in range(7):
        x = -10.0 + i * 7.0
        cut.append(box(x - 1.5, x + 1.5, 49, 83, -1, FLOOR + 1))
    for i in range(9):
        x = -24.0 + i * 6.0
        cut.append(handle_frame(box(x - 1.5, x + 1.5, -18, 7, -30, -10)))
    # Rubber feet, 10 mm across.
    for x, y in ((-40, 31), (40, 31), (-30, 95), (28.5, 95)):
        cut.append(cyl(5.25, (x, y, -1), (0, 0, 1), 1.8))
    # Grooves for the bezel's hooks.
    for sx in (-1, 1):
        cut.append(to_world(box(sx * HOOK_X - 6.5, sx * HOOK_X + 6.5, V_TOP - WALL - 2, V_TOP - WALL + 0.6, -29.2, -24.4)))
    s = s.cut(cut).removeSplitter()
    # Round the handle, where fingers go.
    edges = [e for e in s.Edges if _handle_edge(e)]
    return s.makeFillet(1.2, edges)


def _handle_edge(e):
    """Edges between the outer skin and the handle's recess."""
    p = HANDLE_AT
    for q in e.discretize(5):
        d = q - p
        n = d.y * math.sin(math.radians(HANDLE_ANGLE)) + d.z * math.cos(math.radians(HANDLE_ANGLE))
        t = d.y * math.cos(math.radians(HANDLE_ANGLE)) - d.z * math.sin(math.radians(HANDLE_ANGLE))
        if abs(q.x) > 31.05 or abs(t) > 23.0 or not -4.5 < n < 6.0:
            return False
    return True


# -------------------------------------------------------------- back plate ----
def make_plate(button):
    w, z0, z1, r = PLATE
    def flat(wire, y0, y1):
        wire.Placement = plane_placement(y0, 0)
        return Part.Face(wire).extrude(V(0, y1 - y0, 0))
    s = flat(rrect(w, z0, z1, r), Y_END - PLATE_T, Y_END)
    y0, y1 = Y_END - 10, Y_END + 5
    # One opening for TOSLINK and RCA, wide enough for the plugs.
    cut = [flat(rrect(14.0, HAT_Z + 0.6, HAT_Z + 18.0, 5.0, 0, -4.2), y0, y1)]
    cut.append(flat(rrect(6.6, PCB_TOP - 2.8, PCB_TOP + 6.0, 3.0, 0, 31.3), y0, y1))            # USB-C
    cut.append(cyl(button / 2 + 0.15, (27.0, y0, 52.0), (0, 1, 0), 15))
    for x, z in PLATE_SCREWS:
        cut.append(cyl(M3_CLEAR / 2, (x, y0, z), (0, 1, 0), 20))
        cut.append(Part.makeCone(1.7, 3.3, 1.7, V(x, Y_END - 1.69, z), V(0, 1, 0)))
    return s.cut(cut).removeSplitter()


# -------------------------------------------------------------- electronics ---
def armor():
    """Stand-in for the armour case, from its listed size of 85 x 56 x 25 mm."""
    s = box(-24, 42.5, PI_FRONT, PI_BACK, PCB_TOP, BOSS_Z + 25).fuse(box(-42.5, 42.5, PI_FRONT, PI_BACK, BOSS_Z, PCB_Z))
    s = s.cut([box(-16, 35, PI_FRONT - 1, PI_FRONT + 8, PCB_TOP, 60), box(34, 50, 54, 78, BOSS_Z + 1.5, PCB_TOP + 7), box(-30, 38, 86, 95, PCB_TOP - 0.1, PCB_TOP + 7)])
    return s.cut([cyl(1.3, (x, y, 0), (0, 0, 1), 28) for x, y in PI_HOLES])


def load(name):
    path = os.path.join(REF, name)
    if not os.path.exists(path):
        print("missing reference model:", name)
        return None
    s = Part.Shape()
    s.read(path)
    return s


def electronics():
    out = {}
    lcd = load("5inch-DSI-LCD-C.stp")
    if lcd:
        lcd.Placement = BEZEL_PL.multiply(FreeCAD.Placement(V(0, 0, LCD_H), FreeCAD.Rotation()))
        out["display"] = lcd
    pi = load("Raspberry Pi 4 Model B.STEP")
    if pi:
        pi.Placement = FreeCAD.Placement(V(0, PI_BACK - 28, PCB_Z + 0.8), FreeCAD.Rotation(V(-1, 0, 0), V(0, 0, 1), V(0, 1, 0), "XYZ"))
        out["pi"] = pi
    hat = load("hifiberry-digi-plus-1.3.step")
    if hat:
        hat.Placement = FreeCAD.Placement(V(42.5, PI_FRONT, HAT_Z), FreeCAD.Rotation(V(0, 0, 1), 180))
        out["hifiberry"] = hat
    out["armor"] = armor()
    return out


def overlap(a, b):
    """Shared volume, solid by solid: the vendor models are too messy for one boolean."""
    total = 0.0
    for s in b.Solids:
        if a.BoundBox.intersect(s.BoundBox):
            try:
                total += a.common(s).Volume
            except Exception as e:  # a broken vendor solid must not hide the others
                print("   not checked:", e)
    return total


def export(shape, name, print_matrix=None):
    shape.exportStep(os.path.join(OUT, name + ".step"))
    p = shape.copy()
    if print_matrix:
        p.Placement = print_matrix.multiply(p.Placement)
    b = p.BoundBox
    p.translate(V(-(b.XMin + b.XMax) / 2, -(b.YMin + b.YMax) / 2, -b.ZMin))
    mesh = MeshPart.meshFromShape(Shape=p, LinearDeflection=0.04, AngularDeflection=0.2, Relative=False)
    mesh.write(os.path.join(OUT, name + ".stl"))
    b = p.BoundBox
    print("%-16s valid %s solids %d  %.0f x %.0f x %.0f mm  %.0f cm3  mesh solid %s" % (
        name, shape.isValid(), len(shape.Solids), b.XLength, b.YLength, b.ZLength, shape.Volume / 1000, mesh.isSolid()))


def main():
    os.makedirs(OUT, exist_ok=True)
    parts = {"bezel": make_bezel(), "shell": make_shell(), "plate": make_plate(POWER_BUTTONS[1]),
             "nameplate": to_world(make_nameplate())}
    # Print orientation: bezel and shell stand on the face towards the viewer.
    face_down = FreeCAD.Placement(V(0, 0, 0), FreeCAD.Rotation(V(1, 0, 0), 90.0 + TILT))
    export(parts["bezel"], "bezel", face_down)
    export(parts["shell"], "shell", face_down)
    upright = FreeCAD.Placement(V(0, 0, 0), FreeCAD.Rotation(V(1, 0, 0), -90))
    for d in POWER_BUTTONS:
        export(make_plate(d), "back_plate_%dmm" % d, upright)
    export(make_nameplate(), "nameplate")
    write_svg(os.path.join(OUT, "letters.svg"))
    export(make_bracket(True), "bracket_top_x2")
    export(make_bracket(False), "bracket_bottom_x2")
    export(make_key(), "button_x3", FreeCAD.Placement(V(0, 0, 0), FreeCAD.Rotation(V(1, 0, 0), 180)))

    for i, b in enumerate(bracket_places()):
        parts["bracket%d" % i] = b
    for i, k in enumerate(key_places()):
        parts["key%d" % i] = k
    Part.makeCompound(list(parts.values())).exportStep(os.path.join(OUT, "assembly.step"))
    if os.environ.get("KPLAY_NO_CHECK"):
        return parts, {}
    print("overlaps between case parts:")
    names = list(parts)
    for i, a in enumerate(names):
        for b in names[i + 1:]:
            vol = overlap(parts[a], parts[b])
            if vol > 0.01:
                print("   %s / %s: %.2f mm3" % (a, b, vol))
    elec = electronics()
    print("overlaps with the electronics:")
    for a in names:
        for e in elec:
            vol = overlap(parts[a], elec[e])
            if vol > 0.01:
                print("   %s / %s: %.2f mm3" % (a, e, vol))
    return parts, elec


if __name__ == "__main__":
    main()

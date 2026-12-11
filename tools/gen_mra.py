#!/usr/bin/env python3
"""Generate MRAs for the IremM72 core straight from MAME source. Engine: RodimusCoresMaster_MiSTer/tools/mra_lib.py
(its docstring has the release layout, the ioctl index map and the game-ID block).

Usage:
    gen_mra.py <releases_dir> [set ...]      (no sets: every supported set)
    gen_mra.py --check                       every GAME() in DRIVERS accounted for, every ROM_START parsed
    gen_mra.py --rom-budget                  passaudit 5c: block-RAM pages of the index-0 map vs max-game packing

Index 0 (one linear image, address-only decode, never variant-dependent; ddr_rom mirrors all of it to DDR3):
    0x000000  soundcpu  64K   on chip  Z80 program (ROM boards)      } never in the same set: one block
    0x000000  mcu        8K   on chip  i8751 / i80C31 program         }
    proms / prom / plds / pals: logic parts (bipolar PROMs at 8L / 9L, PALs): not loaded, contents not read
    0x010000  maincpu   2 x 512K DDR3  V30 program as two byte planes (MAME layout incl. the reset-vector reloads):
                                   maincpu_hi (0x010000) = EVEN bytes = V30 D7-D0, maincpu_lo (0x090000) = ODD
                                   bytes = D15-D8 (mra_lib names the planes the 68000 way)
    0x110000  sprites   1M    DDR3
    0x210000  sprites2  512K  DDR3     M82 second sprite chip
    0x290000  samples   256K  DDR3
    0x2D0000  tiles0    1M    DDR3
    0x3D0000  tiles1    512K  DDR3     M72 / M81 second tile ROM set
Game-ID byte 3 (flags2 -> dispatcher game_flags2) = machine code within the variant (MACHINE below).
Game-ID byte 2 (core byte) = this set's graphics / sample region sizes (the board finds the plane quarters with them,
MAME RGN_FRAC): bits 1-0 tiles0 (0 = 128K, 1 = 256K, 2 = 512K, 3 = 1M), bits 3-2 tiles1 (0 = 128K, 1 = 256K,
2 = 512K, 3 = none), bit 4 sprites (0 = 512K, 1 = 1M), bits 6-5 samples (0 = 64K, 1 = 128K, 2 = 256K, 3 = none).
"""
import re
import sys
sys.path.insert(0, "/Work/Projects/RodimusCoresMaster_MiSTer/tools")
import mra_lib


V_M72, V_M81, V_M82, V_M84, V_M84V35, V_M85, V_LOHTB = 1, 2, 3, 4, 5, 6, 7

MACHINE = {
    "rtype": (V_M72, 1), "m72": (V_M72, 2), "m72_8751": (V_M72, 3), "m72_airduel": (V_M72, 4),
    "imgfightjb": (V_M72, 5), "m72_xmultipl": (V_M72, 6), "m72_dbreed": (V_M72, 7), "m72_dbreedw": (V_M72, 8),
    "m81_hharry": (V_M81, 1), "m81_xmultipl": (V_M81, 2), "m81_dbreed": (V_M81, 3),
    "m82": (V_M82, 1),
    "rtype2": (V_M84, 1), "hharryu": (V_M84, 2),
    "poundfor": (V_M85, 1),
    "lohtb": (V_LOHTB, 1),
}


class Core(mra_lib.Core):
    RBF = "IremM72"
    DRIVERS = ["m72.cpp"]
    MACRO_HEADERS = ["iremipt.h"]
    CLK_HZ, FRAME_HZ = 48_000_000, 32_000_000 / 4 / (512 * 284)   # rtl/pll outclk_0; M72 raster 55.02 Hz
    ART_NATIVE = (384, 256)
    REGIONS = {
        "soundcpu": (0x000000, 0x10000),
        "mcu": (0x000000, 0x2000),
        "maincpu_hi": (0x010000, 0x80000),
        "maincpu_lo": (0x090000, 0x80000),
        "sprites": (0x110000, 0x100000),
        "sprites2": (0x210000, 0x80000),
        "samples": (0x290000, 0x40000),
        "tiles0": (0x2D0000, 0x100000),
        "tiles1": (0x3D0000, 0x80000),
    }
    IGNORED_REGIONS = {"plds", "pals", "proms", "prom"}
    ROM_OFFCHIP = {
        "maincpu": "V30 program up to 512 KB (2.75 MB largest set vs 553 KB device BRAM)",
        "sprites": "sprite ROM up to 1 MB",
        "sprites2": "M82 second sprite ROM, 512 KB",
        "samples": "sample ROM up to 256 KB, read at 7.8 kHz",
        "tiles0": "tile ROM up to 1 MB",
        "tiles1": "second tile ROM set up to 512 KB",
    }
    SUPPORTED = {
        ("rtype", "empty_init"): MACHINE["rtype"],
        ("m72", "init_dkgenm72"): MACHINE["m72"],
        ("m72_8751", "empty_init"): MACHINE["m72_8751"],
        ("m72_airduel", "empty_init"): MACHINE["m72_airduel"],
        ("imgfightjb", "empty_init"): MACHINE["imgfightjb"],
        ("m72_xmultipl", "empty_init"): MACHINE["m72_xmultipl"],
        ("m72_dbreed", "empty_init"): MACHINE["m72_dbreed"],
        ("m72_dbreedw", "init_dbreedm72"): MACHINE["m72_dbreedw"],
        ("m81_hharry", "empty_init"): MACHINE["m81_hharry"],
        ("m81_xmultipl", "empty_init"): MACHINE["m81_xmultipl"],
        ("m81_dbreed", "empty_init"): MACHINE["m81_dbreed"],
        ("m82", "empty_init"): MACHINE["m82"],
        ("rtype2", "empty_init"): MACHINE["rtype2"],
        ("hharryu", "empty_init"): MACHINE["hharryu"],
        ("poundfor", "empty_init"): MACHINE["poundfor"],
        ("lohtb", "empty_init"): MACHINE["lohtb"],
    }
    SKIP = {
        "cosmccop": "M84-D-B: NEC V35 main CPU (x86sv16 is V30 only); owner decision pending",
        "gallop": "M84-D-B: NEC V35 main CPU (x86sv16 is V30 only); owner decision pending",
        "ltswords": "M84-D-B: NEC V35 main CPU + Nanao opcode encryption (gunforce table); owner decision pending",
        "kengo": "M84-D-B: NEC V35 main CPU + Nanao opcode encryption (gunforce table); owner decision pending",
        "kengoj": "M84-D-B: NEC V35 main CPU + Nanao opcode encryption (gunforce table); owner decision pending",
    }
    SERIES_BY_PARENT = {                 # MRA <series>, <category> per parent zip
        "rtype": ("R-Type", "Shooter"), "rtype2": ("R-Type", "Shooter"),
        "bchopper": ("Battle Chopper", "Shooter"), "imgfight": ("Image Fight", "Shooter"),
        "xmultipl": ("X Multiply", "Shooter"), "dbreed": ("Dragon Breed", "Shooter"),
        "airduel": ("Air Duel", "Shooter"), "cosmccop": ("Cosmic Cop", "Shooter"),
        "nspirit": ("Ninja Spirit", "Platform"), "loht": ("Legend of Hero Tonma", "Platform"),
        "hharry": ("Hammerin' Harry", "Platform"), "ltswords": ("Ken-Go", "Platform"),
        "majtitle": ("Major Title", "Sports"), "poundfor": ("Pound for Pound", "Sports"),
    }
    PORTS = [("IN0",), ("IN0_H",), ("IN1",), ("IN1_H",), ("DSW",), ("DSW_H",)]
    HISCORE_INIT_FRAME = {}
    FOUR_PLAYERS = True
    PORT_SLOTS = 6

    def pre_place(self, segs, g, variant):
        """hharryb2 (bootleg): its samples are the upper half of the 128K sound ROM region (MAME comment) -> samples"""
        if g["name"] != "hharryb2":
            return segs
        out = []
        for s in segs:
            if s["region"] == "soundcpu" and s["dst"] >= 0x10000:
                s = dict(s, region="samples", dst=s["dst"] - 0x10000)
            out.append(s)
        return out

    def port_fixup(self, g, ports):
        """the M72 ports are 16 bits wide: <tag> = bits 7-0, <tag>_H = bits 15-8"""
        out = {}
        for tag, fields in ports.items():
            lo, hi = [], []
            for f in fields:
                m = f["mask"]
                if m & 0xFF and m & ~0xFF:
                    if f["kind"] == "dip":
                        raise SystemExit(f'{g["name"]}: {tag} DIP {f["name"]} mask {m:#x} spans both bytes')
                    lo.append(dict(f, mask=m & 0xFF, default=f["default"] & 0xFF))
                    hi.append(dict(f, mask=(m >> 8) & 0xFF, default=(f["default"] >> 8) & 0xFF))
                elif m & ~0xFF:
                    h = dict(f, mask=(m >> 8) & 0xFF, default=(f["default"] >> 8) & 0xFF)
                    if "settings" in f:
                        h["settings"] = [(v >> 8, n) for v, n in f["settings"]]
                    hi.append(h)
                else:
                    lo.append(f)
            out[tag] = lo
            if hi:
                out[f"{tag}_H"] = hi
        return out

    def flags2(self, g):
        return self.board(g)[1]

    SIZE_CODE = {
        "tiles0": ({0x20000: 0, 0x40000: 1, 0x80000: 2, 0x100000: 3}, 0, 3),
        "tiles1": ({0x20000: 0, 0x40000: 1, 0x80000: 2}, 2, 3),
        "sprites": ({0x80000: 0, 0x100000: 1}, 4, None),
        "samples": ({0x10000: 0, 0x20000: 1, 0x40000: 2}, 5, 3),
    }

    def special_controls(self, g, text):
        """M85 (poundfor): two trackballs on uPD4701A counters, read by the board outside the input map."""
        return "trackball" if self.variant_byte(self.variant(g)) == V_M85 else text

    def size_byte(self, g):
        """game-ID byte 2: the set's region sizes (MAME ROM_REGION, the parent's when the set has none)"""
        sizes = {}
        for name in (g["name"], g.get("parent")):
            if not name:
                continue
            m = re.search(r'ROM_START\(\s*%s\s*\)(.*?)ROM_END' % re.escape(name), self.src, re.S)
            for size, region in re.findall(r'ROM_REGION\(\s*(0x[0-9a-fA-F]+)\s*,\s*"(\w+)"', m.group(1)):
                sizes.setdefault(region, int(size, 16))
            break
        b = 0
        for region, (codes, shift, absent) in self.SIZE_CODE.items():
            if region in sizes:
                if sizes[region] not in codes:
                    raise SystemExit(f'{g["name"]}: {region} region size {sizes[region]:#x} has no size code')
                b |= codes[sizes[region]] << shift
            elif absent is None:
                raise SystemExit(f'{g["name"]}: no {region} region')
            else:
                b |= absent << shift
        return b

    def setup(self, g):
        s = super().setup(g)
        s["cfg"][2] = self.size_byte(g)
        return s


if __name__ == "__main__":
    Core().main(sys.argv)

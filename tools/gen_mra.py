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
    "cosmccop": (V_M84V35, 1), "kengo": (V_M84V35, 2),            # M84-D-B, V35 main CPU; 2 = Nanao opcode decryption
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
        ("cosmccop", "empty_init"): MACHINE["cosmccop"],
        ("kengo", "empty_init"): MACHINE["kengo"],
        ("poundfor", "empty_init"): MACHINE["poundfor"],
        ("lohtb", "empty_init"): MACHINE["lohtb"],
    }
    SKIP = {}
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
    # last boot-time table write, frames, measured in the core (board_tb +hsw, 2026-12-12; the core lags MAME 1.13-1.39x)
    HISCORE_INIT_FRAME = {
        "bchopper": 620, "mrheli": 622,
        "airduel": 257, "airdueljm72": 764, "airduelm72": 764, "airduelu": 393, "cosmccop": 318, "dbreed": 573,
        "dbreedjm72": 566, "dbreedm72": 543, "dkgensan": 788, "dkgensana": 598, "dkgensanm72": 194,
        "dkgensanm82": 598, "gallop": 565, "gallopm72": 655, "hharry": 598, "hharryb": 598, "hharryb2": 598,
        "hharryu": 598, "imgfight": 591, "imgfightj": 592, "imgfightjb": 592, "kengo": 607, "kengoj": 607,
        "loht": 628, "lohtb2": 629, "lohtb3": 628, "lohtj": 629, "ltswords": 607, "majtitle": 475, "majtitlej": 475,
        "nspirit": 646, "nspiritj": 649, "poundfor": 837, "poundforj": 837, "poundforu": 837, "rtype": 392,
        "rtype2": 528, "rtype2j": 528, "rtype2jc": 528, "rtype2m82b": 528, "rtypeb": 208, "rtypej": 392,
        "rtypejp": 578, "rtypem82b": 342, "rtypeu": 392, "xmultipl": 607, "xmultiplm72": 794,
    }
    HISCORE_OWN_FIRST = True
    # MACHINE_NOT_WORKING in MAME but built and shipped here (a plain run must write them too)
    WORKING_HERE = {"rtypem82b", "rtype2m82b", "hharryb2"}
    # Sets with no hiscore.dat entry of their own (or a wrong one): the layout checked in MAME (sentinels at frame
    # 1500 and the boot-time writes, 2026-12-12). gallop: hiscore.dat's "gallop" is the M72-board version (MAME's
    # gallopm72); the M84 V35 gallop keeps cosmccop's table. Bootlegs / conversions: the parent's table at their board's
    # work RAM. dkgensana: the hharryu sentinels.
    HISCORE_OWN = {
        "gallop":     ["@:maincpu,program,e3c5e,6e,10,41", "@:maincpu,program,e3d72,3,10,06",
                       "@:maincpu,program,e3d18,3c,00,5a"],
        "gallopm72":  ["@:maincpu,program,a3d00,6e,10,41", "@:maincpu,program,a3e14,3,10,06",
                       "@:maincpu,program,a3dba,3c,00,5a"],
        "rtypem82b":  ["@:maincpu,program,d2f4e,71,45,20"],
        "rtype2m82b": ["@:maincpu,program,d3834,82,00,41", "@:maincpu,program,d38c2,7,f3,30"],
        "dkgensana":  ["@:maincpu,program,e09a0,9f,00,20", "@:maincpu,program,e0a40,3,00,00"],
        "hharryb2":   ["@:maincpu,program,e09a0,9f,40,20", "@:maincpu,program,e0a40,3,40,02"],
        "imgfightjb": ["@:maincpu,program,a334f,78,09,20"],
        "ltswords":   ["@:maincpu,program,e09f2,82,10,20"],
        "kengoj":     ["@:maincpu,program,e09f2,82,10,20"],
    }
    # hiscore.dat lines the save port cannot use: rtype2's one-byte checks of on-screen text in video RAM (D01xx) and
    # dbreed's 88959, a counter (MAME: written every frame) - both gates for MAME's plugin, not score data
    HISCORE_DROP = {"rtype2": ("d01",), "rtype2j": ("d01",), "rtype2jc": ("d01",), "dbreed": ("88959",)}
    FOUR_PLAYERS = True
    PORT_SLOTS = 6

    def __init__(self):
        super().__init__()
        self.hiscores.update(self.HISCORE_OWN)
        for name, pre in self.HISCORE_DROP.items():
            self.hiscores[name] = [l for l in self.hiscores[name] if not l.split(",")[2].startswith(pre)]

    def hiscore_addr(self, g, a):
        """hiscore.dat address -> offset in work RAM (the board's hs port: 16 KB, base per machine as m72_board.sv)"""
        v, m = MACHINE[g["machine"]]
        base = 0xA0000
        if v == V_M72:
            base = {1: 0x40000, 6: 0x80000, 7: 0x90000, 8: 0x90000}.get(m, 0xA0000)
        elif v == V_M81:
            base = {2: 0x9C000, 3: 0x88000}.get(m, 0xA0000)
        elif v in (V_M84, V_M85, V_M84V35):
            base = 0xE0000
        elif v == V_M82:
            base = 0xD0000
        if not base <= a < base + 0x4000:
            raise SystemExit(f'{g["name"]}: hiscore address {a:05X} outside work RAM {base:05X}-{base + 0x3FFF:05X}')
        return a - base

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

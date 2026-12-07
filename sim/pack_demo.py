#!/usr/bin/env python3

import hashlib
from itertools import groupby
from pathlib import Path
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

def write_rom(root, image):
    rom = ET.SubElement(root, "rom", index="0", md5=hashlib.md5(image).hexdigest())
    pending = bytearray()

    def flush():
        for offset in range(0, len(pending), 96):
            ET.SubElement(rom, "part").text = pending[offset:offset + 96].hex(" ").upper()
        pending.clear()

    for byte, run in groupby(image):
        count = sum(1 for _ in run)
        if count >= 12:
            flush()
            ET.SubElement(rom, "part", repeat=str(count)).text = f"{byte:02X}"
        else:
            pending.extend(bytes([byte]) * count)
    flush()

def write_dips(root):
    switches = ET.SubElement(root, "switches", default="FF,9D")
    for name, bits, labels, values in (
        ("Energy loss", "3", "Slow,Fast", "1,0"),
        ("Invulnerability", "4", "Off,On", "1,0"),
        ("Weapons on death", "5", "Keep,Lose", "0,1"),
        ("Difficulty", "6", "Normal,Hard", "1,0"),
        ("Shot range", "7", "Short,Long", "1,0"),
        ("Lives", "8,10", "1,2,3,4,5,6,7,Infinite", "7,6,5,4,3,2,1,0"),
        ("Coinage", "11,12", "3 coins / 1 credit,2 coins / 1 credit,1 coin / 1 credit,1 coin / 2 credits", "0,1,3,2"),
        ("Cabinet", "13", "Upright,Cocktail", "0,1"),
        ("Demo sounds", "14", "On,Off", "0,1"),
        ("Bonus life", "15", "30k then every 50k,50k then every 80k", "1,0"),
    ):
        ET.SubElement(switches, "dip", name=name, bits=bits, ids=labels, values=values)

def main(simulator, destination):
    with tempfile.TemporaryDirectory() as work:
        source = Path(work) / "scene.bin"
        subprocess.run([str(Path(simulator).resolve()), "--export-av-demo", str(source)], check=True)
        image = source.read_bytes()

    if len(image) != 0x32820:
        raise ValueError(f"Unexpected ROM image length: {len(image)}")
    root = ET.Element("misterromdescription")
    ET.SubElement(root, "name").text = "Flower - Audio and Video Test"
    ET.SubElement(root, "setname").text = "flower_f5_demo"
    ET.SubElement(root, "rbf").text = "Arcade-Flower"
    write_rom(root, image)
    write_dips(root)
    ET.indent(root, space="  ")
    Path(destination).write_text(ET.tostring(root, encoding="unicode") + "\n", encoding="utf-8")

if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: pack_demo.py <simulator> <output.mra>")
    main(*sys.argv[1:])

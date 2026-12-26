"""Tests of the engine through its C API.

    ENGINE_LIB=build/libslicer_engine.so ENGINE_RESOURCES=resources python3 test/test_engine.py

With ELEGOO_SLICER=/opt/slicer (made by scripts/install-desktop.sh) the G-code is also
compared with the one of the official application.
"""
import collections
import gettext
import json
import math
import os
import pathlib
import re
import resource
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import zipfile

from engine import Engine, EngineError

ROOT = pathlib.Path(__file__).resolve().parents[2]
FIXTURES = ROOT / "app" / "test" / "fixtures"
CUBE, TSHAPE = FIXTURES / "cube-30mm.stl", FIXTURES / "tshape.stl"
LIBRARY, RESOURCES = os.environ["ENGINE_LIB"], os.environ["ENGINE_RESOURCES"]
OUTPUT = os.environ.get("ENGINE_TEST_OUTPUT")  # pictures are kept there when set

work = tempfile.mkdtemp(prefix="engine-test-")
engine = None


def setUpModule():
    global engine
    engine = Engine(LIBRARY, RESOURCES, f"{work}/data", f"{work}/temp")
    engine.lib.sc_view_resize(engine.handle, 900, 1200)


def tearDownModule():
    engine.close()
    shutil.rmtree(work, ignore_errors=True)


def picture(name):
    return engine.picture(file=f"{OUTPUT}/{name}.png" if OUTPUT else None)


def reset():
    engine("paint.end", keep=False)
    engine("clear")
    for kind in ("printer", "print", "filament"):
        engine("preset.discard", type=kind)
    engine("printer.select", preset="Elegoo Centauri 2 0.4 nozzle")


def write_stl(path, triangles):
    with open(path, "wb") as file:
        file.write(b"\0" * 80 + struct.pack("<I", len(triangles)))
        for triangle in triangles:
            file.write(struct.pack("<12fH", 0, 0, 0, *(c for p in triangle for c in p), 0))


def box_triangles(x0, y0, z0, x1, y1, z1):
    v = [(x, y, z) for z in (z0, z1) for y in (y0, y1) for x in (x0, x1)]
    faces = [(0, 2, 3, 1), (4, 5, 7, 6), (0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5)]
    return [t for a, b, c, d in faces for t in ((v[a], v[b], v[c]), (v[a], v[c], v[d]))]


class Presets(unittest.TestCase):
    def setUp(self):
        reset()

    def test_a_filament_that_is_not_there(self):
        reset()
        object = engine("shape.add", shape="cube", size=20)["objects"][0]["id"]
        for key in ("sparse_infill_filament_id", "support_filament"):
            with self.assertRaisesRegex(EngineError, "Invalid value"):
                engine("config.set", type="print", values={key: 2})
            with self.assertRaisesRegex(EngineError, "Invalid value"):
                engine("object.config", object=object, key=key, value=2)
        engine("filaments.set", slots=[{"preset": "Elegoo PLA @EC2", "color": c} for c in ("#FFFFFF", "#000000")])
        engine("object.config", object=object, key="sparse_infill_filament_id", value=2)
        self.assertEqual(engine("scene")["usedFilaments"], [1, 2])

    def test_nothing_is_not_a_value(self):
        """An empty field for each filament or extruder used to make everything after it fail."""
        reset()
        for type, key in (("filament", "temperature_vitrification"), ("filament", "nozzle_temperature"), ("printer", "retraction_length"), ("printer", "printable_area")):
            before = engine("config", type=type)["values"]
            for nothing in ("", []):
                with self.subTest(key=key, nothing=nothing), self.assertRaises(EngineError):
                    engine("config.set", type=type, values={key: nothing})
                self.assertEqual(engine("config", type=type)["values"], before)
        with self.assertRaises(EngineError):
            engine("config.set", type="printer", values={"printer_technology": "SLA"})
        for flat in ("0x0", "0x0,100x0", "0x0,100x0,200x0"):
            with self.assertRaises(EngineError):
                engine("config.set", type="printer", values={"printable_area": flat})
        engine("shape.add", shape="cube", size=20)
        self.assertGreater(engine("slice")["time"], 0)
        engine("config.set", type="filament", values={"compatible_prints": []})  # there may be none of these
        engine("preset.discard", type="filament")

    def test_printers(self):
        printers = {p["name"]: p for p in engine("printers")}
        self.assertIn("Elegoo Centauri 2", printers)
        self.assertIn("Elegoo Neptune 4 Pro", printers)
        self.assertEqual({v["nozzle"] for v in printers["Elegoo Centauri 2"]["variants"]}, {"0.2", "0.4", "0.6", "0.8"})
        self.assertTrue(os.path.exists(printers["Elegoo Centauri 2"]["cover"]))

    def test_every_printer_has_usable_presets(self):
        for printer in engine("printers"):
            for variant in printer["variants"]:
                with self.subTest(variant["preset"]):
                    state = engine("printer.select", preset=variant["preset"])
                    self.assertEqual(state["printer"]["preset"], variant["preset"])
                    self.assertTrue(state["prints"] and state["filamentPresets"])
                    self.assertIn(state["print"]["preset"], [p["name"] for p in state["prints"]])
                    self.assertIn(state["filaments"][0]["preset"], [p["name"] for p in state["filamentPresets"]])

    def test_defaults(self):
        state = engine("presets")
        self.assertEqual(state["print"]["preset"], "0.20mm Standard @Elegoo C2 0.4 nozzle")
        self.assertEqual(state["printer"]["size"], [256, 256, 256])
        # The plate decides the bed temperature: a wrong one ruins the first layer.
        self.assertEqual(state["plate"], "Textured PEI Plate")

    def test_settings(self):
        values = engine("config", type="print")
        self.assertEqual(values["values"]["layer_height"], "0.2")
        self.assertIn("support_type", values["disabled"] + values["hidden"])
        engine("config.set", type="print", values={"enable_support": True, "wall_loops": 4})
        values = engine("config", type="print")
        self.assertEqual(values["values"]["wall_loops"], "4")
        self.assertIn("wall_loops", values["saved"])
        self.assertNotIn("support_type", values["disabled"] + values["hidden"])
        self.assertTrue(engine("presets")["print"]["dirty"])
        with self.assertRaises(EngineError):
            engine("config.set", type="print", values={"wall_loops": -3})
        with self.assertRaises(EngineError):
            engine("config.set", type="print", values={"no_such_option": 1})

    def test_linked_settings_ask(self):
        # Spiral vase needs other settings: the desktop asks, so do we.
        reply = engine("config.set", type="print", values={"spiral_mode": True, "enable_support": True})
        self.assertIn("question", reply)
        self.assertEqual(engine("config", type="print")["values"]["spiral_mode"], "0")
        reply = engine("config.set", type="print", values={"spiral_mode": True, "enable_support": True}, answers=[True])
        self.assertIn("wall_loops", reply["changed"])
        self.assertEqual(engine("config", type="print")["values"]["wall_loops"], "1")

    def test_layout_covers_known_settings(self):
        for kind in ("print", "filament", "printer"):
            known = {d["key"] for d in engine("definitions", type=kind)}
            shown = {k for p in engine("layout", type=kind) for g in p["groups"] for line in g["lines"] for k in line["keys"]}
            self.assertFalse({k for k in shown if k not in known}, kind)

    def test_user_preset(self):
        engine("config.set", type="print", values={"wall_loops": 5})
        state = engine("preset.save", type="print", name="Mes parois")
        self.assertEqual(state["print"]["preset"], "Mes parois")
        self.assertIn("Mes parois", [p["name"] for p in state["prints"] if p["user"]])
        engine("print.select", preset="0.20mm Standard @Elegoo C2 0.4 nozzle")
        self.assertEqual(engine("config", type="print")["values"]["wall_loops"], "2")
        engine("print.select", preset="Mes parois")
        self.assertEqual(engine("config", type="print")["values"]["wall_loops"], "5")
        state = engine("preset.delete", type="print", name="Mes parois")
        self.assertNotIn("Mes parois", [p["name"] for p in state["prints"]])
        with self.assertRaises(EngineError):
            engine("preset.delete", type="print", name="0.20mm Standard @Elegoo C2 0.4 nozzle")

    def test_changes_follow_to_another_profile(self):
        values = {"wall_loops": 6, "enable_support": True, "layer_height": 0.18, "outer_wall_speed": 42}
        def chosen():
            found = engine("config", type="print")["values"]
            return [str(found[k][0] if isinstance(found[k], list) else found[k]) for k in values]
        engine("config.set", type="print", values=values)
        state = engine("print.select", preset="0.12mm Fine @Elegoo C2 0.4 nozzle", keep=True)
        self.assertTrue(state["print"]["dirty"])
        self.assertEqual(chosen(), ["6", "1", "0.12", "42"])
        state = engine("printer.select", preset="Elegoo Centauri 2 0.6 nozzle", keep=True)
        self.assertEqual((state["printer"]["nozzle"], chosen()[:2]), ("0.6", ["6", "1"]))
        engine("printer.select", preset="Elegoo Centauri 2 0.4 nozzle")
        engine("print.select", preset="0.16mm Optimal @Elegoo C2 0.4 nozzle")
        self.assertEqual(chosen()[:3], ["2", "0", "0.16"])

    def test_session(self):
        engine("config.set", type="print", values={"wall_loops": 6})
        engine("filaments.set", slots=[{"preset": "Elegoo PLA @EC2", "color": "#112233"}, {"preset": "Elegoo PETG @EC2", "color": "#FFEEDD"}])
        saved = json.loads(json.dumps(engine("session")))
        reset()
        state = engine("session.restore", **saved)
        self.assertEqual([f["color"] for f in state["filaments"]], ["#112233", "#FFEEDD"])
        self.assertEqual(engine("config", type="print")["values"]["wall_loops"], "6")

    def test_session_with_little_in_it(self):
        for saved in ({}, {"printer": "Gone 0.4 nozzle"}):
            state = engine("session.restore", **saved)
            self.assertTrue(state["filaments"], saved)
        state = engine("session.restore", printer="Elegoo Centauri 2 0.6 nozzle")
        self.assertEqual(state["printer"]["preset"], "Elegoo Centauri 2 0.6 nozzle")
        self.assertIn("0.6 nozzle", engine("config", type="print")["preset"])

    def test_french(self):
        engine("language", code="fr")
        try:
            names = {d["key"]: d["label"] for d in engine("definitions", type="print")}
            self.assertEqual(names["layer_height"], "Hauteur de couche")
        finally:
            engine("language", code="en")


class French(unittest.TestCase):
    """The app is in French: nothing the engine says may stay in English. What ElegooSlicer does not translate goes in i18n/fr.po."""

    maxDiff = None
    SOURCES = [p for p in sorted((ROOT / "engine" / "src").rglob("*.cpp")) if p.name != "i18n.cpp"]
    TEXT = r'((?:"(?:[^"\\\n]|\\.)*"\s*)+)'
    CODE = re.compile(r"[a-z0-9]+(-[a-z0-9]+)+")

    def setUp(self):
        reset()
        engine("language", code="fr")
        self.addCleanup(engine, "language", code="en")

    def texts(self, before):
        for path in self.SOURCES:
            for found in re.finditer(before + r"\(\s*" + self.TEXT, path.read_text()):
                yield path.name, "".join(json.loads(f'"{part}"') for part in re.findall(r'"((?:[^"\\\n]|\\.)*)"', found[1]))

    def test_every_message(self):
        with open(pathlib.Path(RESOURCES) / "i18n" / "fr" / "ElegooSlicer.mo", "rb") as file:
            known = {text if isinstance(text, str) else text[0] for text in gettext.GNUTranslations(file)._catalog}
        said = set(self.texts(r"\btr"))
        self.assertGreater(len(said), 60)
        said |= {(name, text) for name, text in self.texts(r"UserError") if not self.CODE.fullmatch(text)}
        self.assertEqual([], sorted((name, text) for name, text in said if text not in known))

    def test_every_code(self):
        """Some messages are codes, that the app has its own words for."""
        words = (ROOT / "app" / "lib" / "state" / "studio.dart").read_text()
        words = words[words.index("static const _words = {"):]
        words = set(re.findall(r"^    '([a-z-]+)':", words[:words.index("  };")], re.M))
        codes = {text for _, text in self.texts(r"UserError") if self.CODE.fullmatch(text)}
        self.assertGreater(len(codes), 20)
        self.assertEqual(set(), codes - words)

    # The same word in both languages, or a name.
    SAME = re.compile(
        r"Support|Auto|Condition|Contour|Extrusion|Perlin|Voronoi|Zig Zag|Triangles|TPMS-D|TPMS-FK|Style|Type|Timelapse|Rectangle|Notes|Normal( \(auto\))?|"
        r"Filament|Minimal|Klipper|RepRapFirmware|Repetier|Marlin 2|[A-Z0-9]+(_EI)?|HRC|CoreXY|Hbot|Delta|Type [12]|CoPE|[A-Z0-9]+-[A-Z0-9]+(-[A-Z]+)?|(\d+ )?(mm[²³]?|g/cm|g|ms|Hz|°C|s|min|h|W)\b.*")

    def test_every_setting(self):
        """The names, the explanations and the choices of the settings that have a place on the screen."""
        same = {}
        for kind in ("print", "filament", "printer"):
            shown, read = {"layout"}, {}
            for code in ("en", "fr"):
                engine("language", code=code)
                texts = read[code] = {}
                for number, page in enumerate(engine("layout", type=kind)):
                    texts["layout", number] = page["title"]
                    for at, group in enumerate(page["groups"]):
                        texts["layout", number, at] = group["title"]
                        for which, line in enumerate(group["lines"]):
                            shown.update(line["keys"])
                            texts["layout", number, at, which] = line.get("label") or ""
                            texts["layout", number, at, which, "help"] = line.get("help") or ""
                for definition in engine("definitions", type=kind):
                    key = definition["key"]
                    for what in ("label", "fullLabel", "help", "unit"):
                        texts[key, what] = definition.get(what) or ""
                    for value, name in definition.get("choices") or []:
                        texts[key, value] = name
            for place, text in read["en"].items():
                if place[0] in shown and text and read["fr"][place] == text and re.search("[A-Za-z]", text) and not self.SAME.fullmatch(text):
                    same[(kind, *place)] = text
        self.assertEqual({}, same)

    def test_what_is_refused(self):
        def refused(method, **arguments):
            with self.assertRaises(EngineError) as refusal:
                engine(method, **arguments)
            return str(refusal.exception)

        self.assertEqual("Valeur impossible", refused("config.set", type="print", values={"layer_height": ""}))
        self.assertEqual("Cet objet n’est plus là.", refused("delete", instances=[987654321]))
        self.assertEqual("Ce plateau n’est plus là.", refused("plate.delete", plate=35))
        self.assertEqual("Ce profil n’existe plus : Gone", refused("printer.select", preset="Gone"))
        engine("model.add", path=str(CUBE))
        engine("config.set", type="print", values={"outer_wall_line_width": 0.01})
        self.assertRegex(refused("slice"), "argeur de ligne")

    def test_no_room_left_on_the_phone(self):
        engine("model.add", path=str(CUBE))
        before, handler = resource.getrlimit(resource.RLIMIT_FSIZE), signal.signal(signal.SIGXFSZ, signal.SIG_IGN)
        try:
            resource.setrlimit(resource.RLIMIT_FSIZE, (100_000, before[1]))
            with self.assertRaises(EngineError) as refusal:
                engine("slice")
        finally:
            resource.setrlimit(resource.RLIMIT_FSIZE, before)
            signal.signal(signal.SIGXFSZ, handler)
        self.assertEqual("disk-full", str(refusal.exception))
        self.assertGreater(engine("slice")["time"], 60, "once there is room again")


class Profiles(unittest.TestCase):
    """Those of the user, which come from the desktop and go back to it."""

    PRINT, FILAMENT, PRINTER = "0.20mm Standard @Elegoo C2 0.4 nozzle", "Elegoo PLA @EC2", "Elegoo Centauri 2 0.4 nozzle"

    def setUp(self):
        self.forget()
        self.folder = pathlib.Path(tempfile.mkdtemp(dir=work))

    tearDown = lambda self: self.forget()

    def forget(self):
        reset()
        for profile in engine("profiles"):
            engine("preset.delete", type=profile["type"], name=profile["name"])
        engine("print.select", preset=self.PRINT)

    def mine(self):
        return {(p["type"], p["name"]) for p in engine("profiles")}

    def make_three(self):
        engine("config.set", type="printer", values={"machine_start_gcode": "G28 ; mine"})
        engine("preset.save", type="printer", name="Ma Centauri")
        engine("config.set", type="print", values={"wall_loops": 5})
        engine("preset.save", type="print", name="Mes parois")
        engine("filaments.set", slots=[{"preset": self.FILAMENT, "color": "#112233"}])
        engine("config", type="filament", slot=0)
        engine("config.set", type="filament", slot=0, values={"nozzle_temperature": 217})
        engine("preset.save", type="filament", name="Mon PLA")
        return {("printer", "Ma Centauri"), ("print", "Mes parois"), ("filament", "Mon PLA")}

    def test_there_and_back(self):
        three = self.make_three()
        self.assertEqual(self.mine(), three)
        self.assertTrue(all(p["used"] and p["fits"] and p["parent"] for p in engine("profiles")))
        path = self.folder / "profils.zip"
        self.assertEqual(engine("profiles.export", path=str(path)), 3)
        with zipfile.ZipFile(path) as archive:
            self.assertEqual(sorted(archive.namelist()), ["filament/Mon PLA.json", "print/Mes parois.json", "printer/Ma Centauri.json"])
            content = json.loads(archive.read("print/Mes parois.json"))
            self.assertEqual((content["name"], content["from"], content["inherits"], content["wall_loops"]), ("Mes parois", "User", self.PRINT, "5"))
            self.assertLess(len(content), 20)  # what differs, as the desktop writes them
        self.forget()
        self.assertEqual(self.mine(), set())
        reply = engine("profiles.import", files=[{"path": str(path), "name": "profils.zip"}])
        self.assertEqual({(p["type"], p["name"]) for p in reply["done"]}, three)
        self.assertEqual((reply["exists"], reply["failed"], self.mine()), ([], [], three))
        engine("printer.select", preset="Ma Centauri")
        self.assertEqual(engine("config", type="printer")["values"]["machine_start_gcode"], "G28 ; mine")
        state = engine("print.select", preset="Mes parois")
        self.assertEqual(engine("config", type="print")["values"]["wall_loops"], "5")
        self.assertIn("Mon PLA", [p["name"] for p in state["filamentPresets"] if p["user"]])
        engine("filaments.set", slots=[{"preset": "Mon PLA", "color": "#112233"}])
        self.assertEqual(engine("config", type="filament", slot=0)["values"]["nozzle_temperature"][0], "217")

    def test_after_a_restart(self):
        self.make_three()
        script = "import json, sys; from engine import Engine; e = Engine(*sys.argv[1:]); print('>>', json.dumps(e('profiles'))); e.close()"
        reply = subprocess.run([sys.executable, "-c", script, LIBRARY, RESOURCES, f"{work}/data", f"{work}/temp2"], capture_output=True, text=True,
                               check=True, cwd=pathlib.Path(__file__).parent)
        found = json.loads(re.search(r"^>> (.*)$", reply.stdout, re.M)[1])
        self.assertEqual({(p["type"], p["name"]) for p in found}, self.mine())

    def test_one_alone(self):
        self.make_three()
        path = self.folder / "Mes parois.json"
        self.assertEqual(engine("profiles.export", path=str(path), profiles=[{"type": "print", "name": "Mes parois"}]), 1)
        content = json.loads(path.read_text())
        self.assertEqual(content["name"], "Mes parois")
        content["wall_loops"] = "7"
        path.write_text(json.dumps(content))
        given = [{"path": str(path), "name": path.name}]
        reply = engine("profiles.import", files=given)
        self.assertEqual((reply["done"], reply["exists"]), ([], [{"type": "print", "name": "Mes parois"}]))
        self.assertEqual(engine("config", type="print")["values"]["wall_loops"], "5")
        reply = engine("profiles.import", files=given, replace=True)
        self.assertEqual(reply["done"], [{"type": "print", "name": "Mes parois"}])
        self.assertEqual(engine("config", type="print")["values"]["wall_loops"], "7")  # it was in use

    def test_what_cannot_be_read(self):
        def reply(name, content):
            path = self.folder / "file.json"
            path.write_text(content if isinstance(content, str) else json.dumps(content))
            found = engine("profiles.import", files=[{"path": str(path), "name": name}])
            self.assertEqual((found["done"], found["exists"]), ([], []))
            return found["failed"]

        self.assertEqual(reply("a.json", "{broken"), [{"file": "a.json", "why": "unreadable"}])
        self.assertEqual(reply("b.json", {"name": "X"}), [{"file": "b.json", "why": "unreadable"}])
        self.assertEqual(reply("c.json", [1, 2]), [{"file": "c.json", "why": "unreadable"}])
        foreign = {"name": "Autre", "print_settings_id": "Autre", "inherits": "0.20mm Standard @Autre", "version": "1.0.0.0"}
        self.assertEqual(reply("d.json", foreign), [{"file": "Autre", "why": "parent", "parent": "0.20mm Standard @Autre"}])
        self.assertEqual(reply("e.json", {**foreign, "name": self.PRINT}), [{"file": self.PRINT, "why": "system"}])
        # Shared by hand, without its version.
        path = self.folder / "file.json"
        path.write_text(json.dumps({"name": "Partagé", "print_settings_id": "Partagé", "inherits": self.PRINT, "wall_loops": "3"}))
        self.assertEqual(engine("profiles.import", files=[{"path": str(path)}])["done"], [{"type": "print", "name": "Partagé"}])

    def test_rename(self):
        self.make_three()
        engine("config.set", type="print", values={"top_shell_layers": 9})  # not saved
        state = engine("preset.rename", type="print", name="Mes parois", to="Parois solides")
        self.assertEqual((state["print"]["preset"], state["print"]["dirty"]), ("Parois solides", True))
        values = engine("config", type="print")["values"]
        self.assertEqual((values["wall_loops"], values["top_shell_layers"]), ("5", "9"))
        engine("preset.discard", type="print")
        self.assertEqual(engine("config", type="print")["values"]["wall_loops"], "5")
        state = engine("preset.rename", type="filament", name="Mon PLA", to="PLA bleu")
        self.assertEqual(state["filaments"][0]["preset"], "PLA bleu")
        state = engine("preset.rename", type="printer", name="Ma Centauri", to="Atelier")
        self.assertEqual((state["printer"]["preset"], state["print"]["preset"]), ("Atelier", "Parois solides"))
        self.assertEqual(state["ownPrinters"], [{"preset": "Atelier", "model": "Elegoo Centauri 2", "nozzle": "0.4"}])
        self.assertEqual(self.mine(), {("printer", "Atelier"), ("print", "Parois solides"), ("filament", "PLA bleu")})
        folder = pathlib.Path(work, "data", "user", "default")
        self.assertEqual(sorted(p.name for p in folder.rglob("*.json")), ["Atelier.json", "PLA bleu.json", "Parois solides.json"])
        for bad in ("", "a/b", "Parois solides"):
            with self.assertRaises(EngineError):
                engine("preset.rename", type="print", name="Parois solides" if bad != "Parois solides" else self.PRINT, to=bad)

    def test_those_around_do_not_change_what_is_used(self):
        for name in ("A", "M", "Z"):
            engine("config.set", type="print", values={"wall_loops": 3 + "AMZ".index(name)})
            engine("preset.save", type="print", name=name)
        engine("print.select", preset="M")
        engine("config.set", type="print", values={"top_shell_layers": 9})
        def used(state):
            values = engine("config", type="print")
            return state["print"]["preset"], state["print"]["dirty"], values["values"]["wall_loops"], values["saved"].get("top_shell_layers")
        expected = ("M", True, "4", "5")
        self.assertEqual(used(engine("preset.rename", type="print", name="A", to="Y")), expected)
        self.assertEqual(used(engine("preset.rename", type="print", name="Y", to="B")), expected)
        self.assertEqual(used(engine("preset.delete", type="print", name="B")), expected)
        self.assertEqual(used(engine("preset.delete", type="print", name="Z")), expected)

    def test_a_deleted_profile_gives_way_to_its_parent(self):
        self.make_three()
        engine("print.select", preset="Mes parois")
        state = engine("preset.delete", type="print", name="Mes parois")
        self.assertEqual(state["print"]["preset"], self.PRINT)
        state = engine("preset.delete", type="filament", name="Mon PLA")
        self.assertEqual([f["preset"] for f in state["filaments"]], [self.FILAMENT])
        state = engine("preset.delete", type="printer", name="Ma Centauri")
        self.assertEqual((state["printer"]["preset"], state["print"]["preset"]), (self.PRINTER, self.PRINT))
        self.assertEqual(self.mine(), set())
        self.assertEqual(engine("config", type="printer")["saved"], {})

    def test_profiles_of_a_renamed_printer_follow(self):
        self.make_three()
        file = pathlib.Path(work, "data", "user", "default", "process", "Mes parois.json")
        # Saved for this printer alone.
        engine("config.set", type="print", values={"wall_loops": 6})
        content = json.loads(file.read_text())
        content["compatible_printers"] = ["Ma Centauri"]
        path = self.folder / "seul.json"
        path.write_text(json.dumps({**content, "name": "Pour elle", "print_settings_id": "Pour elle"}))
        engine("profiles.import", files=[{"path": str(path)}])
        engine("preset.rename", type="printer", name="Ma Centauri", to="Atelier")
        self.assertIn("Pour elle", [p["name"] for p in engine("presets")["prints"]])
        saved = json.loads(file.with_name("Pour elle.json").read_text())
        self.assertEqual(saved["compatible_printers"], ["Atelier"])

    def test_archives(self):
        path = self.folder / "download.zip"
        with zipfile.ZipFile(path, "w") as archive:
            archive.write(CUBE, "pieces/one.stl")
            archive.write(CUBE, "other/one.stl")
            archive.write(CUBE, "__MACOSX/._one.stl")
            archive.writestr("lisez-moi.txt", "bonjour")
            archive.writestr("../../out.stl", "no")
            archive.writestr("profil.json", "{}")
        found = engine("zip.list", path=str(path))
        self.assertFalse(found["project"])
        found = found["files"]
        self.assertEqual([(f["name"], f["kind"]) for f in found], [("one.stl", "model"), ("one.stl", "model"), ("out.stl", "model"), ("profil.json", "profile")])
        self.assertEqual(found[0]["bytes"], CUBE.stat().st_size)
        files = engine("zip.extract", path=str(path), files=[f["index"] for f in found[:3]], folder=str(self.folder / "x"))
        self.assertEqual(len({f["path"] for f in files}), 3)
        for file in files:
            self.assertTrue(pathlib.Path(file["path"]).resolve().is_relative_to(self.folder / "x"))
        self.assertEqual(pathlib.Path(files[1]["path"]).read_bytes(), CUBE.read_bytes())
        with self.assertRaises(EngineError):
            engine("zip.list", path=str(CUBE))
        engine("model.add", path=str(CUBE))
        engine("project.save", path=str(self.folder / "plate.3mf"))
        self.assertTrue(engine("zip.list", path=str(self.folder / "plate.3mf"))["project"])


class Plate(unittest.TestCase):
    def setUp(self):
        reset()

    def add(self, path=CUBE):
        result = engine("model.add", path=str(path))
        return next(o for o in result["scene"]["objects"] if o["id"] == result["objects"][-1])

    def assert_inside(self, scene):
        for item in scene["objects"]:
            for instance in item["instances"]:
                self.assertEqual(instance["state"], "inside", item["name"])

    def test_add_is_centered_on_the_plate(self):
        item = self.add()
        instance = item["instances"][0]
        self.assertEqual(item["name"], "cube-30mm")
        for axis, center in ((0, 128), (1, 128)):
            self.assertAlmostEqual((instance["min"][axis] + instance["max"][axis]) / 2, center, places=2)
        self.assertAlmostEqual(instance["min"][2], 0, places=4)
        self.assertAlmostEqual(instance["max"][2], 30, places=3)

    def test_second_object_does_not_overlap(self):
        self.add()
        self.add(TSHAPE)
        scene = engine("scene")
        self.assert_inside(scene)
        a, b = (o["instances"][0] for o in scene["objects"])
        self.assertTrue(any(a["max"][i] < b["min"][i] or b["max"][i] < a["min"][i] for i in (0, 1)))

    def test_a_height_that_was_asked_for_is_kept(self):
        ids = [self.add()["instances"][0]["id"]]
        low = lambda scene: scene["objects"][0]["instances"][0]["min"][2]
        self.assertAlmostEqual(low(engine("move", instances=ids, delta=[0, 0, 5])), 0, places=4)
        self.assertAlmostEqual(low(engine("move", instances=ids, delta=[0, 0, 5], lift=True)), 5, places=4)
        self.assertAlmostEqual(low(engine("move", instances=ids, delta=[3, 0, 0])), 5, places=4)
        self.assertAlmostEqual(low(engine("rotate", instances=ids, axis=[0, 0, 1], angle=30)), 5, places=4)
        # Back on the plate, it stays there as before.
        self.assertAlmostEqual(low(engine("move", instances=ids, delta=[0, 0, -5], lift=True)), 0, places=4)
        self.assertAlmostEqual(low(engine("move", instances=ids, delta=[0, 0, 5])), 0, places=4)

    def test_transformations(self):
        instance = self.add(TSHAPE)["instances"][0]
        size = [instance["max"][i] - instance["min"][i] for i in range(3)]
        ids = [instance["id"]]
        moved = engine("move", instances=ids, delta=[10, -5, 0])["objects"][0]["instances"][0]
        self.assertAlmostEqual(moved["offset"][0] - instance["offset"][0], 10, places=4)
        turned = engine("rotate", instances=ids, axis=[1, 0, 0], angle=90)["objects"][0]["instances"][0]
        self.assertAlmostEqual(turned["max"][2] - turned["min"][2], size[1], places=2)
        self.assertAlmostEqual(turned["min"][2], 0, places=3)
        scaled = engine("scale", instances=ids, by=[2, 2, 2])["objects"][0]["instances"][0]
        self.assertAlmostEqual(scaled["max"][2] - scaled["min"][2], 2 * size[1], places=2)
        engine("mirror", instances=ids, axis=0)
        reset_scene = engine("reset", instances=ids)["objects"][0]["instances"][0]
        self.assertAlmostEqual(reset_scene["max"][2] - reset_scene["min"][2], size[2], places=2)

    def test_undo_redo(self):
        instance = self.add()["instances"][0]
        engine("move", instances=[instance["id"]], delta=[20, 0, 0])
        scene = engine("undo")
        self.assertAlmostEqual(scene["objects"][0]["instances"][0]["offset"][0], instance["offset"][0], places=4)
        scene = engine("undo")
        self.assertEqual(scene["objects"], [])
        engine("redo")
        scene = engine("redo")
        self.assertAlmostEqual(scene["objects"][0]["instances"][0]["offset"][0], instance["offset"][0] + 20, places=4)
        self.assertIsNone(scene["redo"])

    def test_lay_on_face(self):
        instance = self.add(TSHAPE)["instances"][0]
        engine("rotate", instances=[instance["id"]], axis=[1, 1, 0], angle=33)
        a = math.radians(33)
        # The original underside points somewhere sideways: put it back on the plate.
        k, v = (1 / math.sqrt(2), 1 / math.sqrt(2), 0), (0, 0, -1)
        cross = (k[1] * v[2] - k[2] * v[1], k[2] * v[0] - k[0] * v[2], k[0] * v[1] - k[1] * v[0])
        dot = sum(x * y for x, y in zip(k, v))
        normal = [v[i] * math.cos(a) + cross[i] * math.sin(a) + k[i] * dot * (1 - math.cos(a)) for i in range(3)]
        flat = engine("layflat", instance=instance["id"], normal=normal)["objects"][0]["instances"][0]
        self.assertAlmostEqual(flat["max"][2] - flat["min"][2], instance["max"][2] - instance["min"][2], places=2)

    def test_auto_orientation(self):
        # The T needs supports under its arms, unless it lies on its side: 10 mm thick.
        instance = self.add(TSHAPE)["instances"][0]
        engine("rotate", instances=[instance["id"]], axis=[0, 1, 0], angle=25)
        done = engine("orient", instances=[instance["id"]])["objects"][0]["instances"][0]
        self.assertAlmostEqual(done["max"][2] - done["min"][2], 10, places=2)

    def test_copies_arrange_and_fill(self):
        item = self.add()
        scene = engine("duplicate", objects=[item["id"]], copies=5)
        self.assertEqual(len(scene["objects"][0]["instances"]), 6)
        self.assert_inside(scene)
        scene = engine("fill", objects=[item["id"]], distance=5)
        self.assertGreater(len(scene["objects"][0]["instances"]), 30)
        self.assert_inside(scene)
        picture("fill")

    def test_fill_around_the_others(self):
        """They stay where they are: the last one placed used to be pushed off the plate."""
        engine("shape.add", shape="cone", name="Cône")
        engine("shape.add", shape="cube", name="Cube", size=[20, 20, 20])
        cone, cube = engine("scene")["objects"]
        engine("move", instances=[cone["instances"][0]["id"]], delta=[-60, 35, 0])
        before = engine("scene")["objects"][0]["instances"][0]
        engine("printable", instances=[cube["instances"][0]["id"]], value=False)  # and yet it is wanted
        scene = engine("fill", objects=[cube["id"]])
        picture("fill-around")
        cone, cube = scene["objects"]
        self.assertEqual((cone["instances"][0]["min"], cone["instances"][0]["max"]), (before["min"], before["max"]))
        self.assertGreater(len(cube["instances"]), 60)
        self.assertTrue(all(i["printable"] for i in cube["instances"]))
        self.assert_inside(scene)
        boxes = [i for item in scene["objects"] for i in item["instances"]]
        for k, a in enumerate(boxes):
            for b in boxes[:k]:
                self.assertFalse(all(a["min"][n] < b["max"][n] and b["min"][n] < a["max"][n] for n in range(2)), (a, b))
        # Nothing more fits: it says so, and changes nothing.
        with self.assertRaisesRegex(EngineError, "no-room"):
            engine("fill", objects=[cube["id"]])
        self.assertEqual(len(engine("scene")["objects"][1]["instances"]), len(cube["instances"]))

    def test_copies_that_lean_differently(self):
        """Each one is on the bed. They were lowered together: one of them was in the air, or below the bed on the next plate."""
        item = engine("shape.add", shape="cube", size=[20, 30, 60])["objects"][0]
        copies = engine("duplicate", objects=[item["id"]], copies=2)["objects"][0]["instances"]
        for scene in (
            engine("layflat", instance=copies[1]["id"], normal=[1, 0, 0]),
            engine("rotate", instances=[copies[2]["id"]], axis=[0, 1, 0], angle=40),
            engine("duplicate", objects=[item["id"]], copies=40),
        ):
            for plate in range(len(scene["plates"])):
                for instance in engine("plate.select", plate=plate)["objects"][0]["instances"]:
                    self.assertAlmostEqual(instance["min"][2], 0, places=3)
            engine("plate.select", plate=0)
        self.assertEqual({round(i["max"][2]) for i in scene["objects"][0]["instances"]} | {60, 20, 59}, {60, 20, 59})

    def test_different_objects_never_overlap(self):
        def gap(a, b):
            return max(max(a["min"][k] - b["max"][k], b["min"][k] - a["max"][k]) for k in (0, 1))

        for i in range(12):
            self.add(TSHAPE if i % 3 == 1 else CUBE)
            scene = engine("scene")
            boxes = [instance for item in scene["objects"] for instance in item["instances"]]
            self.assertTrue(all(gap(boxes[-1], other) > 1 for other in boxes[:-1]), i)
        self.assert_inside(scene)
        for arrangement in ({}, {"rotate": True}, {"distance": 4}):
            scene = engine("arrange", **arrangement)
            boxes = [instance for item in scene["objects"] for instance in item["instances"]]
            for i, a in enumerate(boxes):
                self.assertTrue(all(gap(a, b) > 1 for b in boxes[:i]), arrangement)
            self.assert_inside(scene)

    def test_too_many_objects_are_reported(self):
        item = self.add()
        engine("scale", instances=[item["instances"][0]["id"]], by=[5, 5, 5])
        self.assertIn("note", engine("duplicate", objects=[item["id"]], copies=4))

    def test_split_and_merge(self):
        path = f"{work}/two.stl"
        write_stl(path, box_triangles(0, 0, 0, 10, 10, 10) + box_triangles(20, 0, 0, 35, 10, 5))
        item = self.add(path)
        parts = engine("split.parts", object=item["id"])
        self.assertEqual(len(parts["objects"][0]["volumes"]), 2)
        engine("undo")
        scene = engine("split.objects", object=engine("scene")["objects"][0]["id"])
        self.assertEqual(len(scene["objects"]), 2)
        merged = engine("merge", objects=[o["id"] for o in scene["objects"]])
        self.assertEqual([len(o["volumes"]) for o in merged["objects"]], [2])
        box = merged["objects"][0]["instances"][0]
        self.assertAlmostEqual(box["max"][0] - box["min"][0], 35, places=2)
        with self.assertRaises(EngineError):
            engine("split.objects", object=self.add()["id"])

    def test_mirrored_then_turned(self):
        """The core takes such a shape for one without thickness."""
        for mirror in range(3):
            for turn in ([1, 0, 0], [0, 1, 0], [0, 0, 1]):
                with self.subTest(mirror=mirror, turn=turn):
                    reset()
                    item = engine("shape.add", shape="cube", size=[40, 30, 20])["objects"][0]["instances"][0]["id"]
                    engine("mirror", instances=[item], axis=mirror)
                    before = engine("rotate", instances=[item], axis=turn, angle=90)["objects"][0]["instances"][0]
                    self.assertEqual([round(v, 4) for v in before["scale"]], [1, 1, 1])
                    after = engine("fit", instances=[item])["objects"][0]["instances"][0]
                    size = lambda box: [box["max"][i] - box["min"][i] for i in range(3)]
                    ratios = [a / b for a, b in zip(size(after), size(before))]
                    self.assertGreater(min(ratios), 5)
                    self.assertAlmostEqual(min(ratios), max(ratios), places=3)

    def test_something_enormous(self):
        """A file may bring a building. Nothing makes one here, and what would go through each of its millimetres is refused or stays short."""
        cube = engine("shape.add", shape="cube", size=20)["objects"][0]
        before = engine("scene")["objects"]
        for method, arguments in (("units", {"objects": [cube["id"]], "unit": "meter"}), ("scale", {"instances": [cube["instances"][0]["id"]], "by": [1, 1, 900]}),
                                  ("shape.add", {"object": cube["id"], "shape": "cube", "size": [10, 1e6, 10]}), ("shape.add", {"shape": "cube", "size": 1e6})):
            with self.subTest(method=method), self.assertRaisesRegex(EngineError, "ten-metres|Invalid value"):
                engine(method, **arguments)
            self.assertEqual(engine("scene")["objects"], before)
        reset()
        house = pathlib.Path(f"{work}/house.stl")
        write_stl(house, box_triangles(0, 0, 0, 20000, 20000, 9000) + box_triangles(30000, 0, 0, 50000, 20000, 9000))
        house = engine("model.add", path=str(house))["scene"]["objects"][0]
        turned = engine("rotate", instances=[house["instances"][0]["id"]], axis=[0, 0, 1], angle=30)  # it is no larger than before
        with self.assertRaisesRegex(EngineError, "paint-too-large"):
            engine("paint.begin", instance=house["instances"][0]["id"], kind="support")
        start = time.perf_counter()
        self.assertEqual(len(engine("split.objects", object=house["id"])["objects"]), 2)
        self.assertLess(time.perf_counter() - start, 30)
        engine("undo")
        small = engine("fit", instances=[house["instances"][0]["id"]])["objects"][0]["instances"][0]
        self.assertLess(max(small["max"][i] - small["min"][i] for i in range(3)), 257)

    def test_nothing_is_too_small_to_have_a_place(self):
        item = engine("shape.add", shape="cube", size=20)["objects"][0]["instances"][0]["id"]
        for _ in range(3): engine("scale", instances=[item], by=[0.001] * 3)
        self.assertEqual(len(engine("shape.add", shape="cube", size=20)["objects"]), 2)
        self.assertEqual(len(engine("arrange")["objects"]), 2)

    def test_scope_of_settings(self):
        """What a setting applies to: the plate only, an object, or a part of it."""
        scopes = {d["key"]: d.get("scope") for d in engine("definitions", type="print")}
        self.assertEqual({key: scopes[key] for key in ("wall_loops", "layer_height", "enable_support", "travel_speed", "skirt_loops", "print_sequence")},
                         {"wall_loops": "part", "layer_height": "object", "enable_support": "object", "travel_speed": None, "skirt_loops": None, "print_sequence": None})
        self.assertFalse(any(d.get("scope") for d in engine("definitions", type="filament")))
        item = engine("model.add", path=str(CUBE))["scene"]["objects"][0]["id"]
        scene = engine("shape.add", object=item, shape="cube", type="modifier")
        modifier = scene["objects"][0]["volumes"][-1]["id"]
        for target, key in (({"object": item}, "skirt_loops"), ({"volume": modifier}, "enable_support"), ({"object": item}, "no_such_key")):
            with self.assertRaises(EngineError):
                engine("object.config", **target, key=key, value=1)
        self.assertNotIn("skirt_loops", engine("scene")["objects"][0]["config"])  # nothing is left of a refusal

    def test_settings_shown_for_an_object(self):
        """The fields that a choice hides follow what the object itself asks for."""
        item = engine("model.add", path=str(CUBE))["scene"]["objects"][0]["id"]
        plate = engine("config", type="print")
        self.assertIn("support_threshold_angle", plate["disabled"] + plate["hidden"])
        engine("object.config", object=item, key="enable_support", value=True)
        own = engine("config", type="print", object=item)
        self.assertNotIn("support_threshold_angle", own["disabled"] + own["hidden"])
        again = engine("config", type="print")
        self.assertEqual((again["disabled"], again["hidden"]), (plate["disabled"], plate["hidden"]))
        with self.assertRaises(EngineError):
            engine("config", type="print", object=999999)

    def test_shapes_modifiers_and_object_settings(self):
        scene = engine("shape.add", shape="cylinder", size=25)
        item = scene["objects"][0]
        scene = engine("shape.add", shape="cube", size=10, object=item["id"], type="modifier")
        modifier = next(v for v in scene["objects"][0]["volumes"] if v["type"] == "modifier")
        scene = engine("object.config", volume=modifier["id"], key="sparse_infill_density", value="80%")
        modifier = next(v for v in scene["objects"][0]["volumes"] if v["type"] == "modifier")
        self.assertEqual(modifier["config"]["sparse_infill_density"], "80%")
        scene = engine("object.config", object=item["id"], key="wall_loops", value=7)
        self.assertEqual(scene["objects"][0]["config"]["wall_loops"], "7")
        scene = engine("object.config", object=item["id"], key="wall_loops", value=None)
        self.assertNotIn("wall_loops", scene["objects"][0]["config"])
        picture("modifier")

    def test_simplify(self):
        item = engine("shape.add", shape="sphere", size=30)["objects"][0]
        before = item["volumes"][0]["triangles"]
        after = engine("simplify", objects=[item["id"]], keep=0.25)["objects"][0]["volumes"][0]["triangles"]
        self.assertLess(after, before * 0.3)

    def test_repair(self):
        path = f"{work}/hole.stl"
        write_stl(path, box_triangles(0, 0, 0, 20, 20, 20)[:-1])
        item = self.add(path)
        self.assertGreater(item["volumes"][0]["openEdges"], 0)
        fixed = engine("repair", objects=[item["id"]])["objects"][0]["volumes"][0]
        self.assertEqual(fixed["openEdges"], 0)

    def test_inches_are_detected(self):
        path = f"{work}/inches.stl"
        write_stl(path, box_triangles(0, 0, 0, 1, 1, 1))
        result = engine("model.add", path=path)
        box = result["scene"]["objects"][0]["instances"][0]
        self.assertAlmostEqual(box["max"][0] - box["min"][0], 25.4, places=2)
        self.assertTrue(result["notes"])

    def test_bad_files(self):
        path = f"{work}/bad.stl"
        pathlib.Path(path).write_bytes(b"this is not a model")
        with self.assertRaises(EngineError):
            engine("model.add", path=path)
        with self.assertRaises(EngineError):
            engine("model.add", path=f"{work}/missing.stl")
        self.assertEqual(engine("scene")["objects"], [])

    def test_project_round_trip(self):
        item = self.add(TSHAPE)
        engine("duplicate", objects=[item["id"]], copies=1)
        engine("config.set", type="print", values={"wall_loops": 4})
        engine("object.config", object=item["id"], key="brim_type", value="outer_only")
        path = f"{work}/project.3mf"
        engine("project.save", path=path)
        reset()
        result = engine("project.open", path=path)
        self.assertTrue(result["settings"])
        item = result["scene"]["objects"][0]
        self.assertEqual(len(item["instances"]), 2)
        self.assertEqual(item["config"]["brim_type"], "outer_only")
        self.assertEqual(engine("config", type="print")["values"]["wall_loops"], "4")

    # A project of the desktop with three plates: its objects stand on a grid, 1/5 of the plate apart.
    def three_plates(self):
        step = 256 * 1.2
        for path, at in ((CUBE, (0, 0)), (TSHAPE, (step, 0)), (CUBE, (0, -step))):
            item = self.add(path)
            box = item["instances"][0]
            engine("move", instances=[box["id"]], delta=[128 + at[0] - (box["min"][0] + box["max"][0]) / 2, 128 + at[1] - (box["min"][1] + box["max"][1]) / 2, 0])
        one, three = f"{work}/one.3mf", f"{work}/three.3mf"
        engine("project.save", path=one)
        with zipfile.ZipFile(one) as source, zipfile.ZipFile(three, "w", zipfile.ZIP_DEFLATED) as target:
            for name in source.namelist():
                data = source.read(name)
                if name == "Metadata/model_settings.config":
                    text = data.decode()
                    instances = re.findall(r"<model_instance>.*?</model_instance>", text, flags=re.S)
                    self.assertEqual(len(instances), 3)
                    plates = "".join(f'<plate><metadata key="plater_id" value="{i + 1}"/><metadata key="plater_name" value="{title}"/>'
                                     f'<metadata key="locked" value="false"/><metadata key="thumbnail_file" value="Metadata/plate_{i + 1}.png"/>{instance}</plate>'
                                     for i, (instance, title) in enumerate(zip(instances, ("Socle", "", "Écrou &amp; vis"))))
                    data = re.sub(r"<plate>.*</plate>", lambda _: plates, text, flags=re.S).encode()
                target.writestr(name, data)
        reset()
        return three

    def test_one_plate_of_a_project(self):
        path = self.three_plates()
        plates = engine("file.plates", path=path, folder=work)
        self.assertEqual([(p["index"], p["name"], p["objects"]) for p in plates], [(0, "Socle", 1), (1, "", 1), (2, "Écrou & vis", 1)])
        self.assertTrue(pathlib.Path(plates[0]["picture"]).read_bytes().startswith(b"\x89PNG"))
        for index, name in ((0, "cube-30mm"), (1, "tshape"), (2, "cube-30mm")):
            for method in ("project.open", "model.add"):
                reset()
                scene = engine(method, path=path, plate=index, settings=method == "project.open")["scene"]
                self.assertEqual([o["name"] for o in scene["objects"]], [name])
                box = scene["objects"][0]["instances"][0]
                for axis in (0, 1):
                    self.assertAlmostEqual((box["min"][axis] + box["max"][axis]) / 2, 128, places=2)
        # All of them, each on its own.
        for method in ("project.open", "model.add"):
            reset()
            scene = engine(method, path=path, settings=method == "project.open")["scene"]
            self.assertEqual([(p["name"], p["objects"]) for p in scene["plates"]], [("Socle", 1), ("", 1), ("Écrou & vis", 1)])
            self.assertEqual(scene["plate"], 0)
            for index, name in enumerate(("cube-30mm", "tshape", "cube-30mm")):
                scene = engine("plate.select", plate=index)
                self.assertEqual([o["name"] for o in scene["objects"]], [name])
                self.assert_inside(scene)

    def test_plates_of_other_files(self):
        self.assertEqual(engine("file.plates", path=str(CUBE)), [])
        self.assertEqual(engine("file.plates", path=f"{work}/missing.3mf"), [])

    def test_second_project_goes_beside(self):
        self.add()
        path = f"{work}/beside.3mf"
        engine("project.save", path=path)
        scene = engine("model.add", path=path, settings=False)["scene"]
        a, b = (o["instances"][0] for o in scene["objects"])
        self.assertTrue(any(a["max"][i] < b["min"][i] or b["max"][i] < a["min"][i] for i in (0, 1)))
        self.assert_inside(scene)

    def test_svg(self):
        path = f"{work}/logo.svg"
        pathlib.Path(path).write_text('<svg xmlns="http://www.w3.org/2000/svg" width="40mm" height="20mm" viewBox="0 0 40 20"><path d="M0 0H40V20H0Z" fill="#000"/></svg>')
        box = self.add(path)["instances"][0]
        for axis, size in ((0, 40), (1, 20), (2, 10)):
            self.assertAlmostEqual(box["max"][axis] - box["min"][axis], size, places=1)

    def test_export_stl(self):
        self.add()
        path = f"{work}/out.stl"
        engine("export.stl", path=path)
        self.assertEqual(os.path.getsize(path), 84 + 50 * 12)


class Plates(unittest.TestCase):
    TWO = [{"preset": "Elegoo PLA @EC2", "color": "#E53935"}, {"preset": "Elegoo PLA Matte @EC2", "color": "#FFFFFF"}]

    def setUp(self):
        reset()

    def tearDown(self):
        reset()

    def cube(self, size=20):
        return engine("shape.add", shape="cube", size=size)["objects"][-1]

    def counts(self, scene=None):
        return [plate["objects"] for plate in (scene or engine("scene"))["plates"]]

    def boxes(self, scene):
        return [(i["min"], i["max"]) for o in scene["objects"] for i in o["instances"]]

    def test_each_has_its_objects(self):
        self.cube()
        scene = engine("plate.add")
        self.assertEqual((scene["plate"], scene["objects"], self.counts(scene)), (1, [], [1, 0]))
        engine("shape.add", shape="cone", size=30)
        scene = engine("duplicate", copies=2)
        self.assertEqual(self.counts(scene), [1, 3])
        first = engine("plate.select", plate=0)
        self.assertEqual((first["plate"], [o["name"] for o in first["objects"]]), (0, ["cube"]))
        self.assertEqual(engine.pick(*engine.project(128, 128, 20))["object"], first["objects"][0]["id"])
        with self.assertRaises(EngineError):
            engine("plate.select", plate=2)
        # Emptying one does not touch the other; starting again removes both.
        engine("delete")
        self.assertEqual(self.counts(), [0, 3])
        scene = engine("clear")
        self.assertEqual((scene["plate"], self.counts(scene)), (0, [0]))
        self.assertEqual(self.counts(engine("undo")), [0, 3])

    def test_changes_of_the_list(self):
        self.cube()
        engine("plate.rename", plate=0, name="  Socle ")
        engine("plate.config", plate=0, key="print_sequence", value="by object")
        scene = engine("plate.duplicate", plate=0)
        self.assertEqual((scene["plate"], self.counts(scene)), (1, [1, 1]))
        self.assertEqual([p["name"] for p in scene["plates"]], ["Socle", ""])
        self.assertEqual([p["config"] for p in scene["plates"]], [{"print_sequence": "by object"}] * 2)
        self.assertNotEqual(scene["objects"][0]["id"], engine("plate.select", plate=0)["objects"][0]["id"])
        engine("plate.add")
        scene = engine("plate.order", plate=2, to=0)
        self.assertEqual((scene["plate"], [p["name"] for p in scene["plates"]], self.counts(scene)), (0, ["", "Socle", ""], [0, 1, 1]))
        self.assertTrue(engine("plate.lock", plate=1, locked=True)["plates"][1]["locked"])
        engine("plate.select", plate=1)
        scene = engine("plate.delete", plate=1)
        self.assertEqual((scene["plate"], self.counts(scene)), (1, [0, 1]))
        scene = engine("undo")
        self.assertEqual((scene["plate"], self.counts(scene), scene["plates"][1]["name"], scene["plates"][1]["locked"]), (1, [0, 1, 1], "Socle", True))
        self.assertEqual(self.counts(engine("redo")), [0, 1])
        # The last one is emptied instead.
        engine("plate.delete", plate=0)
        scene = engine("plate.delete", plate=0)
        self.assertEqual(self.counts(scene), [0])

    def test_undo_shows_where_it_happened(self):
        cube = self.cube()
        engine("plate.add")
        self.cube()
        engine("plate.select", plate=0)
        engine("move", instances=[cube["instances"][0]["id"]], delta=[10, 0, 0])
        engine("plate.select", plate=1)
        scene = engine("undo")
        self.assertEqual((scene["plate"], self.counts(scene)), (0, [1, 1]))
        self.assertAlmostEqual(scene["objects"][0]["instances"][0]["offset"][0], cube["instances"][0]["offset"][0])
        engine("plate.select", plate=1)
        scene = engine("redo")
        self.assertEqual(scene["plate"], 0)
        self.assertAlmostEqual(scene["objects"][0]["instances"][0]["offset"][0], cube["instances"][0]["offset"][0] + 10)

    def test_objects_change_plate(self):
        cube = self.cube()
        engine("move", delta=[30, 20, 0])
        engine("paint.begin", kind="support")
        engine("paint.end")
        scene = engine("plate.move", instances=[cube["instances"][0]["id"]])
        self.assertEqual((scene["plate"], self.counts(scene)), (0, [0, 1]))
        scene = engine("plate.select", plate=1)
        self.assertEqual(scene["objects"][0]["id"], cube["id"])
        self.assertAlmostEqual(scene["objects"][0]["instances"][0]["offset"][0], cube["instances"][0]["offset"][0] + 30)  # where it was
        # Beside what is already there.
        engine("plate.select", plate=0)
        other = self.cube()
        engine("move", delta=[30, 20, 0])
        engine("plate.move", instances=[other["instances"][0]["id"]], plate=1)
        (a, b), (c, d) = self.boxes(engine("plate.select", plate=1))
        self.assertTrue(b[0] <= c[0] or d[0] <= a[0] or b[1] <= c[1] or d[1] <= a[1], ((a, b), (c, d)))
        # Some of the copies only: they become an object of their own.
        scene = engine("duplicate", objects=[cube["id"]], copies=2)
        copies = [i["id"] for i in scene["objects"][0]["instances"]]
        self.assertEqual(self.counts(engine("plate.move", instances=copies[1:], plate=0)), [2, 2])
        # No room: refused, and nothing changed.
        reset()
        self.cube(250)
        engine("plate.add")
        scene = self.cube(100)
        with self.assertRaisesRegex(EngineError, "no-room"):
            engine("plate.move", instances=[scene["instances"][0]["id"]], plate=0)
        self.assertEqual(self.counts(), [1, 1])

    def test_the_rest_goes_on_the_next_plates(self):
        cube = self.cube(70)
        scene = engine("duplicate", copies=19)
        self.assertEqual(scene["note"], "spilled")
        self.assertEqual((scene["plate"], self.counts(scene)), (0, [9, 9, 2]))
        for plate in range(3):
            scene = engine("plate.select", plate=plate)
            self.assertTrue(all(i["state"] == "inside" for o in scene["objects"] for i in o["instances"]))
        self.assertEqual(self.counts(engine("undo")), [1])
        # What is too large for any plate stays beside this one.
        engine("scale", instances=[cube["instances"][0]["id"]], by=[5, 1, 1])
        self.assertEqual(self.counts(engine("arrange")), [1])
        self.assertEqual(engine("scene")["objects"][0]["instances"][0]["state"], "outside")

    def test_a_new_object_without_room(self):
        self.cube(250)
        scene = engine("shape.add", shape="cone", size=60)
        self.assertEqual((scene["note"], scene["plate"], self.counts(scene)), ("next-plate", 1, [1, 1]))
        reply = engine("model.add", path=str(CUBE))
        self.assertEqual((reply["scene"]["plate"], self.counts(reply["scene"])), (1, [1, 2]))
        engine("plate.select", plate=0)
        reply = engine("model.add", path=str(CUBE))
        self.assertEqual((reply["notes"], reply["scene"]["plate"], self.counts(reply["scene"])), (["next-plate"], 1, [1, 1, 2]))

    def test_locked(self):
        self.cube()
        before = self.boxes(engine("move", delta=[40, 40, 0]))
        engine("plate.lock", plate=0, locked=True)
        for method, more in (("arrange", {}), ("fill", {}), ("plates.arrange", {})):
            with self.assertRaisesRegex(EngineError, "locked-plate"):
                engine(method, **more)
        scene = engine("duplicate", copies=2)
        self.assertEqual(self.boxes(scene)[0], before[0])
        engine("plate.add")
        self.cube()
        scene = engine("plates.arrange")
        self.assertEqual(self.counts(scene), [3, 1])

    def test_everything_on_as_few_plates_as_possible(self):
        for _ in range(4):
            self.cube(60)
            engine("plate.add")
        engine("plate.config", plate=3, key="print_sequence", value="by object")
        engine("plate.select", plate=3)
        self.assertEqual(self.counts(), [1, 1, 1, 1, 0])
        scene = engine("plates.arrange", distance=5)
        self.assertEqual((scene["plate"], self.counts(scene)), (1, [3, 1]))
        self.assertNotIn("note", scene)
        scene = engine("plate.select", plate=0)
        self.assertTrue(all(i["state"] == "inside" for o in scene["objects"] for i in o["instances"]))
        self.assertEqual(self.counts(engine("undo")), [1, 1, 1, 1, 0])
        # Several are needed.
        reset()
        self.cube(70)
        engine("duplicate", copies=8)
        engine("plate.add")
        self.cube(70)
        engine("duplicate", copies=3)
        scene = engine("plates.arrange")
        self.assertEqual(self.counts(scene), [9, 4])

    def test_their_own_settings(self):
        self.cube()
        engine("plate.add")
        self.cube()
        presets = engine("presets")
        other = next(p["value"] for p in presets["plates"] if p["value"] != presets["plate"])
        engine("plate.config", plate=1, key="curr_bed_type", value=other)
        engine("plate.config", plate=1, key="print_sequence", value="by object")
        now = engine("presets")
        self.assertEqual((now["plate"], now["print"]["oneByOne"]), (other, True))
        config = engine("config", type="print")
        self.assertEqual((config["values"]["print_sequence"], config["own"]), ("by object", ["print_sequence"]))
        engine("plate.select", plate=0)
        now = engine("presets")
        self.assertEqual((now["plate"], now["print"]["oneByOne"]), (presets["plate"], False))
        self.assertEqual(engine("config", type="print")["own"], [])
        # Chosen for everything while this plate is shown: its own value gives way.
        engine("plate.select", plate=1)
        engine("config.set", type="print", values={"print_sequence": "by layer"})
        engine("plate.set", value=presets["plate"])
        self.assertEqual(engine("scene")["plates"][1]["config"], {})
        self.assertEqual((engine("presets")["plate"], engine("presets")["print"]["oneByOne"]), (presets["plate"], False))
        with self.assertRaises(EngineError):
            engine("plate.config", plate=1, key="wall_loops", value=2)

    def test_a_vase_on_one_plate(self):
        self.cube()
        engine("plate.duplicate", plate=0)
        scene = engine("plate.config", plate=1, key="spiral_mode", value=True)
        self.assertEqual(scene["objects"][0]["config"]["wall_loops"], "1")
        self.assertIn("wall_loops", engine("shape.add", shape="cone", size=20)["objects"][1]["config"])
        engine("delete", instances=[engine("scene")["objects"][1]["instances"][0]["id"]])
        engine("slice")
        engine("gcode.save", path=f"{work}/vase.gcode")
        vase = pathlib.Path(f"{work}/vase.gcode").read_text()
        engine("plate.select", plate=0)
        self.assertNotIn("wall_loops", engine("scene")["objects"][0]["config"])
        engine("slice")
        engine("gcode.save", path=f"{work}/cube.gcode")
        solid = pathlib.Path(f"{work}/cube.gcode").read_text()
        self.assertIn("; spiral_mode = 1", vase)
        self.assertIn("; spiral_mode = 0", solid)
        self.assertLess(len(vase), len(solid))

    def test_order_of_the_filaments(self):
        engine("filaments.set", slots=self.TWO + [{"preset": "Elegoo PLA @EC2", "color": "#1E88E5"}])
        ids = [self.cube(12)["id"] for _ in range(3)]
        for filament, id in enumerate(ids):
            engine("extruder", objects=[id], extruder=filament + 1)
        engine("plate.config", plate=0, key="first_layer_print_sequence", value=[3, 1])
        scene = engine("plate.config", plate=0, key="other_layers_print_sequence", value=[{"from": 2, "to": 10, "order": [2, 3, 1]}])
        self.assertEqual(scene["plates"][0]["config"], {"first_layer_print_sequence": [3, 1, 2], "other_layers_print_sequence": [{"from": 2, "to": 10, "order": [2, 3, 1]}]})
        engine("slice")
        engine("gcode.save", path=f"{work}/order.gcode")
        first, second = pathlib.Path(f"{work}/order.gcode").read_text().split(";LAYER_CHANGE")[1:3]
        seen = lambda text: [int(t) for t in re.findall(r"^T(\d+)", text, flags=re.M)]
        self.assertEqual(seen(first)[-2:], [0, 1])
        self.assertEqual(seen(second), [2, 0])  # the second filament is already there
        # The numbers follow when a filament goes away.
        scene = engine("filament.remove", slot=1)
        self.assertEqual(scene["plates"][0]["config"], {"first_layer_print_sequence": [2, 1], "other_layers_print_sequence": [{"from": 2, "to": 10, "order": [2, 1]}]})
        self.assertEqual(engine("undo")["plates"][0]["config"]["first_layer_print_sequence"], [3, 1, 2])
        engine("filaments.set", slots=self.TWO[:1])
        self.assertEqual(engine("scene")["plates"][0]["config"]["first_layer_print_sequence"], [1])

    def test_each_keeps_its_slicing(self):
        engine("model.add", path=str(CUBE))
        one = engine("slice")
        self.assertRegex(one["name"], r"_cube-30mm_Elegoo.*\.gcode$")
        info, move, lines = engine("preview.info"), engine("preview.move"), engine("preview.gcode", line=1000, count=40)
        engine("preview.show", on=True)
        engine.layers(0, 60)
        before = picture("plates-first")
        engine("plate.add")
        self.assertIsNone(engine("result"))
        self.assertFalse(engine("preview.show", on=True))
        engine("model.add", path=str(TSHAPE))
        two = engine("slice")
        self.assertRegex(two["name"], r"_tshape_plate_2_Elegoo")
        self.assertNotEqual(one["time"], two["time"])
        engine("plate.rename", plate=1, name="Support / test")
        self.assertRegex(engine("result")["name"], r"_tshape_Support _ test_Elegoo")
        # Back to the first one: its layers are read again from its file.
        scene = engine("plate.select", plate=0)
        self.assertEqual([(p["result"]["fresh"], p["result"]["time"]) for p in scene["plates"]], [(True, one["time"]), (True, two["time"])])
        self.assertEqual(engine("result")["path"], one["path"])
        # The other one is there too, to be sent without going to it.
        self.assertEqual(engine("result", plate=1)["path"], two["path"])
        self.assertEqual(engine("scene")["plate"], 0)
        self.assertTrue(engine("preview.show", on=True))
        again = engine("preview.info")
        self.assertEqual(again["layers"], info["layers"])
        self.assertEqual([r["name"] for r in again["roles"]], [r["name"] for r in info["roles"]])
        for a, b in zip(again["roles"], info["roles"]):
            self.assertAlmostEqual(a["time"], b["time"], delta=max(0.5, b["time"] * 0.01))
        self.assertEqual(engine("preview.gcode", line=1000, count=40), lines)
        self.assertEqual(engine("preview.move")["last"], move["last"])
        engine.layers(0, 60)
        self.assertEqual(picture("plates-again"), before)
        # Sliced again at once, when nothing changed.
        since = time.monotonic()
        self.assertEqual(engine("slice")["path"], one["path"])
        self.assertLess(time.monotonic() - since, 0.5)

    def test_what_makes_a_slicing_old(self):
        fresh = lambda: [p["result"] and p["result"]["fresh"] for p in engine("scene")["plates"]]
        cube = self.cube()
        engine("slice")
        engine("plate.duplicate", plate=0)
        self.assertEqual(fresh(), [True, None])
        path = engine("slice")["path"]
        self.assertEqual(fresh(), [True, True])
        engine("move", delta=[10, 0, 0])
        self.assertEqual(fresh(), [True, False])
        engine("undo")
        self.assertEqual(fresh(), [True, True])
        engine("plate.config", plate=1, key="print_sequence", value="by object")
        self.assertEqual(fresh(), [True, False])
        engine("plate.config", plate=1, key="print_sequence", value=None)
        self.assertEqual(fresh(), [True, True])
        engine("config.set", type="print", values={"wall_loops": 3})
        self.assertEqual(fresh(), [False, False])
        engine("config.set", type="print", values={"wall_loops": 2})
        self.assertEqual(fresh(), [True, True])
        # The name of a profile changes nothing.
        engine("config.set", type="print", values={"wall_loops": 3})
        engine("slice")
        engine("preset.save", type="print", name="Trois parois")
        self.addCleanup(engine, "preset.delete", type="print", name="Trois parois")
        self.assertEqual(fresh(), [False, True])
        # The files of what was sliced before are gone.
        self.assertFalse(os.path.exists(path))
        engine("clear")
        self.assertEqual([f for f in os.listdir(f"{work}/temp") if f.startswith("sliced-")], [])
        self.assertIsNotNone(cube)

    def test_there_and_back(self):
        """Saved as the desktop has them, side by side, then opened again."""
        engine("filaments.set", slots=self.TWO)
        cube = self.cube()
        engine("move", delta=[40, -30, 0])
        engine("layer.code", z=4.0, type="pause", text="Aimant")
        engine("plate.rename", plate=0, name="Écrou & vis")
        engine("plate.lock", plate=0, locked=True)
        engine("plate.add")
        for x, y in ((0, 0), (170, 10), (-200, 0), (10, 190), (-20, -300), (400, 400)):  # on the plate, then beside it, on every side
            self.cube(30)
            scene = engine("scene")
            engine("move", instances=[scene["objects"][-1]["instances"][0]["id"]], delta=[128 + x - scene["objects"][-1]["instances"][0]["offset"][0], 128 + y - scene["objects"][-1]["instances"][0]["offset"][1], 0])
        engine("plate.config", plate=1, key="print_sequence", value="by object")
        engine("plate.add")
        engine("shape.add", shape="cone", size=25)
        part = engine("shape.add", shape="cube", size=10, object=engine("scene")["objects"][0]["id"], type="part", at=[128, 128, 12])["objects"][0]["volumes"][-1]["id"]
        engine("extruder", volume=part, extruder=2)
        engine("tower.move", x=30, y=40)
        engine("plate.add")
        engine("shape.add", shape="cylinder", size=25)
        before = [engine("plate.select", plate=i) for i in range(4)]
        path = f"{work}/plates.3mf"
        engine("project.save", path=path)
        self.assertEqual([(p["name"], p["objects"], pathlib.Path(p["picture"]).read_bytes()[:4]) for p in engine("file.plates", path=path, folder=work)],
                         [("Écrou & vis", 1, b"\x89PNG"), ("", 6, b"\x89PNG"), ("", 1, b"\x89PNG"), ("", 1, b"\x89PNG")])
        for how in ({"settings": False, "restore": True, "show": 2}, {"settings": False}, {"settings": True}):
            engine("clear")
            scene = engine("project.open", path=path, **how)["scene"]
            self.assertEqual(scene["plate"], how.get("show", 0))
            keep = lambda plates: [{k: p[k] for k in ("name", "locked", "objects", "config")} for p in plates]
            self.assertEqual(keep(scene["plates"]), keep(before[0]["plates"]))
            for index, old in enumerate(before):
                scene = engine("plate.select", plate=index)
                for a, b in zip(self.boxes(scene), self.boxes(old)):
                    for corner in (0, 1):
                        for axis in range(3):
                            self.assertAlmostEqual(a[corner][axis], b[corner][axis], places=2, msg=f"plate {index}, {how}")
                self.assertEqual([c["text"] for c in scene["layerCodes"]], [c["text"] for c in old["layerCodes"]])
                if old["tower"]:
                    self.assertAlmostEqual(scene["tower"]["x"], 30, places=2)
        # In the file, what lies beside its plate is on none of the others.
        with zipfile.ZipFile(path) as archive:
            text = archive.read("Metadata/model_settings.config").decode()
            root = archive.read("3D/3dmodel.model").decode()
        self.assertEqual(text.count("<plate>"), 4)
        places = [[float(v) for v in m.split()][9:11] for m in re.findall(r'<item [^>]*transform="([^"]+)"', root)]
        self.assertEqual(len(places), 9)
        stride = 256 * 1.2
        on = lambda x, y: [c + 2 * r for r in (0, 1) for c in (0, 1) if -10 <= x - c * stride <= 266 and -10 <= y + r * stride <= 266]
        self.assertEqual([on(*place) for place in places], [[0], [1], [], [], [], [], [], [2], [3]])
        self.assertIsNotNone(cube)

    def test_added_to_another_project(self):
        self.cube()
        engine("plate.duplicate", plate=0)
        path = f"{work}/pair.3mf"
        engine("project.save", path=path)
        engine("clear")
        self.cube()
        scene = engine("model.add", path=path, settings=False)["scene"]
        self.assertEqual((scene["plate"], self.counts(scene)), (1, [1, 1, 1]))
        engine("undo")
        engine("plate.add")
        scene = engine("model.add", path=path, settings=False)["scene"]  # the empty one is used first
        self.assertEqual((scene["plate"], self.counts(scene)), (1, [1, 1, 1]))

    def test_opening_keeps_what_was_put_aside(self):
        self.cube()
        engine("move", delta=[170, 0, 0])
        before = self.boxes(engine("scene"))
        path = f"{work}/aside.3mf"
        engine("project.save", path=path)
        for how in ({"restore": True}, {}):
            scene = engine("project.open", path=path, settings=False, **how)["scene"]
            for a, b in zip(self.boxes(scene)[0], before[0]):
                self.assertAlmostEqual(a[0], b[0], places=2)

    def test_tests_have_their_own_plate(self):
        self.cube()
        scene = engine("calibration.start", kind="temperature", start=230, end=200, slot=0, name="Température")
        self.assertEqual((scene["plate"], self.counts(scene), scene["calibration"]["kind"]), (1, [1, 1], "temperature"))
        scene = engine("calibration.start", kind="retraction", start=0, end=2, step=0.1, slot=0, name="Rétraction")  # takes the place of the other test
        self.assertEqual((scene["plate"], self.counts(scene), scene["calibration"]["kind"]), (1, [1, 1], "retraction"))
        engine("plate.duplicate", plate=1)
        self.assertIsNone(engine("plate.select", plate=0)["calibration"])
        path = f"{work}/tests.3mf"
        engine("project.save", path=path)
        engine("clear")
        engine("project.open", path=path)
        self.assertEqual([(engine("plate.select", plate=i)["calibration"] or {}).get("kind") for i in range(3)], [None, "retraction", "retraction"])

    def test_filaments_of_every_plate(self):
        engine("filaments.set", slots=self.TWO)
        cube = self.cube()
        engine("extruder", objects=[cube["id"]], extruder=2)
        engine("plate.add")
        self.cube()
        scene = engine("scene")
        self.assertEqual((scene["usedFilaments"], scene["filamentsInUse"]), ([1], [1, 2]))
        engine("filaments.set", slots=self.TWO[:1])
        self.assertEqual(engine("plate.select", plate=0)["objects"][0]["extruder"], 1)

    def test_pictures(self):
        self.cube(60)
        engine("plate.add")
        engine("plate.add")
        engine("shape.add", shape="cone", size=80)
        folder = f"{work}/pictures"
        first = engine("plates.pictures", folder=folder)
        self.assertEqual([bool(p) for p in first], [True, False, True])
        self.assertEqual(sorted(os.listdir(folder)), sorted(os.path.basename(p) for p in first if p))
        images = [pathlib.Path(p).read_bytes() for p in first if p]
        self.assertNotEqual(*images)
        if OUTPUT:
            for index, image in enumerate(images):
                pathlib.Path(f"{OUTPUT}/plate-picture-{index}.png").write_bytes(image)
        engine("move", delta=[20, 0, 0])
        second = engine("plates.pictures", folder=folder)
        self.assertEqual(second[0], first[0])
        self.assertNotEqual(second[2], first[2])
        self.assertEqual(len(os.listdir(folder)), 2)

    def test_most_plates(self):
        for _ in range(35):
            engine("plate.add")
        with self.assertRaisesRegex(EngineError, "too-many-plates"):
            engine("plate.add")
        self.assertEqual(len(engine("scene")["plates"]), 36)


class View(unittest.TestCase):
    def setUp(self):
        reset()
        engine("view.look", direction="iso")
        time.sleep(0.35)

    def test_nothing_is_drawn_while_the_app_is_hidden(self):
        """What needs a picture waits for the user to come back."""
        self.addCleanup(lambda: engine.pause(False))
        self.addCleanup(lambda: engine.lib.sc_view_window(engine.handle, None, 0, 0))
        engine.lib.sc_view_window(engine.handle, 1, 300, 500)
        engine("shape.add", shape="cube", size=30)
        for _ in range(20):
            engine("view.look", direction="top")  # it is drawing
            engine.pause(True)
            drawn, taken = engine("view.speed")["pictures"], []
            other = threading.Thread(target=lambda: taken.append(engine.picture(200, 200)))
            other.start()
            time.sleep(0.03)
            self.assertEqual((engine("view.speed")["pictures"], taken), (drawn, []))
            engine.pause(False)
            other.join(20)
            self.assertEqual(len(taken), 1)
        engine.pause(True)
        engine.pause(True)

        # The project is saved without them: the phone may stop the app at any time.
        engine("shape.add", shape="cube", size=20)
        path, kept = pathlib.Path(work) / "hidden.3mf", []
        def keep():
            engine("project.keep", path=str(path))
            kept.append(engine("project.kept"))
        other = threading.Thread(target=keep)
        other.start()
        other.join(20)
        self.assertEqual(kept, [True])
        self.assertGreater(path.stat().st_size, 1000)

    def test_the_lines_of_the_plate_stay_thin_up_close(self):
        """Those that pass behind the eye used to fill whole squares of the picture."""
        engine("shape.add", shape="cube", size=20)
        engine("view.look", direction="iso")
        time.sleep(0.4)
        wide, high = 400, 860
        for _ in range(9):
            engine.lib.sc_view_gesture(engine.handle, 2, 1.45, 200, 430)
            time.sleep(0.25)
            raw = engine.picture(wide, high)
            at = lambda x, y: raw[(y * wide + x) * 4:(y * wide + x) * 4 + 3]
            plate = collections.Counter(at(x, y) for x in range(0, wide, 3) for y in range(high // 2, high, 3) if max(at(x, y)) - min(at(x, y)) < 12)
            if not plate:
                break
            plate = plate.most_common(1)[0][0]
            for y in range(high // 2, high - 7, 7):
                for x in range(0, wide - 7, 7):
                    square = [at(x + i, y + j) for i in range(0, 7, 2) for j in range(0, 7, 2)]
                    lighter = all(max(c) - min(c) < 12 and c[0] > plate[0] + 6 for c in square)
                    self.assertFalse(lighter, f"a square of light at {x}, {y}")

    def test_the_preview_brings_what_is_printed_close(self):
        """Not the line that cleans the nozzle at the edge of the plate."""
        reset()
        item = engine("shape.add", shape="cube", size=30)["objects"][0]["instances"][0]
        engine("view.margins")
        def wide():
            engine("view.frame")
            engine.picture()
            time.sleep(0.4)
            engine.picture()
            corners = [engine.project(x, y, z) for x in (item["min"][0], item["max"][0]) for y in (item["min"][1], item["max"][1]) for z in (0, 30)]
            return max(c[0] for c in corners) - min(c[0] for c in corners)
        before = wide()
        engine("slice")
        engine("preview.show", on=True)
        try:
            self.assertAlmostEqual(wide(), before, delta=0.05 * before)
        finally:
            engine("preview.show", on=False)

    def test_pick_and_project(self):
        item = engine("model.add", path=str(CUBE))["scene"]["objects"][0]
        picture("cube")
        x, y = engine.project(128, 128, 30)
        hit = engine.pick(x, y)
        self.assertEqual(hit["object"], item["id"])
        self.assertAlmostEqual(hit["hit"][2], 30, places=2)
        self.assertAlmostEqual(hit["normal"][2], 1, places=3)
        self.assertIsNone(engine.pick(5, 5))
        px, py = engine.unproject(*engine.project(40, 60, 0))
        self.assertAlmostEqual(px, 40, places=2)
        self.assertAlmostEqual(py, 60, places=2)

    def test_the_model_is_drawn(self):
        empty = picture("plate")
        engine("model.add", path=str(CUBE))
        with_cube = engine.picture()
        self.assertNotEqual(empty, with_cube)
        revision = engine.lib.sc_view_revision(engine.handle)
        instance = engine("scene")["objects"][0]["instances"][0]["id"]
        engine("view.select", instances=[instance])
        self.assertGreater(engine.lib.sc_view_revision(engine.handle), revision)
        engine.drag(40, 0)
        self.assertNotEqual(with_cube, picture("drag"))
        x, y = engine.project(168, 128, 30)
        self.assertIsNotNone(engine.pick(x, y))

    def test_comes_close_to_work(self):
        """A tool brings a small object close and keeps it in sight, until the user moves the view."""
        item = engine("shape.add", shape="cube", size=20)["objects"][0]["instances"][0]
        ends = [(item[x][0], item[y][1], item[z][2]) for x in ("min", "max") for y in ("min", "max") for z in ("min", "max")]

        def seen():
            """Its edges on the screen: left, right, top, bottom."""
            time.sleep(0.35)
            engine.picture()
            across, down = zip(*(engine.project(*end) for end in ends))
            return min(across), max(across), min(down), max(down)

        def gesture(kind, a, b=0.0, c=0.0):
            engine.lib.sc_view_gesture(engine.handle, kind, a, b, c)

        try:
            engine("view.select", instances=[item["id"]])
            engine("view.margins", bottom=300)
            engine("view.look", direction="iso")
            left, right, *_ = far = seen()
            self.assertLess(right - left, 150)
            engine("view.margins", bottom=320)  # a panel of another size does not move what the user chose to see
            self.assertAlmostEqual(seen()[1] - seen()[0], right - left, delta=2)
            engine("view.margins", bottom=300)
            engine("view.approach")
            left, right, top, bottom = seen()
            self.assertGreater(max((right - left) / 900, (bottom - top) / 900), 0.6)
            self.assertTrue(0 < left and right < 900 and 0 < top and bottom < 900, (left, right, top, bottom))
            # A smaller panel does not move it. The keyboard comes: all of it is still there. And it is close again once that is gone.
            engine("view.margins", bottom=100)
            self.assertAlmostEqual(seen()[1] - seen()[0], right - left, delta=2)
            engine("view.margins", bottom=790)
            left, right, top, bottom = small = seen()
            self.assertTrue(0 < top and bottom < 411, small)
            engine("view.margins", bottom=300)
            back = seen()
            self.assertGreater(max((back[1] - back[0]) / 900, (back[3] - back[2]) / 900), 0.6)
            # Closer still, to a detail: nothing moves it any more.
            gesture(2, 4.0, 450, 450)
            gesture(1, 250)
            detail = seen()
            self.assertGreater(detail[1] - detail[0], 900)
            for again in (False, True):
                engine("view.approach", again=again)
                engine("view.margins", bottom=500 if again else 300)
                now = seen()
                self.assertAlmostEqual(now[1] - now[0], detail[1] - detail[0], delta=2)
            engine("view.margins", bottom=300)
            # Nor when the user looks at the whole plate, but for another tool.
            gesture(2, 0.2, 450, 450)
            gesture(2, 0.2, 450, 450)
            away = seen()
            engine("view.approach", again=True)
            self.assertAlmostEqual(seen()[1] - seen()[0], away[1] - away[0], delta=1)
            engine("view.approach")
            self.assertGreater(seen()[1] - seen()[0], 3 * (far[1] - far[0]))
        finally:
            engine("view.margins")
            engine("view.select", instances=[])

    def test_cut_plane(self):
        instance = engine("model.add", path=str(CUBE))["scene"]["objects"][0]["instances"][0]
        whole = picture("whole")
        engine("view.cut", instance=instance["id"], at=12, tiltX=10)
        self.assertNotEqual(picture("cut-plane"), whole)
        engine("view.cut")

    def test_margins_keep_the_view_in_the_free_part(self):
        reset()
        item = engine("model.add", path=str(CUBE))["scene"]["objects"][0]["instances"][0]
        center = [(a + b) / 2 for a, b in zip(item["min"], item["max"])]
        engine("view.look", direction="iso")
        try:
            engine.picture(900, 1200)
            engine("view.margins", bottom=600)
            engine("view.frame")
            time.sleep(0.5)
            x, y = engine.project(*center)
            self.assertAlmostEqual(x, 450, delta=40)
            self.assertAlmostEqual(y, 300, delta=40)
            self.assertEqual(engine.pick(x, y)["instance"], item["id"])
            back = engine.unproject(x, y, center[2])
            self.assertAlmostEqual(back[0], center[0], delta=0.1)
            self.assertAlmostEqual(back[1], center[1], delta=0.1)
            picture("margins")
        finally:
            engine("view.margins")


class Handles(unittest.TestCase):
    """What a finger takes around the selection to turn it, move it or size it."""

    SIZE = 900, 1200

    def setUp(self):
        reset()
        engine("view.margins")
        self.look("iso")
        self.addCleanup(lambda: (engine.hold(3), engine.handles("")))

    def add(self, shape="cube", size=(40, 30, 20)):
        scene = engine("shape.add", shape=shape, size=10)
        item = scene["objects"][-1]["instances"][0]
        now = [b - a for a, b in zip(item["min"], item["max"])]
        engine("scale", instances=[item["id"]], by=[a / b for a, b in zip(size, now)])
        return item["id"]

    def look(self, direction):
        engine("view.look", direction=direction)
        engine.picture()
        time.sleep(0.35)
        engine.picture()

    def show(self, kind, *instances):
        engine("view.select", instances=list(instances))
        engine.handles(kind)
        engine("view.frame", selection=True)
        engine.picture()
        time.sleep(0.35)
        engine.picture()

    def grips(self):
        """The middle of what the finger reaches of each one."""
        found = {}
        for y in range(0, self.SIZE[1], 10):
            for x in range(0, self.SIZE[0], 10):
                if (grip := engine.grip(x, y)):
                    found.setdefault(grip, []).append((x, y))
        return {grip: tuple(sum(c) / len(at) for c in zip(*at)) for grip, at in found.items()}

    def placed(self, instance):
        return next(i for o in engine("scene")["objects"] for i in o["instances"] if i["id"] == instance)

    def turn_until(self, grip, wanted):
        """A finger that takes a handle and pulls it around until this answers yes."""
        x, y = self.grips()[grip]
        self.assertEqual(engine.hold(0, x, y)["handle"], grip)
        for radius in range(6, 700, 6):
            for way in range(0, 360, 15):
                held = engine.hold(1, x + radius * math.cos(math.radians(way)), y + radius * math.sin(math.radians(way)))
                if wanted(held):
                    return held
        self.fail("never there")

    def test_a_band_around_a_detailed_piece(self):
        """The height brush did its work again for each triangle it touched: 18 s for two touches on this one."""
        reset()
        item = engine("model.add", ready="benchy", name="Benchy")["scene"]["objects"][0]
        engine("view.look", direction="front")
        engine("view.frame")
        picture("band-before")
        time.sleep(0.4)
        engine("paint.begin", instance=item["instances"][0]["id"], kind="seam")
        engine("paint.tool", tool="height", height=5, state=1)
        middle = [sum(item["instances"][0][side][i] for side in ("min", "max")) / 2 for i in range(3)]
        since = time.time()
        for z in (15, 25):
            spot = engine.project(middle[0], middle[1], z)
            engine.paint(0, *spot)
            engine.paint(2, *spot)
        engine("paint.end")
        self.assertLess(time.time() - since, 5)
        self.assertTrue(engine("scene")["objects"][0]["volumes"][0]["seamPainted"])

    def test_which_ones(self):
        self.assertEqual(self.grips(), {})
        box = self.add()
        self.show("turn", box)
        self.assertEqual(set(self.grips()), {1, 2, 3})
        self.show("move", box)
        self.assertEqual(set(self.grips()), {4, 5})
        self.show("size", box)
        self.assertEqual(set(self.grips()), {10})
        engine.handles("")
        self.assertEqual(self.grips(), {})
        self.show("turn")
        self.assertEqual(self.grips(), {}, "nothing is selected")
        self.assertIsNone(engine.hold(0, 450, 600))
        self.assertIsNone(engine.hold(1, 460, 600))

    def test_always_within_reach(self):
        """Neither lost behind a small object, nor outside of the screen around a large one, nor one over the other."""
        for size in ((3, 3, 3), (40, 30, 20), (10, 10, 200), (240, 240, 5)):
            for look in ("iso", "top", "front", "left"):
                with self.subTest(size=size, look=look):
                    reset()
                    box = self.add(size=size)
                    self.look(look)
                    self.show("turn", box)
                    grips = self.grips()
                    self.assertGreaterEqual(len(grips), 2)
                    for x, y in grips.values():
                        self.assertTrue(20 < x < 880 and 20 < y < 1180, grips)

    def test_the_screen_shows_what_it_will_be(self):
        """The same picture while the finger holds it, and once the engine has done it."""
        def shown(name):
            engine.handles("")
            engine.picture()
            return picture(name)

        def far(a, b):
            return sum(abs(x - y) > 12 for x, y in zip(a[::97], b[::97])) / len(a[::97])

        for kind, grip, method, wanted in (
            ("turn", 1, "rotate", lambda h: 30 < h["value"] < 40), ("turn", 2, "rotate", lambda h: -80 < h["value"] < -60),
            ("turn", 3, "rotate", lambda h: 20 < h["value"] < 40), ("move", 4, "move", lambda h: h["value"] > 15),
            ("move", 5, "move", lambda h: h["value"] < -15), ("size", 10, "scale", lambda h: 1.2 < h["value"] < 1.4),
        ):
            with self.subTest(kind=kind, grip=grip):
                reset()
                one, two = self.add(), self.add("cylinder", (20, 20, 45))
                engine("arrange")
                chosen = [one] if grip % 2 else [one, two]
                self.show(kind, *chosen)
                before = engine.picture()
                held = self.turn_until(grip, wanted)
                engine.hold(2)
                live = shown(f"{kind}-{grip}-live")
                self.assertGreater(far(before, live), 0.003)
                by = held["value"]
                engine(method, instances=chosen, **({"axis": held["axis"], "angle": by} if method == "rotate" else
                                                    {"delta": [a * by for a in held["axis"]]} if method == "move" else {"by": [by] * 3}))
                self.assertLess(far(live, shown(f"{kind}-{grip}-done")), 0.0005)
                self.assertAlmostEqual(self.placed(one)["min"][2], 0, places=3)
                engine("undo")
                engine.handles(kind)
                self.assertLess(far(before, engine.picture()), 0.0005)

    def test_rests(self):
        """It stops where a face lies flat, and every eighth of a turn; elsewhere at whole degrees."""
        wedge = f"{work}/wedge.stl"  # a slope of 35 degrees
        low = 40 * math.tan(math.radians(35))
        points = [(0, 0, 0), (40, 0, 0), (40, 30, 0), (0, 30, 0), (0, 0, low), (0, 30, low)]
        faces = [(0, 2, 1), (0, 3, 2), (0, 1, 4), (3, 5, 2), (0, 4, 5), (0, 5, 3), (1, 2, 5), (1, 5, 4)]
        write_stl(wedge, [[points[i] for i in f] for f in faces])
        item = engine("model.add", path=wedge)["scene"]["objects"][0]["instances"][0]["id"]
        self.show("turn", item)
        x, y = self.grips()[2]
        engine.hold(0, x, y)
        rests, others = {}, set()
        box = self.placed(item)
        middle = [(a + b) / 2 for a, b in zip(box["min"], box["max"])]
        for angle in range(-400, 401):  # all the way around, in half degrees
            way = math.radians(angle / 2)
            held = engine.hold(1, *engine.project(middle[0] + 25 * math.sin(way), middle[1], middle[2] + 25 * math.cos(way)))
            (rests.__setitem__(round(held["value"], 3), held["flat"]) if held["rests"] else others.add(held["value"]))
        engine.hold(3)
        self.assertIn(145, [round(abs(v)) for v, flat in rests.items() if flat])
        # On its upright side one way, on its thin edge the other way.
        self.assertEqual((rests[0], rests[-90], rests[90], rests[45]), (True, True, False, False), rests)
        self.assertTrue(all(value == round(value) for value in others), others)
        slope = next(v for v, flat in rests.items() if flat and round(abs(v)) == 145)
        engine("rotate", instances=[item], axis=[0, 1, 0], angle=slope)
        placed = self.placed(item)
        self.assertAlmostEqual(placed["max"][0] - placed["min"][0], math.hypot(40, low), places=2)  # it lies on its slope

    def test_the_grip_follows_the_finger(self):
        box = self.add()
        self.look("top")
        self.show("turn", box)
        middle, (x, y) = engine.project(128, 128, 0), self.grips()[3]
        start, radius = math.atan2(y - middle[1], x - middle[0]), math.hypot(x - middle[0], y - middle[1])
        engine.hold(0, x, y)
        for step in range(0, 451, 5):  # more than a whole turn, at another distance
            angle = start - math.radians(step)
            held = engine.hold(1, middle[0] + 1.3 * radius * math.cos(angle), middle[1] + 1.3 * radius * math.sin(angle))
            self.assertAlmostEqual(held["value"], step, delta=6)
        self.assertEqual(held["axis"], [0, 0, 1])
        self.assertEqual(held["value"], 450)
        engine.hold(3)
        self.show("move", box)
        x, y = self.grips()[4]
        far = engine.project(128 + 37, 128, 0)[0] - engine.project(128, 128, 0)[0]
        engine.hold(0, x, y)
        self.assertAlmostEqual(engine.hold(1, x + far, y + 200)["value"], 37 * engine.hold(1, x + far, y)["axis"][0], delta=0.6)

    def test_put_back(self):
        box = self.add()
        self.show("turn", box)
        before = engine.picture()
        self.turn_until(1, lambda h: abs(h["value"]) > 40)
        self.assertNotEqual(before, engine.picture())
        engine.hold(3)
        self.assertEqual(before, engine.picture())
        # What changes meanwhile takes it out of the hand.
        x, y = self.grips()[3]
        self.assertIsNotNone(engine.hold(0, x, y))
        engine("rotate", instances=[box], axis=[0, 0, 1], angle=30)
        self.assertIsNone(engine.hold(1, x + 90, y))

    def test_a_part(self):
        box = self.add(size=(60, 60, 20))
        scene = engine("scene")["objects"][0]
        part = engine("shape.add", object=scene["id"], type="negative", shape="cylinder", name="hole")["volume"]
        engine("view.select", instances=[box], volume=part)
        engine.handles("turn")
        engine("view.frame", selection=True)
        time.sleep(0.35)
        engine.picture()
        held = self.turn_until(1, lambda h: h["value"] == 90)
        engine.hold(2)
        engine.handles("")
        live = engine.picture()
        engine("rotate", volume=part, axis=held["axis"], angle=90)
        done = engine.picture()
        self.assertLess(sum(abs(x - y) > 12 for x, y in zip(live[::97], done[::97])) / len(live[::97]), 0.0005)

    def test_not_while_painting_nor_on_the_layers(self):
        box = self.add()
        self.show("turn", box)
        engine("paint.begin", instance=box, kind="seam")
        self.assertEqual(self.grips(), {})
        engine("paint.end")
        engine("view.select", instances=[box])
        self.assertEqual(set(self.grips()), {1, 2, 3})
        engine("slice")
        engine("preview.show", on=True)
        self.assertEqual(self.grips(), {})
        engine("preview.show", on=False)


class Cutting(unittest.TestCase):
    """In two pieces, and what holds them together again."""

    def setUp(self):
        reset()
        self.item = engine("model.add", path=str(CUBE))["scene"]["objects"][0]
        self.instance = self.item["instances"][0]["id"]

    def sizes(self, scene, axis):
        boxes = [o["instances"][0] for o in scene["objects"]]
        return sorted(round(b["max"][axis] - b["min"][axis], 2) for b in boxes)

    def assert_side_by_side(self, scene):
        boxes = [i for o in scene["objects"] for i in o["instances"]]
        for i, a in enumerate(boxes):
            self.assertEqual(a["state"], "inside")
            self.assertAlmostEqual(a["min"][2], 0, places=3)
            for b in boxes[:i]:
                self.assertTrue(any(a["max"][k] < b["min"][k] or b["max"][k] < a["min"][k] for k in (0, 1)))

    def kinds(self, scene):
        return sorted(sorted(v["type"] for v in o["volumes"]) for o in scene["objects"])

    def test_every_direction(self):
        for axis, at in ((2, 10), (0, 128 - 5), (1, 128 - 5)):
            scene = engine("cut", instance=self.instance, axis=axis, at=at)
            self.assertEqual(self.sizes(scene, axis), [10, 20])
            self.assert_side_by_side(scene)
            engine("undo")

    def test_as_parts(self):
        scene = engine("cut", instance=self.instance, at=10, asParts=True)
        self.assertEqual(self.kinds(scene), [["part", "part"]])

    def test_one_side(self):
        for side, height in (("keepUpper", 20), ("keepLower", 10)):
            scene = engine("cut", instance=self.instance, at=10, **{"keepUpper": False, "keepLower": False, side: True})
            self.assertEqual(self.sizes(scene, 2), [height])
            engine("undo")

    def test_other_objects_do_not_move(self):
        other = engine("model.add", path=str(TSHAPE))["scene"]["objects"][-1]
        scene = engine("cut", instance=self.instance, at=10)
        self.assert_side_by_side(scene)
        self.assertEqual(next(o for o in scene["objects"] if o["id"] == other["id"])["instances"][0]["offset"], other["instances"][0]["offset"])

    def test_painting_stays(self):
        engine("paint.begin", kind="support")
        engine("paint.tool", tool="fill", state=1)
        engine("view.look", direction="top")
        time.sleep(0.35)
        x, y = engine.project(128, 128, 30)
        engine.paint(0, x, y)
        engine.paint(2, x, y)
        engine("paint.end", keep=True)
        scene = engine("cut", instance=self.instance, axis=0, at=128)
        self.assertEqual([o["volumes"][0]["supportPainted"] for o in scene["objects"]], [True, True])

    def test_connectors(self):
        pins = {"type": "plug", "size": 5, "depth": 6, "gap": 0.2}
        where = dict(instance=self.instance, axis=2, at=12)
        found = engine("cut.points", **where, connectors=pins, count=2)
        points = found["points"]
        self.assertEqual(len(points), 2)
        self.assertGreater(math.dist(*points), 20)  # in opposite corners
        self.assertAlmostEqual(points[0][2], 12)
        self.assertGreater(found["room"], 25)
        shown = engine("view.cut", **where, connectors={**pins, "points": points})
        self.assertEqual(shown["points"], [True, True])
        picture("cut-pins")
        scene = engine("cut", **where, connectors={**pins, "points": points})
        self.assertEqual(self.kinds(scene), [["negative", "negative", "part"], ["part", "part", "part"]])
        self.assertEqual(self.sizes(scene, 2), [18, 18])  # the pins stand on the lower piece
        self.assert_side_by_side(scene)
        self.assertEqual([w for w in engine("slice")["warnings"] if w["level"] > 0], [])

    def test_kinds_of_connectors(self):
        where = dict(instance=self.instance, axis=0, at=128)
        for kind, extra in (("dowel", 3), ("snap", 0), ("plug", 0)):
            for tapered in (False, True):
                look = {"type": kind, "shape": "hexagon", "size": 6, "depth": 5, "gap": 0.2, "tapered": tapered}
                look["points"] = engine("cut.points", **where, connectors=look, count=3)["points"]
                self.assertEqual(len(look["points"]), 3)
                self.assertEqual(engine("view.cut", **where, connectors=look)["points"], [True] * 3)
                picture(f"cut-{kind}{'-tapered' if tapered else ''}")
                scene = engine("cut", **where, connectors=look)
                self.assertEqual(sum(len(o["instances"]) for o in scene["objects"]), 2 + extra, kind)
                self.assert_side_by_side(scene)
                engine("undo")
                engine("view.cut")

    def test_connectors_by_finger(self):
        engine("view.look", direction="iso")
        time.sleep(0.35)
        look = {"type": "plug", "size": 5, "depth": 5}
        where = dict(instance=self.instance, axis=2, at=15)
        x, y = engine.project(128, 128, 15)
        look["points"] = engine("cut.touch", **where, connectors=look, x=x, y=y)["points"]
        self.assertEqual(len(look["points"]), 1)
        for a, b in zip(look["points"][0], (128, 128, 15)):
            self.assertAlmostEqual(a, b, places=2)
        x, y = engine.project(128, 128, 19)  # its top
        self.assertEqual(engine("cut.touch", **where, connectors=look, x=x, y=y)["points"], [])
        x, y = engine.project(113.5, 128, 15)  # it would stick out
        self.assertTrue(engine("cut.touch", **where, connectors=look, x=x, y=y)["refused"])

    def test_sizes_that_suit_the_object(self):
        where = dict(instance=self.instance, axis=2, at=15)
        found = engine("cut.points", **where, connectors={"type": "dowel"}, count=2, fit=True)
        self.assertEqual((len(found["points"]), found["size"], found["depth"]), (2, 8, 8))
        engine("scale", instances=[self.instance], by=[1, 0.2, 1])  # 6 mm thick
        found = engine("cut.points", **where, connectors={"type": "plug"}, count=2, fit=True)
        self.assertEqual(len(found["points"]), 2)
        self.assertTrue(1 < found["size"] <= 2.5, found)
        self.assertEqual(engine("cut.groove", **where), {"width": 9, "depth": 3.5})
        self.assertEqual(engine("cut.groove", **where, turn=90), {"width": 3, "depth": 1})

    def test_no_room_for_connectors(self):
        found = engine("cut.points", instance=self.instance, axis=2, at=12, connectors={"size": 40, "depth": 5})
        self.assertEqual(found["points"], [])
        found = engine("cut.points", instance=self.instance, axis=2, at=12, connectors={"size": 5, "depth": 19})
        self.assertEqual(found["points"], [])  # it would come out at the top

    def test_dovetail(self):
        where = dict(instance=self.instance, axis=0, at=128, groove={"width": 10, "depth": 4, "gap": 0.1})
        engine("view.cut", **where)
        picture("cut-dovetail")
        scene = engine("cut", **where)
        self.assertEqual(self.kinds(scene), [["part"], ["part"]])
        self.assertGreater(sum(self.sizes(scene, 0)), 33)  # one goes into the other
        self.assert_side_by_side(scene)

    def test_refusals(self):
        with self.assertRaises(EngineError):
            engine("cut", instance=self.instance, at=50)
        with self.assertRaises(EngineError):
            engine("cut", instance=self.instance, at=10, axis=3)
        with self.assertRaises(EngineError):
            engine("cut", instance=self.instance, at=10, groove={"width": 2, "depth": 4, "flaps": 120})
        self.assertEqual(len(engine("scene")["objects"]), 1)


class Slicing(unittest.TestCase):
    def setUp(self):
        reset()

    def test_cube(self):
        engine("model.add", path=str(CUBE))
        result = engine("slice")
        self.assertEqual(result["layers"], 150)
        self.assertGreater(result["time"], 300)
        self.assertGreater(result["grams"], 5)
        self.assertTrue(result["name"].endswith(".gcode"))
        self.assertEqual(engine.progress()[0], -1)
        used = result["filaments"][0]["course"]  # of 150 layers, in 100 steps
        self.assertEqual((len(used), len(result["course"])), (100, 100))
        self.assertAlmostEqual(used[-1], result["grams"], delta=0.06)
        self.assertAlmostEqual(result["course"][-1], result["time"], delta=2)
        self.assertEqual((used, result["course"]), (sorted(used), sorted(result["course"])))
        self.assertAlmostEqual(used[49] / used[-1], 0.5, delta=0.06)  # a cube: as much at each layer
        engine("preview.show", on=True)
        info = engine("preview.info")
        self.assertEqual(len(info["layers"]), 150)
        self.assertIn("Outer wall", [r["name"] for r in info["roles"]])
        picture("preview")
        engine.layers(0, 40)
        legend = engine("preview.mode", type=next(m["id"] for m in info["modes"] if m["name"] == "Speed"))
        self.assertGreater(len(legend), 2)
        picture("preview-speed")
        engine.moves(engine("preview.move")["first"] + 200)
        move = engine("preview.move")
        lines = engine("preview.gcode", line=move["line"], count=3)["lines"]
        self.assertRegex(lines[0], r"^G[0-3] ")
        engine("preview.show", on=False)
        path = f"{work}/{result['name']}"
        engine("gcode.save", path=path)
        text = pathlib.Path(path).read_text()
        self.assertIn("; filament used [g]", text)
        self.assertIn("thumbnail begin", text)

    def test_scales_of_colours(self):
        """They are those of the layers on the screen, not of the slicing before. Without a command for it, there is no pressure advance."""
        engine("printer.select", preset="Elegoo Neptune 4 0.4 nozzle")
        engine("shape.add", shape="cube", size=12)
        for height in ("0.2", "0.28", "0.2"):
            engine("config.set", type="print", values={"layer_height": height})
            engine("slice")
            engine("preview.show", on=True)
            info = engine("preview.info")
            scales = {m["name"]: [v["value"] for v in engine("preview.mode", type=m["id"])] for m in info["modes"]}
            self.assertAlmostEqual(scales["Layer Time"][0], min(info["layerTimes"]), delta=0.02)
            self.assertAlmostEqual(scales["Layer Time"][-1], max(info["layerTimes"]), delta=0.02)
            self.assertEqual(scales["Pressure Advance"], [0])
        engine("preview.show", on=False)

    def test_twice(self):
        """Nothing changed, or a change was undone: the same G-code, not an empty one."""
        engine("model.add", path=str(TSHAPE))
        first = engine("slice")
        self.assertGreater(first["grams"], 1)
        self.assertEqual(engine("slice"), first)
        engine("rotate", axis=[1, 0, 0], angle=90)
        engine("undo")
        self.assertEqual(engine("slice"), first)
        engine("preview.show", on=True)
        self.assertEqual(len(engine("preview.info")["layers"]), first["layers"])
        engine("preview.show", on=False)

    def test_problems_found_while_slicing_are_explained(self):
        write_stl(f"{work}/foot.stl", box_triangles(0, 0, 0, 0.05, 0.05, 3) + box_triangles(0, 0, 3, 20, 20, 20))
        engine("model.add", path=f"{work}/foot.stl")
        with self.assertRaisesRegex(EngineError, "^foot: .*first layer"):
            engine("slice")

    def test_nothing_to_slice(self):
        with self.assertRaises(EngineError):
            engine("slice")
        item = engine("model.add", path=str(CUBE))["scene"]["objects"][0]
        engine("move", instances=[item["instances"][0]["id"]], delta=[120, 0, 0])
        with self.assertRaisesRegex(EngineError, "boundary"):
            engine("slice")

    def test_collisions_are_reported(self):
        item = engine("model.add", path=str(CUBE))["scene"]["objects"][0]
        engine("duplicate", objects=[item["id"]], copies=1)
        copies = engine("scene")["objects"][0]["instances"]
        delta = [copies[0]["offset"][i] - copies[1]["offset"][i] + (20 if i == 0 else 0) for i in range(3)]
        engine("move", instances=[copies[1]["id"]], delta=delta)
        result = engine("slice")
        self.assertTrue(any("onflict" in w["text"] for w in result["warnings"]), result["warnings"])

    def test_cancel(self):
        item = engine("shape.add", shape="sphere", size=120)["objects"][0]
        engine("object.config", object=item["id"], key="layer_height", value=0.08)
        errors = []

        def run():
            try:
                engine("slice")
            except EngineError as error:
                errors.append(str(error))

        thread = threading.Thread(target=run)
        thread.start()
        while engine.progress()[0] < 5 and thread.is_alive():
            time.sleep(0.02)
        self.assertEqual(len(engine("scene")["objects"]), 1)  # the engine answers while slicing
        start = time.time()
        engine.cancel()
        thread.join(20)
        self.assertFalse(thread.is_alive())
        self.assertEqual(errors, ["canceled"])
        self.assertLess(time.time() - start, 10)

    def test_painted_supports(self):
        engine("model.add", path=str(TSHAPE))
        engine("config.set", type="print", values={"enable_support": True, "support_type": "normal(manual)"})
        without = engine("slice")
        self.assertEqual(without["filaments"][0]["support"], 0)
        engine("paint.begin", kind="support", overhangAngle=40)
        engine("paint.overhangs", angle=45, state=1)
        engine("view.look", direction="bottom")
        time.sleep(0.35)
        picture("painted")
        scene = engine("paint.end")
        self.assertTrue(scene["objects"][0]["volumes"][0]["supportPainted"])
        self.assertGreater(engine("slice")["filaments"][0]["support"], 0.1)

    def test_settings_given_to_other_objects(self):
        ids = [engine("shape.add", shape=s, size=10, name=s)["objects"][-1]["id"] for s in ("cube", "sphere", "cone")]
        engine("extruder", objects=[ids[1]], extruder=1)
        engine("object.config", object=ids[0], key="wall_loops", value=6)
        engine("object.config", object=ids[0], key="enable_support", value=True)
        engine("object.config", object=ids[1], key="sparse_infill_density", value="40%")
        own = lambda scene: [{k: v for k, v in o["config"].items() if k != "extruder"} for o in scene["objects"]]
        before = engine("scene")
        self.assertEqual(own(before), [{"wall_loops": "6", "enable_support": "1"}, {"sparse_infill_density": "40%"}, {}])
        scene = engine("object.settings", **{"from": ids[0], "objects": ids[1:]})
        self.assertEqual(own(scene), [{"wall_loops": "6", "enable_support": "1"}] * 3)
        self.assertEqual([o["extruder"] for o in scene["objects"]], [o["extruder"] for o in before["objects"]])
        self.assertEqual(own(engine("undo")), own(before))
        self.assertEqual(own(engine("object.settings", objects=ids)), [{}] * 3)
        with self.assertRaises(EngineError):
            engine("object.settings", objects=[12345])

    def test_ready_models(self):
        sizes = {"benchy": (60, 31, 48), "cube": None, "tolerance": (57.9, 14.4, 6.4), "fdm-test": (75, 70, 92), "cat": (28.5, 28.5, 35),
                 "voron-cube": (30, 30, 30), "bunny": (120, 92.1, 118.4), "strings": None}
        for name, size in sizes.items():
            engine("clear")
            scene = engine("model.add", ready=name, name="Test", settings=False)["scene"]
            picture(f"ready-{name}")
            low = min(i["min"][2] for o in scene["objects"] for i in o["instances"])
            self.assertAlmostEqual(low, 0, delta=0.01, msg=name)
            self.assertTrue(all(i["state"] == "inside" for o in scene["objects"] for i in o["instances"]), name)
            if size:
                item = scene["objects"][0]["instances"][0]
                for axis in range(3):
                    self.assertAlmostEqual(item["max"][axis] - item["min"][axis], size[axis], delta=0.11, msg=name)
                self.assertEqual(scene["objects"][0]["name"], "Test")
            self.assertEqual("min_width_top_surface" in scene["objects"][0]["config"], name == "strings", name)
            if name in ("tolerance", "cat", "strings"):
                engine("slice")
        for name in ("../calibration/vfa", "", "nothing"):
            with self.assertRaises(EngineError):
                engine("model.add", ready=name)

    def test_logo_in_four_pieces(self):
        """The example of the guide of the app: what it says must stay true."""
        engine("filaments.set", slots=[{"preset": "Elegoo PLA @EC2", "color": c} for c in ("#1B1E25", "#35D07A", "#F5F5F2", "#FF5A2B")])
        scene = engine("model.add", ready="decider", name="Décider", settings=False)["scene"]
        self.assertEqual([o["name"] for o in scene["objects"]], ["Contour", "Lettre d", "Lettres écide", "Lettre r"])
        self.assertEqual([o["extruder"] for o in scene["objects"]], [1, 2, 3, 4])
        self.assertTrue(all(o["instances"][0]["state"] == "inside" for o in scene["objects"]))
        picture("ready-decider")
        # Together, the letters are on the plate, 1.6 mm up, and do not go over each other.
        shown = engine("assembly.show", apart=1)
        engine("assembly.show")
        self.assertTrue(shown["known"])
        outline, *letters = shown["pieces"]
        for before, after in zip(letters, letters[1:]):
            self.assertLess(before["max"][0], after["min"][0])
        for letter in letters:
            self.assertAlmostEqual(letter["min"][2], outline["min"][2] + 1.6, delta=0.01)
            self.assertGreater(letter["min"][0], outline["min"][0])
            self.assertLess(letter["max"][0], outline["max"][0])

        def cost(result):
            return result["filamentChanges"], sum(f["flushed"] + f["tower"] for f in result["filaments"]), result["time"] / 60
        changes, wasted, minutes = cost(engine("slice"))
        self.assertEqual(changes, 59)
        self.assertAlmostEqual(wasted, 32, delta=1)
        self.assertAlmostEqual(minutes, 119, delta=3)
        engine("advice.apply", oneByOne=True)
        changes, wasted, minutes = cost(engine("slice"))
        self.assertEqual(changes, 3)
        self.assertAlmostEqual(wasted, 2, delta=.5)
        self.assertAlmostEqual(minutes, 19, delta=2)

    def test_filaments_of_different_temperatures(self):
        engine("filaments.set", slots=[{"preset": "Elegoo PLA @EC2", "color": "#112233"}, {"preset": "Elegoo PETG @EC2", "color": "#FFEEDD"}])
        engine("shape.add", shape="cube", size=10)
        scene = engine("shape.add", shape="cube", size=10)
        engine("slice")  # both in PLA
        engine("extruder", objects=[scene["objects"][1]["id"]], extruder=2)
        with self.assertRaises(EngineError) as refusal:
            engine("slice")
        self.assertEqual(str(refusal.exception), "mixed-temperatures")
        result = engine("slice", mixed=True)
        self.assertEqual([f["slot"] for f in result["filaments"]], [0, 1])
        self.assertTrue(any("temperature" in w["text"] for w in result["warnings"]), result["warnings"])
        engine("clear")
        with self.assertRaises(EngineError):
            engine("slice", mixed=False)

    def test_two_colors_by_finger(self):
        engine("filaments.set", slots=[{"preset": "Elegoo PLA @EC2", "color": "#E53935"}, {"preset": "Elegoo PLA @EC2", "color": "#FFFFFF"}])
        engine("model.add", path=str(CUBE))
        engine("view.look", direction="top")
        time.sleep(0.35)
        engine.picture()
        engine("paint.begin", kind="color")
        engine("paint.tool", tool="sphere", radius=5, state=2)
        start, end = engine.project(120, 128, 30), engine.project(136, 128, 30)
        self.assertTrue(engine.paint(0, *start))
        for i in range(1, 11):
            engine.paint(1, *(a + (b - a) * i / 10 for a, b in zip(start, end)))
        engine.paint(2, *end)
        self.assertFalse(engine.paint(0, 3, 3))  # beside the model: moves the camera
        self.assertTrue(engine("paint.undo")["redo"])
        engine("paint.redo")
        picture("two-colors")
        self.assertTrue(engine("paint.end")["objects"][0]["volumes"][0]["colorPainted"])
        result = engine("slice")
        self.assertEqual(len(result["filaments"]), 2)
        self.assertGreater(result["filamentChanges"], 0)


class Advisor(unittest.TestCase):
    """The assistant: which side down, and what it costs."""

    def setUp(self):
        reset()

    def add(self, path=TSHAPE):
        reply = engine("model.add", path=str(path), name=pathlib.Path(path).name)
        return reply["objects"][0]

    def test_a_first_glance_gives_way(self):
        """What the assistant sees at first is only a help: the next call never waits for it."""
        item = engine("shape.add", shape="torus", size=60, name="Ring")["objects"][0]["id"]
        while engine("scene")["objects"][0]["volumes"][0]["triangles"] < 200000:
            engine("smooth", objects=[item])
        whole = engine("advice", object=item)
        self.assertEqual(engine("advice", object=item, glance=True), whole)
        # Asked to give way before it begins, as when both wait for the same work.
        engine.give_way()
        with self.assertRaisesRegex(EngineError, "canceled"):
            engine("advice", object=item, glance=True)
        # The call that came first is done now: nothing waits any more.
        engine("scene")
        self.assertEqual(engine("advice", object=item, glance=True), whole)
        # While it works.
        timer = threading.Timer(0.02, engine.give_way)
        timer.start()
        with self.assertRaisesRegex(EngineError, "canceled"):
            engine("advice", object=item, glance=True)
        timer.join()
        # What the user asked for never does.
        engine.give_way()
        self.assertEqual(engine("advice", object=item), whole)

    def test_postures(self):
        # A T standing on its foot: it needs supports, unless it lies on its side or upside down.
        postures = engine("advice", object=self.add())
        first, best = postures[0], postures[1]
        self.assertEqual(first["up"], [0, 0, 1])
        self.assertGreater(first["hanging"], 100)
        self.assertGreater(first["support"], 1)
        self.assertEqual(best["hanging"], 0)
        self.assertLess(best["height"], first["height"])
        self.assertLess(best["cost"], first["cost"])
        self.assertEqual([p["cost"] for p in postures[1:]], sorted(p["cost"] for p in postures[1:]))
        self.assertTrue(all(p["contact"] > 0 for p in postures))

    def test_on_a_point(self):
        """A spike that stands on three points: looking for its smallest box crashed the versions before 0.11."""
        low = [(-17.197074, 0.650775), (-17.129928, 0.017945), (-17.516700, 0.404716)]
        middle = [sum(p[i] for p in low) / 3 for i in (0, 1)]
        points = [(*p, 0) for p in low] + [(*(m + 40 * (c - m) for c, m in zip(p, middle)), 20) for p in low]
        faces = [(0, 1, 2), (3, 5, 4)] + [f for i, j in ((0, 1), (1, 2), (2, 0)) for f in ((i, j + 3, j), (i, i + 3, j + 3))]
        write_stl(f"{work}/spike.stl", [[points[i] for i in f] for f in faces])
        first, *others = engine("advice", object=self.add(f"{work}/spike.stl"))
        self.assertLess(first["contact"], 0.2)
        self.assertGreater(first["cost"], min(p["cost"] for p in others))

    def test_a_long_piece_fits_from_corner_to_corner(self):
        def bar(*size):
            reset()
            return engine("shape.add", shape="cube", size=list(size))["objects"][0]["id"]

        def applied(object):
            now, *others = engine("advice", object=object)
            self.assertFalse(now["fits"])
            self.assertTrue(others and all(p["fits"] for p in others))
            turns = [{"object": object, "up": others[0]["up"]}]
            self.assertGreater(engine("advice.try", turns=turns)["time"], 0)
            item = engine("advice.apply", turns=turns)["objects"][0]
            self.assertEqual(item["instances"][0]["state"], "inside")
            self.assertTrue(engine("advice", object=object)[0]["fits"])
            return others[0], item["instances"][0]

        # Standing, it is too high: it lies down, across the bed.
        best, there = applied(bar(20, 20, 330))
        self.assertTrue(best["diagonal"])
        self.assertAlmostEqual(there["max"][2], 20, places=2)
        # Already lying on the right side.
        best, there = applied(bar(330, 20, 10))
        self.assertEqual([best["diagonal"], best["spun"], best["up"]], [True, True, [0, 0, 1]])
        # Too high, but short enough to lie along a side.
        best, there = applied(bar(20, 30, 257))
        self.assertAlmostEqual(there["max"][2], 20, delta=10.01)
        # Nothing to do for these.
        for size in ((350, 40, 40), (260, 260, 260)):
            self.assertEqual([p["fits"] for p in engine("advice", object=bar(*size))], [False], size)

    def test_equal_postures_are_not_repeated(self):
        self.assertEqual(len(engine("advice", object=self.add(CUBE))), 1)

    def test_postures_follow_the_plate(self):
        object = self.add()
        best = engine("advice", object=object)[1]
        engine("advice.apply", turns=[{"object": object, "up": best["up"]}])
        now = engine("advice", object=object)[0]
        for key in ("height", "contact", "hanging"):
            self.assertAlmostEqual(now[key], best[key], delta=max(1, best[key] * 0.03), msg=key)

    def test_closed_holes_need_no_support(self):
        # A small hole closes by itself, a large opening does not.
        def bridge(width, height):
            path = f"{work}/bridge-{width}-{height}.stl"
            right = 20 + width
            write_stl(path, box_triangles(0, 0, 0, 10, 20, height) + box_triangles(right - 10, 0, 0, right, 20, height) + box_triangles(0, 0, height, right, 20, height + 8))
            engine("clear")
            return engine("advice.try", turns=[{"object": self.add(path), "up": [0, 0, 1]}])

        self.assertTrue(bridge(40, 30)["needed"])
        self.assertFalse(bridge(1, 30)["needed"])

    def hollow(self, name="hollow", slot=0):
        # A closed box with walls of 3 mm, 26 mm apart: its ceiling holds from one to the other when it stands. With a slot, nothing holds it.
        path = f"{work}/{name}.stl"
        inside = [triangle[::-1] for triangle in box_triangles(3, 3, 3, 29, 87, 77)]
        shell = box_triangles(0, 0, 0, 32, 90, 80) + inside
        if slot:
            left, right = 16 - slot / 2, 16 + slot / 2
            shell = (
                box_triangles(0, 0, 0, 3, 90, 80) + box_triangles(29, 0, 0, 32, 90, 80) + box_triangles(0, 0, 0, 32, 90, 3)
                + box_triangles(3, 0, 77, left, 90, 80) + box_triangles(right, 0, 77, 29, 90, 80)
            )
        write_stl(path, shell)
        return self.add(path)

    def test_ceilings_that_hold_by_themselves(self):
        standing = engine("advice", object=self.hollow())[0]
        self.assertAlmostEqual(standing["bridged"], 26 * 84, delta=120)
        self.assertLess(standing["hanging"], 60)
        self.assertFalse(standing["needed"])
        engine("clear")
        # The same ceiling cut in the middle: two shelves that nothing holds.
        cut = engine("advice", object=self.hollow("slot", slot=10))[0]
        self.assertLess(cut["bridged"], 60)
        self.assertGreater(cut["hanging"], 1000)
        self.assertTrue(cut["needed"])

    def test_no_supports_under_bridges(self):
        object = self.hollow()
        engine("shape.add", object=object, shape="cube", type="part", size=[20, 30, 3], at=[42, 45, 51.5])
        full = engine("advice.try")
        self.assertTrue(full["needed"])
        self.assertFalse(full["bridges"])
        free = engine("advice.try", bridges=True)
        self.assertTrue(free["needed"])
        self.assertTrue(free["bridges"])
        self.assertLess(free["supports"], full["supports"] * 0.5)
        self.assertFalse(engine("scene")["objects"][0]["volumes"][0]["supportPainted"])

        # What was tried is what one gets, and one step takes it back.
        scene = engine("advice.apply", bridges=True, values={"enable_support": True})
        self.assertTrue(scene["objects"][0]["volumes"][0]["supportPainted"])
        self.assertAlmostEqual(engine("slice")["time"], free["time"], delta=1)
        # This paint is not a choice of the user: the next search may change it.
        again = engine("advice.try")
        self.assertTrue(again["needed"])
        self.assertAlmostEqual(again["time"], free["time"], delta=1)
        self.assertAlmostEqual(engine("advice.try", bridges=False)["time"], full["time"], delta=1)
        self.assertFalse(engine("undo")["objects"][0]["volumes"][0]["supportPainted"])

    def test_stands_along_its_walls(self):
        # A tab at two corners: the smallest box around it is tilted, but nobody would print it so.
        path = f"{work}/tabs.stl"
        write_stl(path, box_triangles(0, 0, 0, 40, 50, 150) + box_triangles(40, 0, 0, 52, 50, 4) + box_triangles(-12, 0, 146, 0, 50, 150))
        object = self.add(path)
        scene = engine("advice.apply", turns=[{"object": object, "up": [0, 1, 0]}])
        place = scene["objects"][0]["instances"][0]
        size = sorted(high - low for low, high in zip(place["min"], place["max"]))
        for got, wanted in zip(size, (50, 64, 150)):
            self.assertAlmostEqual(got, wanted, delta=0.05)

    def test_no_posture_on_an_edge(self):
        list = engine("advice", object=self.hollow())
        self.assertGreater(min(p["base"] for p in list[:3]), 20)

    def test_try_changes_nothing(self):
        object = self.add()
        engine("config.set", type="print", values={"wall_loops": 4})
        before, presets, values = engine("scene"), engine("presets"), engine("config", type="print")
        up = engine("advice", object=object)[1]["up"]
        reply = engine("advice.try", turns=[{"object": object, "up": up}], preset="0.28mm Extra Draft @Elegoo C2 0.4 nozzle", values={"wall_loops": 2})
        self.assertEqual(engine("scene"), before)
        self.assertEqual(engine("presets"), presets)
        self.assertEqual(engine("config", type="print"), values)
        self.assertEqual(before["undo"], engine("scene")["undo"])
        self.assertGreater(reply["time"], 60)
        self.assertGreater(reply["grams"], 1)
        with open(reply["picture"], "rb") as file:
            self.assertEqual(file.read(4), b"\x89PNG")

    def test_supports_only_when_needed(self):
        object = self.add()
        upright = engine("advice.try")
        self.assertTrue(upright["needed"])
        self.assertGreater(upright["supports"], 0.5)
        lying = engine("advice.try", turns=[{"object": object, "up": engine("advice", object=object)[1]["up"]}])
        self.assertFalse(lying["needed"])
        self.assertEqual(lying["supports"], 0)
        self.assertLess(lying["time"], upright["time"])
        self.assertLess(lying["grams"], upright["grams"])

    def test_an_edge_needs_supports(self):
        # A cube on its corner has nothing on the plate.
        object = self.add(CUBE)
        reply = engine("advice.try", turns=[{"object": object, "up": [1, 1, 1]}])
        self.assertTrue(reply["needed"])

    def test_applied_as_it_was_tried(self):
        object = self.add()
        plan = {
            "turns": [{"object": object, "up": engine("advice", object=object)[1]["up"]}],
            "preset": "0.28mm Extra Draft @Elegoo C2 0.4 nozzle",
            "values": {"wall_loops": 3},
        }
        tried = engine("advice.try", **plan)
        plan["values"]["enable_support"] = tried["needed"]
        reply = engine("advice.apply", **plan)
        self.assertTrue(reply["presets"])
        self.assertTrue(engine("presets")["print"]["preset"].startswith("0.28mm"))
        result = engine("slice")
        self.assertAlmostEqual(result["time"], tried["time"], delta=1)
        self.assertAlmostEqual(result["grams"], tried["grams"], places=3)

        # One step back: the object and the settings.
        reply = engine("undo")
        self.assertTrue(reply["presets"])
        self.assertTrue(engine("presets")["print"]["preset"].startswith("0.20mm"))
        self.assertFalse(engine("presets")["print"]["dirty"])
        self.assertAlmostEqual(reply["objects"][0]["instances"][0]["max"][2], 38, places=2)
        reply = engine("redo")
        self.assertTrue(engine("presets")["print"]["preset"].startswith("0.28mm"))
        self.assertEqual(engine("config", type="print")["values"]["wall_loops"], "3")
        self.assertLess(reply["objects"][0]["instances"][0]["max"][2], 30)

    def test_one_object_among_others(self):
        self.add(CUBE)
        object = self.add()
        plate = engine("advice.try")
        alone = engine("advice.try", objects=[object], values={"sparse_infill_density": "50%"})
        self.assertLess(alone["time"], plate["time"])
        reply = engine("advice.apply", objects=[object], values={"sparse_infill_density": "50%", "enable_support": True})
        changed = [o for o in reply["objects"] if o["id"] == object][0]
        self.assertEqual(changed["config"]["sparse_infill_density"], "50%")
        self.assertEqual(engine("config", type="print")["values"]["enable_support"], "0")
        self.assertFalse(engine("presets")["print"]["dirty"])

    def test_copies_turn_together(self):
        object = self.add()
        scene = engine("duplicate", objects=[object], copies=2)
        engine("rotate", instances=[scene["objects"][0]["instances"][1]["id"]], axis=[0, 0, 1], angle=37)
        scene = engine("advice.apply", turns=[{"object": object, "up": [0, 0, -1]}])
        Plate.assert_inside(self, scene)
        plate = engine("advice.try")
        self.assertFalse(plate["needed"])

    def test_refusals(self):
        self.add(CUBE)
        for plan in ({"preset": "nothing like it"}, {"objects": [424242]}, {"values": {"no_such_option": 1}}, {"values": {"wall_loops": -4}}):
            with self.subTest(plan):
                before = engine("scene"), engine("presets"), engine("config", type="print")
                for method in ("advice.try", "advice.apply"):
                    with self.assertRaises(EngineError):
                        engine(method, **plan)
                    self.assertEqual((engine("scene"), engine("presets"), engine("config", type="print")), before)

    def test_cancel(self):
        engine("shape.add", shape="sphere", size=120)
        problems = []

        def run():
            try:
                engine("advice.try", values={"layer_height": 0.08})
            except EngineError as error:
                problems.append(str(error))

        thread = threading.Thread(target=run)
        thread.start()
        while engine.progress()[0] < 5 and thread.is_alive():
            time.sleep(0.02)
        engine.cancel()
        thread.join(20)
        self.assertFalse(thread.is_alive())
        self.assertEqual(problems, ["canceled"])
        self.assertGreater(engine("advice.try")["time"], 60)


class Smooth(unittest.TestCase):
    """A heavy object neither holds the interface nor takes all the memory of the phone."""

    @classmethod
    def setUpClass(cls):
        """A twisted vase of 200,000 triangles, and a drawing of 240 solids."""
        cls.vase, sides, rings = f"{work}/vase.stl", 500, 200
        points = []
        for ring in range(rings + 1):
            for side in range(sides):
                angle = 2 * math.pi * side / sides + ring / rings
                radius = 25 + 6 * math.sin(3 * ring / rings) + 1.5 * math.cos(9 * angle)
                points.append((radius * math.cos(angle), radius * math.sin(angle), 0.2 * ring))
        around = [(side, (side + 1) % sides) for side in range(sides)]
        faces = [f for ring in range(0, rings * sides, sides) for a, b in around
                 for f in ((ring + a, ring + b, ring + b + sides), (ring + a, ring + b + sides, ring + a + sides))]
        points += [(0, 0, 0), (0, 0, 0.2 * rings)]
        faces += [f for a, b in around for f in ((-2, b, a), (-1, rings * sides + a, rings * sides + b))]
        write_stl(cls.vase, [[points[i] for i in f] for f in faces])

        cls.drawing = f"{work}/many.step"
        head, body = (FIXTURES / "peg.step").read_text().split("DATA;\n")
        body, end = body.split("ENDSEC;")
        count = max(int(n) for n in re.findall(r"^#(\d+)", body, re.M)) + 1
        with open(cls.drawing, "w") as file:
            file.write(head + "DATA;\n")
            for copy in range(120):
                file.write(re.sub(r"#(\d+)", lambda m: f"#{int(m[1]) + copy * count}", body))
            file.write("ENDSEC;" + end)

    def setUp(self):
        reset()
        self.addCleanup(lambda: engine.lib.sc_view_window(engine.handle, None, 0, 0))

    def while_it(self, action, *checks):
        """The longest that each of these took, in seconds, while the engine does something else."""
        done, errors = threading.Event(), []

        def work_on():
            try:
                action()
            except Exception as error:
                errors.append(error)
            done.set()

        longest = [0.0] * len(checks)
        thread = threading.Thread(target=work_on)
        thread.start()
        while not done.is_set():
            for i, check in enumerate(checks):
                start = time.perf_counter()
                check()
                longest[i] = max(longest[i], time.perf_counter() - start)
            time.sleep(0.004)
        thread.join()
        if errors:
            raise errors[0]
        return longest

    def test_the_finger_never_waits(self):
        item = engine("model.add", path=self.vase)["scene"]["objects"][0]
        engine("view.select", instances=[item["instances"][0]["id"]])
        engine.lib.sc_view_window(engine.handle, 1, 540, 1000)
        engine.handles("turn")
        self.addCleanup(engine.handles, "")
        touch = (lambda: engine.lib.sc_view_gesture(engine.handle, 0, 2, 1, 0), lambda: engine.pick(270, 500), engine.progress,
                 lambda: engine.grip(270, 500), lambda: engine.project(128, 128, 0))
        for name, action in (
            ("open", lambda: engine("model.add", path=self.vase)), ("turn", lambda: engine("rotate", instances=[item["instances"][0]["id"]], axis=[1, 0, 0], angle=30)),
            ("advice", lambda: engine("advice", object=item["id"])), ("undo", lambda: engine("undo")),
            ("save", lambda: engine("project.save", path=f"{work}/heavy.3mf")), ("slice", lambda: engine("slice")),
            ("show", lambda: engine("preview.show", on=True)),
        ):
            with self.subTest(name):
                self.assertLess(max(longest := self.while_it(action, *touch)), 0.1, longest)
        engine("preview.show", on=False)

    def test_the_window(self):
        """Light pictures while a finger turns the layers, then the whole one; and the window is given back at once."""
        engine("model.add", path=self.vase)
        engine("slice")
        self.assertEqual(engine.lib.sc_view_window(engine.handle, 1, 540, 1000), 1)
        engine("preview.show", on=True)
        before, end = engine("view.speed"), time.time() + 2
        while time.time() < end:
            engine.lib.sc_view_gesture(engine.handle, 0, 4, 1, 0)
            time.sleep(0.016)
        moving = engine("view.speed")
        self.assertGreater(moving["pictures"] - before["pictures"], 10)
        self.assertGreater(moving["light"], before["light"])
        end = time.time() + 30
        while (still := engine("view.speed"))["whole"] == before["whole"] and time.time() < end:
            time.sleep(0.05)
        self.assertGreater(still["whole"], before["whole"])
        self.assertEqual((still["width"], still["height"]), (540, 1000))
        # Taken away in the middle of a whole picture, as when the app is left.
        engine.lib.sc_view_gesture(engine.handle, 0, 4, 1, 0)
        time.sleep(0.3)
        start = time.perf_counter()
        engine.lib.sc_view_window(engine.handle, None, 0, 0)
        self.assertLess(time.perf_counter() - start, 0.5)
        engine("preview.show", on=False)

    def test_a_light_picture_looks_like_the_whole_one(self):
        """While the view moves, on a usual phone, then on the slowest one: from above, from the side, and once open."""
        engine("model.add", ready="bunny", name="Bunny")
        engine("slice")
        engine("preview.show", on=True)
        self.addCleanup(lambda: (engine("view.segments", most=0), engine("preview.show", on=False)))
        layers = len(engine("preview.info")["layers"])

        def seen(name, most):
            engine("view.segments", most=most)
            engine.picture()
            time.sleep(0.35)
            return picture(f"layers-{name}-{most}")

        for name, look, last in (("iso", "iso", layers - 1), ("top", "top", layers - 1), ("front", "front", layers - 1), ("open", "iso", layers // 2)):
            engine("view.look", direction=look)
            engine.lib.sc_view_layers(engine.handle, 0, last)
            whole = seen(name, 0)
            engine("preview.show", on=False)
            empty = engine.picture()
            engine("preview.show", on=True)
            drawn = [i for i in range(0, len(whole) - 3, 4 * 13) if sum(abs(whole[i + c] - empty[i + c]) for c in range(3)) > 40]
            self.assertGreater(len(drawn), 500)
            for most, share in ((150000, 0.96), (40000, 0.7)):
                light = seen(name, most)
                self.assertNotEqual(whole, light)
                near = sum(all(abs(whole[i + c] - light[i + c]) < 60 for c in range(3)) for i in drawn) / len(drawn)
                with self.subTest(name=name, most=most, near=round(near, 3)):
                    self.assertGreater(near, share)

    def test_memory(self):
        engine("model.add", path=self.vase)
        engine("slice")
        before = engine("memory")
        after = engine("memory", trim=True)
        self.assertLessEqual(after["used"], before["used"])
        self.assertGreater(after["total"], after["used"])
        self.assertGreater(after["available"], 0)
        # What it dropped is made again when it is needed.
        self.assertGreater(len(engine("preview.info")["layers"]), 100)
        engine("gcode.save", path=f"{work}/trimmed.gcode")
        self.assertGreater(os.path.getsize(f"{work}/trimmed.gcode"), 100000)
        self.assertFalse(engine("slice") is None)

    def test_the_project_is_kept_behind(self):
        folder = pathlib.Path(tempfile.mkdtemp(dir=work))
        path = folder / "current.3mf"
        engine("model.add", path=self.vase)
        start = time.perf_counter()
        engine("project.keep", path=str(path))
        waited = time.perf_counter() - start
        engine("shape.add", shape="cube", size=10)  # not in it: it is as it was then
        self.assertTrue(engine("project.kept"))
        self.assertLess(waited, 0.8 * (time.perf_counter() - start))
        self.assertEqual([f.name for f in folder.iterdir()], ["current.3mf"])
        self.assertEqual(len(engine("project.open", path=str(path))["scene"]["objects"]), 1)
        # The last one counts, and a folder that is gone does not lose the former file.
        for size in (5, 6, 7):
            engine("clear")
            engine("shape.add", shape="cube", size=size)
            engine("project.keep", path=str(path))
        self.assertTrue(engine("project.kept"))
        box = engine("project.open", path=str(path))["scene"]["objects"][0]["instances"][0]
        self.assertAlmostEqual(box["max"][2], 7, places=3)
        engine("project.keep", path=str(folder / "gone" / "current.3mf"))
        self.assertFalse(engine("project.kept"))
        self.assertTrue(path.exists())
        engine("project.keep", path=str(path), empty=True)
        self.assertTrue(engine("project.kept"))
        self.assertFalse(path.exists())

    def test_a_long_drawing_tells_where_it_is_and_stops(self):
        told = []
        self.while_it(lambda: engine("model.add", path=self.drawing), lambda: told.append(engine.progress()))
        percents = [percent for percent, _ in told if percent >= 0]
        self.assertEqual(percents, sorted(percents))
        self.assertGreater(len(set(percents)), 5, set(percents))
        self.assertEqual(len(engine("scene")["objects"]), 1)
        reset()

        def stop():
            if not stopped and told[-1][0] > 10:
                stopped.append(time.perf_counter())
                engine.cancel()

        stopped, told = [], [(0, "")]
        with self.assertRaises(EngineError) as refused:
            self.while_it(lambda: engine("model.add", path=self.drawing), lambda: told.append(engine.progress()), stop)
        self.assertLess(time.perf_counter() - stopped[0], 1.5)
        self.assertIn("cancel", str(refused.exception).lower())
        self.assertEqual(engine("scene")["objects"], [])
        engine("shape.add", shape="cube", size=10)  # and everything goes on


class Pictures(unittest.TestCase):
    """Logos cut into flat colours, and photos told by their thickness."""

    WHITE, BLUE, RED = (255, 255, 255, 255), (16, 80, 192, 255), (208, 16, 32, 255)

    def setUp(self):
        reset()
        engine("filaments.set", slots=[{"preset": "Elegoo PLA @EC2", "color": c} for c in ("#FFFFFF", "#1050C0", "#D01020")])

    @staticmethod
    def pixels(width, height, color):
        """A file with the colour of each pixel, as the app gives it."""
        path = f"{work}/{width}x{height}-{color.__name__}.rgba"
        with open(path, "wb") as file:
            for y in range(height):
                file.write(b"".join(bytes(color(x, y)) for x in range(width)))
        return {"path": path, "width": width, "height": height}

    @staticmethod
    def logo(x, y):
        """A blue disc 160 wide with a red square 80 wide in it, on white. The edge of the disc is soft."""
        if abs(x - 199.5) < 40 and abs(y - 99.5) < 40:
            return Pictures.RED
        inside = max(0, min(1, 80.5 - math.hypot(x - 199.5, y - 99.5)))
        return tuple(round(b * inside + w * (1 - inside)) for b, w in zip(Pictures.BLUE, Pictures.WHITE))

    def has_size(self, object, expected, delta):
        """And nothing of it is open."""
        box = object["instances"][0]
        for low, high, wanted in zip(box["min"], box["max"], expected):
            self.assertAlmostEqual(high - low, wanted, delta=delta)
        self.assertEqual({v["openEdges"] for v in object["volumes"]}, {0})

    INKS = [{"color": "#FFFFFF", "slot": 0}, {"color": "#1050C0", "slot": 2, "name": "Bleu"}, {"color": "#D01020", "slot": 3, "name": "Rouge"}]

    def test_the_colours_of_a_logo(self):
        found = engine("picture.colors", **self.pixels(400, 200, self.logo))
        self.assertEqual({c["color"] for c in found["colors"]}, {"#FFFFFF", "#1050C0", "#D01020"})
        self.assertEqual(found["colors"][found["back"]]["color"], "#FFFFFF")
        self.assertGreater(found["flat"], 0.95)
        self.assertAlmostEqual(sum(c["share"] for c in found["colors"]), 1, places=3)
        self.assertEqual(len(engine("picture.colors", count=2, **self.pixels(400, 200, self.logo))["colors"]), 2)

    def test_a_photo_is_not_a_logo(self):
        def slope(x, y):
            return (x * 255 // 199, y * 255 // 199, 128, 255)
        self.assertLess(engine("picture.colors", **self.pixels(200, 200, slope))["flat"], 0.3)

    def test_colours_one_on_the_other(self):
        scene = engine("picture.add", kind="colors", size=80, thick=0.6, inks=self.INKS, name="Logo", **self.pixels(400, 200, self.logo))
        object = scene["objects"][0]
        self.assertEqual((object["name"], [(v["name"], v["extruder"]) for v in object["volumes"]]), ("Logo", [("Bleu", 2), ("Rouge", 3)]))
        self.has_size(object, (32, 32, 1.2), delta=0.1)
        # The red begins where the blue ends: the filament changes once.
        result = engine("slice")
        self.assertEqual(result["filamentChanges"], 1)
        blue, red = (f["model"] for f in result["filaments"])
        self.assertGreater(blue, 1.8 * red)

    def test_colours_side_by_side_on_a_base(self):
        asked = dict(kind="colors", size=80, thick=0.6, inks=self.INKS, stacked=False, base=1, under={"color": "#FFFFFF", "slot": 1, "name": "Socle"})
        for shape in ("outline", "plate"):
            engine("clear")
            object = engine("picture.add", baseShape=shape, margin=2, **asked, **self.pixels(400, 200, self.logo))["objects"][0]
            self.assertEqual([v["extruder"] for v in object["volumes"]], [1, 2, 3])
            self.has_size(object, (36, 36, 1.6), delta=0.1)
        self.assertGreater(engine("slice")["filamentChanges"], 1)

    def test_what_it_will_look_like(self):
        to = f"{work}/look.rgba"
        pixels = self.pixels(400, 200, self.logo)
        look = engine("picture.look", kind="colors", size=80, inks=[dict(i, shown="#00FF00") if i["slot"] == 3 else i for i in self.INKS], to=to, **pixels)
        def at(x, y):
            """In mm from the middle of the disc."""
            data = pathlib.Path(to).read_bytes()
            self.assertEqual(len(data), look["width"] * look["height"] * 4)
            column, row = (int((v / s + 0.5) * n) for v, s, n in ((x, look["size"][0], look["width"]), (y, look["size"][1], look["height"])))
            return tuple(data[4 * (row * look["width"] + column):][:4])
        self.assertEqual((at(-14, -14)[3], at(-12, 0), at(0, 0)), (0, self.BLUE, (0, 255, 0, 255)))
        self.assertAlmostEqual(look["size"][0], 32, delta=0.1)
        self.assertLess(look["thin"], 0.01)
        # With what is under, which goes around.
        look = engine("picture.look", kind="colors", size=80, inks=self.INKS, base=1, margin=3, baseShape="plate", under={"color": "#FFEEDD", "slot": 1}, to=to, **pixels)
        self.assertEqual((at(-14, -14), at(-17.5, 0), at(-12, 0)), ((255, 238, 221, 255), (255, 238, 221, 255), self.BLUE))
        self.assertAlmostEqual(look["size"][0], 38, delta=0.1)
        look = engine("picture.look", kind="relief", size=80, low=1, high=2, frame=4, inks=[{"color": "#102030"}], to=to, **pixels)
        self.assertEqual([round(v, 1) for v in look["size"]], [88, 48, 2])
        self.assertEqual(at(-42, 0), (16, 32, 48, 255))
        # As small as a coin, nothing of it can be drawn.
        def lines(x, y):
            return self.BLUE if x // 3 % 4 == 0 else self.WHITE
        self.assertGreater(engine("picture.look", kind="colors", size=30, inks=self.INKS, to=to, **self.pixels(400, 100, lines))["thin"], 0.9)
        with self.assertRaisesRegex(EngineError, "picture-empty"):
            engine("picture.look", kind="colors", size=30, inks=[dict(i, slot=0) for i in self.INKS], to=to, **pixels)

    def test_a_relief_and_a_lithophane(self):
        def half(x, y):
            return (0, 0, 0, 255) if x < 50 else (255, 255, 255, 255)
        pixels = self.pixels(100, 60, half)
        object = engine("picture.add", kind="relief", size=50, low=1, high=3, **pixels)["objects"][0]
        self.has_size(object, (50, 30, 3), delta=0.25)
        path = f"{work}/relief.stl"
        engine("export.stl", path=path)
        with open(path, "rb") as file:
            data = file.read()
        corners = [struct.unpack_from("<3f", data, 84 + 50 * i + 12 + 12 * c) for i in range(struct.unpack_from("<I", data, 80)[0]) for c in range(3)]
        middle = (min(c[0] for c in corners) + max(c[0] for c in corners)) / 2
        # The dark side is thin and the bright one thick.
        self.assertAlmostEqual(max(c[2] for c in corners if c[0] < middle - 2), 1, delta=0.01)
        self.assertAlmostEqual(min(c[2] for c in corners if c[0] > middle + 2 and c[2] > 0.1), 3, delta=0.01)
        engine("clear")
        scene = engine("picture.add", kind="light", size=50, low=0.8, high=3, frame=2, invert=True, stand=True, **pixels)
        self.has_size(scene["objects"][0], (54, 3, 34), delta=0.25)
        self.assertEqual({k: v for k, v in scene["objects"][0]["config"].items() if k != "extruder"},
                         {"sparse_infill_density": "100%", "brim_type": "outer_only", "brim_width": "5"})
        self.assertGreater(engine("slice")["filaments"][0]["model"], 1)

    def test_a_drawing_to_engrave(self):
        path = f"{work}/logo.svg"
        engine("picture.svg", size=40, inks=self.INKS, to=path, **self.pixels(400, 200, self.logo))
        engine("shape.add", shape="cube", size=40)
        instance = engine("scene")["objects"][0]["instances"][0]["id"]
        scene = engine("emboss", svg=path, name="logo.svg", size=20, depth=1, instance=instance)
        self.assertEqual(len(scene["objects"][0]["volumes"]), 2)

    def test_what_cannot_be_read(self):
        with self.assertRaisesRegex(EngineError, "Invalid value"):
            engine("picture.colors", path=f"{work}/absent", width=10, height=10)
        with self.assertRaisesRegex(EngineError, "Invalid value"):
            engine("picture.colors", path=str(CUBE), width=5000, height=10)
        with self.assertRaisesRegex(EngineError, "out of range"):
            engine("picture.add", kind="relief", size=0, **self.pixels(400, 200, self.logo))


class Draco(unittest.TestCase):
    """The smallest files of meshes, which the desktop reads and writes too."""

    def setUp(self):
        reset()

    def test_there_and_back(self):
        engine("model.add", path=str(TSHAPE))
        before = engine("scene")["objects"][0]
        drc, stl = f"{work}/Pièce.DRC", f"{work}/Pièce.stl"
        for path in (drc, stl):
            engine("export.stl", path=path)
        self.assertEqual(pathlib.Path(drc).read_bytes()[:5], b"DRACO")
        self.assertLess(os.path.getsize(drc), os.path.getsize(stl) / 2)
        engine("clear")
        after = engine("model.add", path=drc)["scene"]["objects"][0]
        self.assertEqual((after["name"], after["volumes"][0]["triangles"], after["volumes"][0]["openEdges"]), ("Pièce", before["volumes"][0]["triangles"], 0))
        for a, b in zip(before["instances"][0]["max"], after["instances"][0]["max"]):
            self.assertAlmostEqual(a, b, delta=0.001)

    def test_broken(self):
        path = f"{work}/broken.drc"
        for data in (b"", b"DRACO", b"not a mesh", b"DRACO\2\2\1\1\0\0" + bytes(range(64))):
            pathlib.Path(path).write_bytes(data)
            with self.assertRaises(EngineError):
                engine("model.add", path=path)
        self.assertEqual(engine("scene")["objects"], [])


class Assembly(unittest.TestCase):
    """The pieces together again, whatever was done to print them."""

    def setUp(self):
        reset()

    def tearDown(self):
        engine("assembly.show")

    def together(self):
        """The box of each piece when all are put together, and that of all."""
        boxes = [p["min"] + p["max"] for p in engine("assembly.show", apart=1)["pieces"]]
        return boxes, [min(b[i] for b in boxes) for i in range(3)] + [max(b[i] for b in boxes) for i in range(3, 6)]

    def close(self, found, wanted, delta=0.01):
        for a, b in zip(found, wanted, strict=True):
            self.assertAlmostEqual(a, b, delta=delta, msg=f"{found} {wanted}")

    def cube(self, **turned):
        engine("shape.add", shape="cube", size=20)
        instance = engine("scene")["objects"][-1]["instances"][0]["id"]
        engine("scale", instances=[instance], by=[1, 1.5, 2])
        for axis, angle in turned.items():
            engine("rotate", instances=[instance], axis=[int(axis == a) for a in "xyz"], angle=angle)
        instance = engine("scene")["objects"][-1]["instances"][0]
        return instance["id"], instance["min"] + instance["max"]

    def test_as_on_the_plate_until_something_says_otherwise(self):
        instance, box = self.cube()
        self.assertFalse(engine("assembly.show", apart=1)["known"])
        self.close(self.together()[0][0], box)
        # Another plate is beside it.
        engine("assembly.show")
        engine("plate.add")
        self.cube()
        first, second = self.together()[0]
        self.assertGreater(second[0] - first[3], 100)

    def test_a_cut_object(self):
        for turned in ({}, {"x": 30, "z": 40}):
            for more in ({}, {"axis": 1}, {"flipUpper": True, "placeLower": True}, {"connectors": "dowel"}, {"groove": {"width": 6, "depth": 3, "gap": 0}}):
                with self.subTest(turned=turned, more=more):
                    engine("clear")
                    instance, box = self.cube(**turned)
                    more = dict(more)
                    middle = [(box[i] + box[i + 3]) / 2 for i in range(3)]
                    if "connectors" in more:
                        more["connectors"] = {"type": "dowel", "style": "prism", "shape": "circle", "size": 4, "depth": 6, "points": [middle]}
                    axis = more.pop("axis", 2)
                    scene = engine("cut", instance=instance, axis=axis, at=middle[axis], **more)
                    for object in scene["objects"]: # wherever they are printed
                        engine("move", instances=[object["instances"][0]["id"]], delta=[50 * len(object["name"]) % 70, 30, 0])
                    boxes, all = self.together()
                    self.assertTrue(engine("assembly.show", apart=1)["known"])
                    self.close(all, box, 0.05)
                    if "groove" not in more:
                        self.assertAlmostEqual(min(b[axis + 3] for b in boxes[:2]), middle[axis], delta=0.05)
                    if "connectors" in more:
                        self.close(boxes[2], [middle[0] - 2, middle[1] - 2, middle[2] - 6, middle[0] + 2, middle[1] + 2, middle[2] + 6], 0.3)

    def test_a_split_object_and_a_project(self):
        path = f"{work}/two.stl"
        write_stl(path, box_triangles(0, 0, 0, 10, 10, 10) + box_triangles(20, 0, 5, 30, 10, 15))
        engine("model.add", path=path)
        instance = engine("scene")["objects"][0]["instances"][0]["id"]
        engine("rotate", instances=[instance], axis=[0, 0, 1], angle=30)
        engine("rotate", instances=[instance], axis=[0, 1, 0], angle=90)
        before = engine("scene")["objects"][0]
        whole = before["instances"][0]["min"] + before["instances"][0]["max"]
        scene = engine("split.objects", object=before["id"])
        self.assertEqual(len(scene["objects"]), 2)
        engine("arrange")
        boxes, all = self.together()
        self.close(all, whole, 0.02)
        # Said in the project, as the desktop does.
        project = f"{work}/assembled.3mf"
        engine("project.save", path=project)
        with zipfile.ZipFile(project) as file:
            self.assertEqual(file.read("Metadata/model_settings.config").decode().count("<assemble_item "), 2)
        engine("clear")
        engine("project.open", path=project)
        self.close(sorted(self.together()[0])[0], sorted(boxes)[0], 0.02)

    def test_moved_together_and_apart(self):
        instance, box = self.cube()
        engine("plate.add")
        other, second = self.cube()
        engine("assembly.show", apart=1)
        undo = engine("scene")["undo"]
        engine("assembly.move", instances=[instance], delta=[1, 2, 3])
        engine("assembly.rotate", instances=[other], axis=[0, 0, 1], angle=90)
        boxes, _ = self.together()
        self.close(boxes[0], [v + d for v, d in zip(box, (1, 2, 3, 1, 2, 3))])
        self.assertAlmostEqual(boxes[1][3] - boxes[1][0], 30, delta=0.01)
        # What is printed does not move, and what was done can be undone.
        now = engine("scene")["objects"][0]["instances"][0]
        self.close(now["min"] + now["max"], second)
        engine("undo")
        engine("undo")
        self.close(self.together()[0][0], box)
        self.assertEqual(engine("scene")["undo"], undo)
        with self.assertRaises(EngineError):
            engine("assembly.move", instances=[999999], delta=[1, 0, 0])

    def test_arrows_up_and_rests_against_another_piece(self):
        engine("shape.add", shape="cube", size=20)
        engine("shape.add", shape="cube", size=20)
        first, second = (o["instances"][0] for o in engine("scene")["objects"])
        engine("view.margins")
        self.addCleanup(lambda: (engine.hold(3), engine.handles("")))
        engine("assembly.show", apart=1, selected=[second["id"]])
        engine.handles("move")
        engine("view.frame", selection=True)
        engine("view.look", direction="front")
        engine.picture()
        time.sleep(0.4)
        engine.picture()
        middle = [(a + b) / 2 for a, b in zip(second["min"], second["max"])]
        x, y = engine.project(*middle)
        grips = {engine.grip(x, y - d) for d in range(0, 700, 4)}
        self.assertIn(6, grips)
        start = next(d for d in range(0, 700, 4) if engine.grip(x, y - d) == 6)
        self.assertIsNotNone(engine.hold(0, x, y - start))
        # Up until it stands on the other one: 20 mm, where it rests.
        _, top = engine.project(middle[0], middle[1], middle[2] + 19.6)
        held = engine.hold(1, x, y - start + (top - y))
        self.assertAlmostEqual(held["value"], 20, delta=0.01)
        self.assertTrue(held["rests"])
        engine.hold(3)
        # On the plate, nothing goes up.
        engine("assembly.show")
        engine("view.select", instances=[second["id"]])
        engine.picture()
        self.assertNotIn(6, {engine.grip(x, y - d) for d in range(0, 700, 4)})

    def test_a_face_against_another(self):
        engine("shape.add", shape="cube", size=20)
        engine("shape.add", shape="cylinder", size=20)
        first, second = (o["instances"][0] for o in engine("scene")["objects"])
        engine("rotate", instances=[second["id"]], axis=[1, 0, 0], angle=90)
        second = engine("scene")["objects"][1]["instances"][0]
        engine("slice")
        self.assertTrue(engine("scene")["plates"][0]["result"]["fresh"])
        engine("view.margins")
        self.assertIsNone(engine("assembly.face", x=1, y=1)) # not while the plate is shown
        engine("assembly.show", apart=1.5)
        engine("view.look", direction="iso")
        engine("view.frame")
        engine.picture()
        time.sleep(0.4)
        engine.picture()

        def on(instance, normal):
            """A pixel where one sees the face of a piece that looks this way."""
            for y in range(100, 1100, 12):
                for x in range(20, 880, 12):
                    hit = engine.pick(x, y)
                    if hit and hit["instance"] == instance and all(abs(a - b) < 1e-3 for a, b in zip(hit["normal"], normal)):
                        return {"x": x, "y": y}
            self.fail(f"{instance} {normal}")

        self.assertIsNone(engine("assembly.face", x=1, y=1))
        end, top = on(second["id"], (0, -1, 0)), on(first["id"], (0, 0, 1))
        self.assertEqual(engine("assembly.face", **end), second["id"])
        picture("assembly-face")
        # Not against itself.
        with self.assertRaises(EngineError):
            engine("assembly.join", **end)
        engine("assembly.join", **top)
        boxes, _ = self.together()
        cube = first["min"] + first["max"]
        self.close(boxes[0], cube)
        # The cylinder stands in the middle of the top of the cube.
        self.close(boxes[1], cube[:2] + [cube[5]] + cube[3:5] + [cube[5] + 20], 0.1)
        self.assertTrue(engine("scene")["plates"][0]["result"]["fresh"]) # nothing to slice again
        engine("undo")
        self.close(self.together()[0][1], second["min"] + second["max"])

    def test_seen_without_the_plate(self):
        instance, _ = self.cube()
        scene = engine("cut", instance=instance, axis=2, at=20)
        engine("assembly.show", apart=1)
        engine("view.frame")
        close = picture("assembly-together")
        engine("assembly.show", apart=2, selected=[scene["objects"][0]["instances"][0]["id"]])
        engine("view.frame")
        apart = picture("assembly-apart")
        self.assertNotEqual(close, apart)
        engine("assembly.show", apart=2, hidden=[scene["objects"][0]["instances"][0]["id"]])
        self.assertNotEqual(picture("assembly-one"), apart)
        engine("assembly.show")
        engine("view.frame")
        picture("assembly-plate")


class Step(unittest.TestCase):
    """The drawings of the CAD software, here a plate of 30 × 20 × 4 mm with a peg of 5 mm around and 16 mm high."""

    def setUp(self):
        reset()

    def test_step(self):
        for extension in ("step", "STP"):
            with self.subTest(extension):
                path = f"{work}/Boîte.{extension}"
                shutil.copy(FIXTURES / "peg.step", path)
                result = engine("model.add", path=path)
                item = result["scene"]["objects"][-1]
                self.assertEqual(item["name"], "Boîte")
                if extension == "step": # alone, so in the middle
                    for low, high, middle in zip(item["instances"][0]["min"], item["instances"][0]["max"], (128, 128, 10)):
                        self.assertAlmostEqual((low + high) / 2, middle, delta=0.05)
                else: # beside the first
                    a, b = (o["instances"][0] for o in result["scene"]["objects"])
                    self.assertTrue(any(a["max"][i] < b["min"][i] or b["max"][i] < a["min"][i] for i in (0, 1)))
                self.assertEqual([part["openEdges"] for part in item["volumes"]], [0, 0])
                box = item["instances"][0]
                for low, high, wanted in zip(box["min"], box["max"], (30, 20, 20)):
                    self.assertAlmostEqual(high - low, wanted, delta=0.02)
                self.assertGreater(sum(part["triangles"] for part in item["volumes"]), 60)
        self.assertEqual([part["name"] for part in item["volumes"]], ["Plate", "Peg"])

    def test_broken(self):
        path = f"{work}/broken.step"
        for text in ("", "not a drawing", (FIXTURES / "peg.step").read_text()[:900]):
            pathlib.Path(path).write_text(text)
            with self.assertRaises(EngineError):
                engine("model.add", path=path)
        self.assertEqual(engine("scene")["objects"], [])


class Layers(unittest.TestCase):
    """What the user asks for at a layer: a pause, another filament, some G-code."""

    def setUp(self):
        reset()

    def gcode(self):
        path = f"{work}/layers.gcode"
        engine("gcode.save", path=path)
        return pathlib.Path(path).read_text()

    def test_pause(self):
        engine("model.add", path=str(CUBE))
        engine("slice")
        self.assertNotIn("PAUSE_PRINT", self.gcode())
        scene = engine("layer.code", z=10.0, type="pause")
        self.assertEqual([(c["z"], c["type"]) for c in scene["layerCodes"]], [(10.0, "pause")])
        engine("slice")
        before, _, after = self.gcode().partition(";PAUSE_PRINT")
        self.assertTrue(after)
        self.assertRegex(after, r"^\s*\n(;.*\n)*M600")
        self.assertEqual(float(re.findall(r"^;Z:([\d.]+)", before, flags=re.M)[-1]), 10.0)
        self.assertEqual(engine("undo")["layerCodes"], [])
        self.assertEqual(len(engine("redo")["layerCodes"]), 1)
        path = f"{work}/pause.3mf"
        engine("project.save", path=path)
        reset()
        self.assertEqual(engine("scene")["layerCodes"], [])
        self.assertEqual([(c["z"], c["type"]) for c in engine("project.open", path=path)["scene"]["layerCodes"]], [(10.0, "pause")])
        self.assertEqual(engine("layer.code", z=10.0, type=None)["layerCodes"], [])

    def test_another_filament(self):
        slots = [{"preset": "Elegoo PLA @EC2", "color": "#E53935"}, {"preset": "Elegoo PLA @EC2", "color": "#FFFFFF"}]
        engine("filaments.set", slots=slots)
        engine("model.add", path=str(CUBE))
        self.assertEqual(len(engine("slice")["filaments"]), 1)
        with self.assertRaises(EngineError):
            engine("layer.code", z=20.0, type="filament", filament=3)
        scene = engine("layer.code", z=20.0, type="filament", filament=2)
        self.assertEqual(scene["usedFilaments"], [1])
        self.assertTrue(scene["tower"], "two filaments need a prime tower")
        result = engine("slice")
        self.assertEqual(len(result["filaments"]), 2)
        self.assertEqual(result["filamentChanges"], 1)
        shares = sorted(f["grams"] for f in result["filaments"])
        self.assertGreater(shares[0], 0.2 * shares[1])
        first, second = (next(f for f in result["filaments"] if f["slot"] == slot) for slot in (0, 1))
        self.assertGreater(first["course"][60] / first["grams"], 0.9)  # the second one takes over at 20 mm of 30
        self.assertLess(second["course"][60] / second["grams"], 0.4)  # only the tower

    def test_custom_code(self):
        engine("model.add", path=str(CUBE))
        engine("layer.code", z=5.0, type="code", text="M117 Bonjour")
        engine("slice")
        self.assertEqual(self.gcode().count("\nM117 Bonjour"), 1)

    def test_a_missing_support_can_be_added(self):
        engine("model.add", path=str(TSHAPE))
        warnings = engine("slice")["warnings"]
        self.assertIn("supports", [w.get("remedy") for w in warnings], warnings)
        engine("config.set", type="print", values={"enable_support": True})
        self.assertNotIn("supports", [w.get("remedy") for w in engine("slice")["warnings"]])


def normalized(gcode):
    """G-code without what legitimately differs: dates, identifiers and thumbnails."""
    text = re.sub(r"; THUMBNAIL_BLOCK_START.*?; THUMBNAIL_BLOCK_END\n", "", gcode, flags=re.S)
    text = re.sub(r"; thumbnail\w* begin.*?; thumbnail\w* end\n", "", text, flags=re.S)
    return [line for line in text.splitlines() if not re.match(r"; (generated by|model printing time|total estimated)", line)]


class Gcode(unittest.TestCase):
    """Files made here, by the desktop, or by other slicers, that are opened to be looked at and sent."""
    SIDE, LAYERS = 20, 5

    def setUp(self):
        reset()

    def tearDown(self):
        reset()

    @classmethod
    def tower(cls, name, head, layer, foot=(), wall=(), inside=(), absolute=False, at=100, step=0.2, tool=None, end="\n", number=False):
        """A square tower with a wall and an infill, and the comments of a slicer. layer: those that start one, from 0."""
        lines, pushed = [*head, "G28", "G90", "M82" if absolute else "M83", "G92 E0", "M104 S210"], 0.0

        def go(x, y, push=0.0, z=None):
            nonlocal pushed
            pushed = pushed + push if absolute else push
            lines.append(("G1" if push else "G0") + f" X{x:.3f} Y{y:.3f}" + (f" Z{z:.3f}" if z else "") + (f" E{pushed:.5f} F1800" if push else " F9000"))

        for i in range(cls.LAYERS):
            z = step * (i + 1)
            lines += layer(i, z)
            if tool:
                lines += tool(i)
            go(at, 100, z=z)
            lines += wall
            for x, y in ((1, 0), (1, 1), (0, 1), (0, 0)):
                go(at + x * cls.SIDE, 100 + y * cls.SIDE, cls.SIDE * 0.034)
            lines += inside
            for i in range(1, 10):
                go(at + (1 if i % 2 else cls.SIDE - 1), 100 + 2 * i)
                go(at + (cls.SIDE - 1 if i % 2 else 1), 100 + 2 * i, (cls.SIDE - 2) * 0.034)
        lines += ["M104 S0", *foot]
        if number:
            lines = [line if line.startswith(";") or not line else f"N{i} {line}*{i % 128}" for i, line in enumerate(lines)]
        path = f"{work}/{name}"
        pathlib.Path(path).write_bytes((end.join(lines) + end).encode())
        return path

    SETTINGS = {"filament_diameter": "1.75", "filament_density": "1.24", "nozzle_diameter": "0.4", "layer_height": "0.2", "filament_type": "PLA"}

    @classmethod
    def told(cls, **more):
        return [f"; {key} = {value}" for key, value in {**cls.SETTINGS, **more}.items()]

    @classmethod
    def cura(cls, name="cura.gcode", **more):
        return cls.tower(name, [";FLAVOR:Marlin", ";TIME:245", ";Filament used: 0.5m", ";Layer height: 0.2", ";Generated with Cura_SteamEngine 5.9.0", ";LAYER_COUNT:5"],
                         lambda i, z: [f";LAYER:{i}", ";MESH:tower.stl"], wall=[";TYPE:WALL-OUTER"], inside=[";TYPE:FILL"], absolute=True, **more)

    @classmethod
    def prusa(cls, name="prusa.gcode", **more):
        return cls.tower(name, ["; generated by PrusaSlicer 2.9.0+win64 on 2025-03-01 at 10:00:00 UTC", "", "; external perimeters extrusion width = 0.45mm", ";TYPE:Custom"],
                         lambda i, z: [";LAYER_CHANGE", f";Z:{z:.1f}", ";HEIGHT:0.2"], wall=[";TYPE:External perimeter", ";WIDTH:0.45"], inside=[";TYPE:Internal infill", ";WIDTH:0.45"],
                         foot=["; filament used [g] = 1.2", "; prusaslicer_config = begin",
                               *cls.told(printer_model="MK4", filament_colour="#FF8000", extruder_colour='""', filament_settings_id='"Prusament PLA"', gcode_flavor="marlin2"),
                               "; prusaslicer_config = end"], **more)

    @classmethod
    def bambu(cls, name="bambu.gcode", **more):
        return cls.tower(name, ["; HEADER_BLOCK_START", "; BambuStudio 02.00.01.50", "; total layer number: 5", "; HEADER_BLOCK_END", "", "; CONFIG_BLOCK_START",
                                *cls.told(printer_model="Bambu Lab X1 Carbon", curr_bed_type="Textured PEI Plate", filament_type="PLA;PETG", filament_diameter="1.75,1.75",
                                          filament_colour="#00AE42;#101010", filament_settings_id='"Bambu PLA Basic @BBL X1C";"Bambu PETG HF @BBL X1C"'),
                                "; CONFIG_BLOCK_END", "; EXECUTABLE_BLOCK_START", "; FEATURE: Custom", "T1000"],
                         lambda i, z: ["; CHANGE_LAYER", f"; Z_HEIGHT: {z:.1f}", "; LAYER_HEIGHT: 0.2"], wall=["; FEATURE: Outer wall", "; LINE_WIDTH: 0.45"],
                         inside=["; FEATURE: Sparse infill", "; LINE_WIDTH: 0.45"], tool=lambda i: [f"T{i % 2}"], **more)

    @classmethod
    def simplify(cls, name="s3d.gcode", **more):
        return cls.tower(name, ["; G-Code generated by Simplify3D(R) Version 4.1.2", "; layerHeight,0.2"], lambda i, z: [f"; layer {i + 1}, Z = {z:.3f}"],
                         wall=["; feature outer perimeter", "; tool H0.200 W0.480"], inside=["; feature infill"], foot=["; layer end"], **more)

    @classmethod
    def idea(cls, name="idea.gcode", **more):
        return cls.tower(name, [";Sliced by ideaMaker 4.3.1.6800, 2022-10-10 10:10:10 UTC+0200"], lambda i, z: [f";LAYER:{i}", f";Z:{z:.3f}", ";HEIGHT:0.200"],
                         wall=[";TYPE:WALL-OUTER", ";WIDTH:0.400"], inside=[";TYPE:FILL"], **more)

    def open(self, path, **more):
        scene = engine("gcode.open", path=path, name=os.path.basename(path), **more)
        self.assertEqual(self.files(scene)[scene["plate"]], os.path.basename(path))
        return scene, engine("result")

    def files(self, scene=None):
        return [p["file"] and p["file"]["name"] for p in (scene or engine("scene"))["plates"]]

    def looked_at(self):
        """Everything the preview tells, whatever it was made from."""
        self.assertTrue(engine("preview.show", on=True))
        info = engine("preview.info")
        scales = {mode["name"]: [round(v["value"], 2) for v in engine("preview.mode", type=mode["id"])] for mode in info["modes"]}
        engine("preview.mode", type=info["modes"][0]["id"])
        return info, scales

    def assertSameLayers(self, one, other):
        (one, one_scales), (other, other_scales) = one, other
        self.assertEqual([r["name"] for r in one["roles"]], [r["name"] for r in other["roles"]])
        for a, b in zip(one["roles"], other["roles"]):
            self.assertAlmostEqual(a["grams"], b["grams"], delta=0.005 + a["grams"] * 0.005, msg=a["name"])
        self.assertEqual(one["layers"], other["layers"])
        self.assertEqual(one["options"], other["options"])
        for a, b in zip(one["layerTimes"] + [r["time"] for r in one["roles"]] + [one["time"]], other["layerTimes"] + [r["time"] for r in other["roles"]] + [other["time"]]):
            self.assertAlmostEqual(a, b, delta=0.02 + abs(a) * 0.01)
        for name, values in one_scales.items():
            self.assertEqual(len(values), len(other_scales[name]), name)
            for a, b in zip(values, other_scales[name]):
                self.assertAlmostEqual(a, b, delta=0.011 + abs(a) * 0.01, msg=name)

    def test_opened_as_it_was_made(self):
        for printer in ("Elegoo Centauri 2 0.4 nozzle", "Elegoo Neptune 4 0.4 nozzle"):
            with self.subTest(printer):
                reset()
                engine("printer.select", preset=printer)
                engine("filaments.set", slots=[{"preset": engine("presets")["filaments"][0]["preset"], "color": "#1E88E5"}])
                engine("shape.add", shape="torus", size=30)
                made, seen, path = engine("slice"), self.looked_at(), f"{work}/ring.gcode"
                engine("gcode.save", path=path)
                engine("filaments.set", slots=[{"preset": engine("presets")["filaments"][0]["preset"], "color": "#FFFFFF"}])
                engine("clear")
                scene, result = self.open(path)
                self.assertEqual(([p["objects"] for p in scene["plates"]], scene["objects"], scene["undo"]), ([0], [], "G-code"))
                self.assertTrue(scene["plates"][0]["result"]["fresh"])
                for key in ("time", "prepareTime", "grams", "meters", "cost"):
                    self.assertAlmostEqual(result[key], made[key], delta=0.01 + made[key] * 0.005, msg=key)
                for key in ("layers", "filamentChanges", "bytes"):
                    self.assertEqual(result[key], made[key], key)
                self.assertEqual((result["name"], result["warnings"]), ("ring.gcode", made["warnings"]))
                told = result["file"]
                self.assertRegex(told["producer"], r"^ElegooSlicer 1\.5\.3\.5$")
                self.assertEqual((told["printer"], told["nozzle"], told["layerHeight"]), (printer.removesuffix(" 0.4 nozzle"), 0.4, 0.2))
                self.assertEqual((told["filaments"][0]["color"], told["filaments"][0]["type"]), ("#1E88E5", "PLA"))
                self.assertSameLayers(self.looked_at(), seen)
                engine("gcode.save", path=f"{work}/again.gcode")
                self.assertEqual(pathlib.Path(f"{work}/again.gcode").read_bytes(), pathlib.Path(path).read_bytes())
                last = engine("preview.gcode", line=1, count=1)["total"]
                self.assertEqual(last, pathlib.Path(path).read_bytes().count(b"\n"))
                # Slicing has nothing to do, and going back removes it.
                self.assertEqual(engine("slice"), result)
                self.assertEqual(self.files(engine("undo")), [None])
                self.assertIsNone(engine("result"))
                self.assertEqual(self.files(engine("redo")), ["ring.gcode"])
                self.assertSameLayers(self.looked_at(), seen)

    def test_layers_are_found_again(self):
        """Only one plate has its layers in memory: those of another one are read again from its file."""
        engine("shape.add", shape="torus", size=30)
        engine("slice")
        first = self.looked_at()
        engine("plate.add")
        engine("shape.add", shape="cube", size=20)
        engine("slice")
        second = self.looked_at()
        engine("plate.select", plate=0)
        self.assertSameLayers(self.looked_at(), first)
        # A slicing that is given up takes nothing from the other plates.
        engine("config.set", type="print", values={"layer_height": 0.08})
        engine("plate.select", plate=1)
        self.looked_at()
        engine("plate.select", plate=0)
        engine("scale", by=[4, 4, 4])
        errors = []

        def run():
            try:
                engine("slice")
            except EngineError as error:
                errors.append(str(error))

        thread = threading.Thread(target=run)
        thread.start()
        while engine.progress()[0] < 5 and thread.is_alive():
            time.sleep(0.02)
        engine.cancel()
        thread.join(30)
        self.assertEqual(errors, ["canceled"])
        engine("plate.select", plate=1)
        self.assertSameLayers(self.looked_at(), second)

    def test_other_slicers(self):
        expected = {"Outer wall", "Sparse infill"}
        length = self.LAYERS * (4 * self.SIDE + 9 * (self.SIDE - 2)) * 0.034 / 1000
        for path, producer, printer, colors in (
            (self.cura(), "Cura 5.9.0", "", None),
            (self.prusa(), "PrusaSlicer 2.9.0+win64", "MK4", ["#FF8000"]),
            (self.bambu(), "Bambu Studio 02.00.01.50", "Bambu Lab X1 Carbon", ["#00AE42", "#101010"]),
            (self.simplify(), "Simplify3D(R) 4.1.2", "", None),
            (self.idea(), "ideaMaker 4.3.1.6800", "", None),
        ):
            with self.subTest(producer):
                engine("clear")
                scene, result = self.open(path)
                told = result["file"]
                self.assertEqual((told["producer"], told["printer"]), (producer, printer))
                if colors:
                    self.assertEqual([f["color"] for f in told["filaments"]], colors)
                self.assertAlmostEqual(result["meters"], length, delta=length * 0.01)
                self.assertAlmostEqual(result["grams"], length * 1000 * math.pi * 0.875 ** 2 * 1.24 / 1000, delta=0.003)
                self.assertGreater(result["time"], 10)
                info, scales = self.looked_at()
                self.assertEqual({r["name"] for r in info["roles"]} - {"Custom", "Undefined"}, expected)
                heights = [z for z in info["layers"] if z > 0]
                self.assertEqual([round(z, 2) for z in heights], [0.2, 0.4, 0.6, 0.8, 1.0])
                self.assertEqual({round(z, 1) for z in scales["Layer Height"]}, {0.2})
                self.assertTrue(all(0.3 < width < 0.6 for width in scales["Line Width"]), scales["Line Width"])
                self.assertEqual(result["warnings"], [])
                if OUTPUT:
                    engine("view.frame")
                    engine.picture()
                    time.sleep(0.35)
                    picture(f"gcode-{producer.split()[0]}")
        self.assertEqual(self.open(self.bambu())[1]["filamentChanges"], 4)

    def test_two_filaments(self):
        engine("filaments.set", slots=[{"preset": "Elegoo PLA @EC2", "color": "#E53935"}, {"preset": "Elegoo PLA Matte @EC2", "color": "#43A047"}])
        engine("shape.add", shape="cube", size=15)
        second = engine("shape.add", shape="cylinder", size=15)["objects"][-1]
        engine("extruder", objects=[second["id"]], extruder=2)
        made = engine("slice")
        engine("gcode.save", path=f"{work}/two.gcode")
        engine("clear")
        engine("filaments.set", slots=[{"preset": "Elegoo PETG @EC2", "color": "#FFFFFF"}])
        _, result = self.open(f"{work}/two.gcode")
        self.assertEqual((result["filamentChanges"], len(result["filaments"])), (made["filamentChanges"], 2))
        for mine, theirs in zip(result["filaments"], made["filaments"]):
            for key in ("slot", "grams", "model", "support", "tower", "flushed"):
                self.assertAlmostEqual(mine[key], theirs[key], delta=0.02 + theirs[key] * 0.01, msg=key)
        self.assertEqual([(f["color"], f["name"], f["type"]) for f in result["file"]["filaments"]],
                         [("#E53935", "Elegoo PLA @EC2", "PLA"), ("#43A047", "Elegoo PLA Matte @EC2", "PLA")])
        self.assertEqual(engine("preview.info")["colors"], ["#E53935", "#43A047"])
        self.assertEqual(len(engine("presets")["filaments"]), 1)  # the project keeps its own
        # Its picture shows them, seen like the objects of the other plates.
        folder = f"{OUTPUT or work}/gcode-plates"
        name = engine("plates.pictures", folder=folder)[0]
        self.assertTrue(name)
        self.assertGreater(len(pathlib.Path(name).read_bytes()), 5000)

    def test_more_filaments_than_it_tells(self):
        path = self.cura("tools.gcode", tool=lambda i: [f"T{i}"] if i < 4 else ["T255", "T1000"])
        _, result = self.open(path)
        self.assertEqual([f["slot"] for f in result["filaments"]], [0, 1, 2, 3])
        self.assertEqual(len(result["file"]["filaments"]), 4)
        self.assertEqual(len(engine("preview.info")["colors"]), 4)

    def test_written_in_other_ways(self):
        """Windows, old Mac, numbered to be sent by cable, without any comment: the same print."""
        usual = self.open(self.cura())[1]
        for name, path in {
            "windows": self.cura("windows.gcode", end="\r\n"),
            "numbered": self.cura("numbered.gcode", number=True),
        }.items():
            with self.subTest(name):
                engine("clear")
                result = self.open(path)[1]
                for key in ("time", "grams", "layers"):
                    self.assertAlmostEqual(result[key], usual[key], delta=0.01, msg=key)
                count = pathlib.Path(path).read_bytes().count(b"\n")
                lines = engine("preview.gcode", line=count, count=5)
                self.assertEqual((lines["total"], len(lines["lines"])), (count, 1))
        # Its layers are the heights where it prints. The last line has no end, and one has bytes that are no text.
        text = [line for line in pathlib.Path(self.cura()).read_text().splitlines() if not line.startswith(";")]
        text.insert(12, "M117 \0 \r nothing")
        pathlib.Path(f"{work}/bare.gcode").write_text("\n".join(text), newline="")
        engine("clear")
        result = self.open(f"{work}/bare.gcode")[1]
        self.assertAlmostEqual(result["grams"], usual["grams"], delta=0.01)
        info, _ = self.looked_at()
        self.assertEqual([round(z, 2) for z in info["layers"] if z > 0], [0.2, 0.4, 0.6, 0.8, 1.0])
        move = engine("preview.move")
        self.assertRegex(engine("preview.gcode", line=move["line"], count=1)["lines"][0], r"^G[01] X")
        self.assertEqual(engine("preview.gcode", line=1, count=1)["total"], len(text))

    def test_beyond_the_plate(self):
        warned = lambda: [w["level"] for w in engine("result")["warnings"] if "boundaries" in w["text"]]
        self.open(self.prusa("far.gcode", at=250))
        self.assertEqual(warned(), [2])
        engine("clear")
        self.open(self.prusa("edge.gcode", at=230))
        self.assertEqual(warned(), [])
        engine("printer.select", preset="Elegoo Neptune 4 0.4 nozzle")  # a smaller one
        self.assertEqual(warned(), [2])

    def test_among_other_plates(self):
        scene = engine("shape.add", shape="cube", size=20)
        cube = scene["objects"][0]
        scene, _ = self.open(self.cura())
        self.assertEqual(([p["objects"] for p in scene["plates"]], self.files(scene), scene["plate"]), ([1, 0], [None, "cura.gcode"], 1))
        # What is new goes elsewhere.
        scene = engine("shape.add", shape="cone", size=20)
        self.assertEqual(([p["objects"] for p in scene["plates"]], scene["plate"], scene["note"]), ([1, 0, 1], 2, "other-plate"))
        cone = scene["objects"][0]
        engine("plate.select", plate=1)
        added = engine("model.add", path=str(CUBE))
        scene = added["scene"]
        self.assertEqual(([p["objects"] for p in scene["plates"]], scene["plate"], added["notes"]), ([1, 0, 1, 1], 3, ["other-plate"]))
        engine("undo")
        engine("plate.select", plate=1)
        scene = engine("emboss", text="Ici", size=10, depth=2, font="")
        self.assertEqual(([p["objects"] for p in scene["plates"]], scene["plate"]), ([1, 0, 1, 1], 3))
        engine("undo")
        engine("plate.select", plate=1)
        scene = engine("calibration.start", kind="temperature", start=230, end=200, slot=0, name="Température")
        self.assertEqual((self.files(scene)[1], scene["plate"]), ("cura.gcode", 3))
        engine("undo")
        scene = engine("plate.select", plate=1)
        for refused in (lambda: engine("plate.config", plate=1, key="print_sequence", value="by object"), lambda: engine("layer.code", z=0.4, type="pause")):
            with self.assertRaisesRegex(EngineError, "^gcode-plate$"):
                refused()
        engine("plate.select", plate=2)
        with self.assertRaisesRegex(EngineError, "^gcode-plate$"):
            engine("plate.move", instances=[cone["instances"][0]["id"]], plate=1)
        self.assertEqual([p["objects"] for p in engine("scene")["plates"]], [1, 0, 1])
        scene = engine("plates.arrange")
        self.assertEqual(([p["objects"] for p in scene["plates"]], self.files(scene)), ([2, 0], [None, "cura.gcode"]))
        engine("undo")
        # A copy, and another place in the list.
        engine("plate.select", plate=1)
        scene = engine("plate.duplicate", plate=1)
        self.assertEqual(self.files(scene), [None, "cura.gcode", "cura.gcode", None])
        engine("plate.delete", plate=1)
        scene = engine("plate.order", plate=1, to=0)
        self.assertEqual(self.files(scene), ["cura.gcode", None, None])
        # At a given place, as when the app starts again.
        scene, _ = self.open(self.prusa(), at=2)
        self.assertEqual((self.files(scene), scene["plate"]), (["cura.gcode", None, "prusa.gcode", None], 2))
        # A project has the others.
        engine("project.save", path=f"{work}/mixed.3mf")
        scene = engine("project.open", path=f"{work}/mixed.3mf")["scene"]
        self.assertEqual(([p["objects"] for p in scene["plates"]], self.files(scene)), ([1, 1], [None, None]))
        engine("clear")
        self.open(self.cura())
        with self.assertRaisesRegex(EngineError, "^only-gcode$"):
            engine("project.save", path=f"{work}/none.3mf")

    def test_archive(self):
        """As the desktop exports its sliced plates: .gcode.3mf"""
        path = f"{work}/plates.gcode.3mf"
        settings = '''<?xml version="1.0" encoding="UTF-8"?>
            <config>
              <plate><metadata key="plater_id" value="1"/><metadata key="plater_name" value=""/><metadata key="gcode_file" value="Metadata/plate_1.gcode"/>
                <metadata key="thumbnail_file" value="Metadata/plate_1.png"/></plate>
              <plate><metadata key="plater_id" value="2"/><metadata key="plater_name" value="Roues"/><metadata key="gcode_file" value="/Metadata/plate_2.gcode"/></plate>
              <plate><metadata key="plater_id" value="3"/><metadata key="plater_name" value=""/><metadata key="gcode_file" value=""/></plate>
            </config>'''
        with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("[Content_Types].xml", "<Types/>")
            archive.writestr("Metadata/plate_1.png", b"picture")
            archive.write(self.prusa(), "Metadata/plate_1.gcode")
            archive.writestr("Metadata/plate_1.gcode.md5", "0")
            archive.write(self.cura(), "Metadata/plate_2.gcode")
            archive.writestr("Metadata/model_settings.config", settings)
        plates = engine("file.plates", path=path, folder=work)
        self.assertEqual([(p["index"], p["name"], p["objects"], "picture" in p) for p in plates], [(0, "", 0, True), (1, "Roues", 0, False)])
        files = engine("zip.extract", path=path, folder=f"{work}/out", files=[p["gcode"] for p in plates])
        self.assertEqual([f["name"] for f in files], ["plate_1.gcode", "plate_2.gcode"])
        self.assertEqual([self.open(f["path"])[1]["file"]["producer"].split()[0] for f in files], ["PrusaSlicer", "Cura"])
        self.assertEqual(len(engine("scene")["plates"]), 2)

    def test_the_app_gives_its_file(self):
        """It is used where it is. Gone with the last way back to its plate."""
        beside = lambda name: sorted(f.name for f in pathlib.Path(work).glob(f"{name}.*"))
        path = shutil.copy(self.cura(), f"{work}/given.gcode")
        before = engine("scene")["undo"]
        scene, result = self.open(path, own=True, restore=True)
        self.assertEqual(scene["undo"], before)
        self.assertEqual(scene["plates"][0]["file"]["path"], path)
        seen, there = self.looked_at(), ["given.gcode", "given.gcode.json", "given.gcode.png"]
        self.assertEqual(beside("given"), there)
        self.assertEqual(engine("plates.pictures", folder=f"{work}/pictures"), [f"{path}.png"])
        self.assertTrue(engine("view.snapshot", path=f"{work}/snapshot.png", width=320, height=240))
        self.assertEqual(struct.unpack(">II", pathlib.Path(f"{work}/snapshot.png").read_bytes()[16:24]), (320, 240))
        engine("plate.delete", plate=0)
        engine("undo")
        self.assertEqual(engine("result"), result)
        # A copy of its plate, as the app opens it at the next start: the file is read once.
        scene, _ = self.open(path, own=True, at=1)
        self.assertEqual(self.files(scene), ["given.gcode"] * 2)
        engine("plate.delete", plate=1)
        self.assertEqual(beside("given"), there)
        self.assertSameLayers(self.looked_at(), seen)
        engine("clear")
        for i in range(31):
            engine("plate.rename", plate=0, name=str(i))
        self.assertEqual(beside("given"), [])
        self.assertTrue(os.path.exists(f"{work}/cura.gcode"))
        # The one of the last session stays when the engine closes.
        script = (
            "import sys; sys.path.insert(0, sys.argv[1])\n"
            "from engine import Engine\n"
            "engine = Engine(*sys.argv[2:6])\n"
            "for name in ('kept', 'removed'):\n"
            "    engine('gcode.open', path=f'{sys.argv[6]}/{name}.gcode', name=name, own=True)\n"
            "    print(engine('result'), engine('preview.info')['layerTimes'])\n"
            "engine('gcode.open', path=f'{sys.argv[6]}/copied.gcode', name='copied')\n"
            "engine('plate.delete', plate=1)\n"
            "engine.close()\n"
        )
        told = []
        for start in range(3):
            for name in ("removed", "copied") if start else ("kept", "removed", "copied"):
                shutil.copy(self.cura(), f"{work}/{name}.gcode")
            if start == 2:
                pathlib.Path(f"{work}/kept.gcode.json").write_text('{"reader"')  # the phone went off meanwhile
            done = subprocess.run([sys.executable, "-c", script, str(pathlib.Path(__file__).parent), LIBRARY, RESOURCES, f"{work}/data3", f"{work}/temp3", work],
                                  capture_output=True, text=True, timeout=100)
            self.assertEqual(done.returncode, 0, done.stderr[-2000:])
            self.assertEqual([beside(name) for name in ("kept", "removed", "copied")], [["kept.gcode", "kept.gcode.json", "kept.gcode.png"], [], ["copied.gcode"]])
            self.assertEqual(os.listdir(f"{work}/temp3"), [])
            told.append([line for line in done.stdout.splitlines() if line.startswith("{")])
        # What was noted the last time tells the same as the file itself.
        self.assertEqual(len(told[0]), 2)
        self.assertEqual(told[1:], told[:1] * 2)

    def test_what_cannot_be_opened_says_so(self):
        engine("shape.add", shape="cube", size=20)
        before = engine("scene")
        for name, data, error in (
            ("empty.gcode", b"", "gcode-empty"),
            ("words.gcode", b"Hello\nthis is not one\n", "gcode-empty"),
            ("moves.gcode", b"G28\nG1 X10 Y10 Z5 F3000\n", "gcode-empty"),
            ("binary.gcode", b"GCDE\1\0\0\0" + bytes(range(256)) * 50, "gcode-binary"),
            ("noise.gcode", os.urandom(3 << 20), "gcode-"),
            ("long.gcode", b"x" * (17 << 20), "gcode-unreadable"),
        ):
            with self.subTest(name):
                pathlib.Path(f"{work}/{name}").write_bytes(data)
                with self.assertRaisesRegex(EngineError, f"^{error}"):
                    engine("gcode.open", path=f"{work}/{name}", name=name)
                self.assertEqual(engine("scene"), before)
        with self.assertRaises(EngineError):
            engine("gcode.open", path=f"{work}/nowhere.gcode")
        self.assertEqual(engine("scene"), before)
        self.assertEqual(engine.progress()[0], -1)

    def test_cancel(self):
        """A long one: the app shows how far it is, and may stop it."""
        path = f"{work}/long.gcode"
        lines = pathlib.Path(self.cura()).read_text()
        with open(path, "w") as file:
            for _ in range(400):
                file.write(lines)

        def stop(when):
            errors = []

            def run():
                try:
                    engine("gcode.open", path=path, name="long.gcode")
                except EngineError as error:
                    errors.append(str(error))

            thread, most = threading.Thread(target=run), 0
            thread.start()
            while thread.is_alive() and not when(now := engine.progress()[0], most):
                most = max(most, now)
                time.sleep(0.002)
            start = time.time()
            engine.cancel()
            thread.join(20)
            self.assertLess(time.time() - start, 10)  # one picture may be drawn meanwhile, slowly without a graphics chip
            return errors

        self.assertEqual(stop(lambda now, most: now >= 20), ["canceled"])
        self.assertEqual(self.files(), [None])
        # While it is drawn: opened or not, but not half.
        errors = stop(lambda now, most: most > 20 and now < 0)
        self.assertEqual(self.files(), [None] if errors else ["long.gcode"])
        reset()
        # What is asked next is not stopped.
        self.assertEqual(self.open(self.cura())[1]["layers"], self.LAYERS)


class Text(unittest.TestCase):
    """Texts and drawings: on an object, along its surface, or alone."""

    def setUp(self):
        reset()

    def on(self, shape="cube", size=30):
        """What to write on: a point of its top and one of its front."""
        self.item = engine("shape.add", shape=shape, size=size)["objects"][0]["instances"][0]
        low, high = self.item["min"], self.item["max"]
        middle = [(low[i] + high[i]) / 2 for i in range(3)]
        self.top = {"point": [middle[0], middle[1], high[2]], "normal": [0, 0, 1]}
        self.front = {"point": [middle[0], low[1], middle[2]], "normal": [0, -1, 0]}
        return self.item

    def put(self, text="Été", at=None, **arguments):
        arguments = {**(at or self.top), "size": 8, "depth": 1.5, **arguments}
        return engine("emboss", instance=self.item["id"], text=text, **arguments)

    def part(self, scene):
        return next(v for o in scene["objects"] for v in o["volumes"] if v["id"] == scene["volume"])

    def box(self, scene):
        part = self.part(scene)
        return [round(part["max"][i] - part["min"][i], 2) for i in range(3)]

    def seen(self, scene, name=None):
        """From above, the colours of the first stroke of a text and of the object beside it."""
        engine("view.look", direction="top")
        engine("view.frame", selection=False)
        engine.picture()
        time.sleep(0.35)
        pixels, part = picture(name) if name else engine.picture(), self.part(scene)
        colors = []
        for x in (part["min"][0] + 0.4, part["min"][0] - 0.8):
            left, top = engine.project(x, (part["min"][1] + part["max"][1]) / 2, self.top["point"][2])
            at = 4 * (round(top) * 900 + round(left))
            colors.append(tuple(pixels[at : at + 3]))
        return colors

    def same(self, box, wanted):
        """A shape goes a little into the surface it is on."""
        for a, b in zip(box, wanted):
            self.assertAlmostEqual(a, b, delta=0.03)

    def points(self, scene):
        """Corners of the mesh of the part, on the plate: as a project says it."""
        path = f"{work}/text.3mf"
        engine("project.save", path=path)
        with zipfile.ZipFile(path) as file:
            plate = file.read("3D/3dmodel.model").decode()
            inside, number, place = re.findall(r'<component p:path="/([^"]+)" objectid="(\d+)"[^>]*? transform="([^"]+)"', plate)[-1]
            mesh = re.search(rf'<object id="{number}".*?</object>', file.read(inside).decode(), re.S).group()
        points = [tuple(map(float, v)) for v in re.findall(r'<vertex x="([^"]+)" y="([^"]+)" z="([^"]+)"', mesh)]
        for matrix in (place, re.findall(r'<item [^>]*? transform="([^"]+)"', plate)[-1]):
            m = list(map(float, matrix.split()))
            points = [[sum(p[i] * m[3 * i + j] for i in range(3)) + m[9 + j] for j in range(3)] for p in points]
        part = self.part(scene)
        for i in range(3):  # the same one
            self.assertAlmostEqual(min(p[i] for p in points), part["min"][i], places=2)
        return points

    def test_raised(self):
        self.on()
        scene = self.put()
        self.assertEqual([(v["name"], v["emboss"]) for v in scene["objects"][0]["volumes"]], [("cube", ""), ("Été", "text")])
        self.assertAlmostEqual(self.part(scene)["max"][2], 31.5, places=2)
        self.assertEqual(self.part(scene)["openEdges"], 0)
        self.assertEqual((scene["emboss"]["beside"], scene["emboss"]["missing"], scene["emboss"]["flat"]), (0, "", True))
        self.assertTrue(engine("emboss.of", volume=scene["volume"])["flat"])
        picture("text-raised")
        # Another text takes its place.
        second = self.put("Bonjour", volume=scene["volume"], size=4, angle=90)
        self.assertEqual([v["name"] for v in second["objects"][0]["volumes"]], ["cube", "Bonjour"])
        self.assertGreater(engine("slice")["layers"], 156)

    def test_in_front_of_the_eyes(self):
        """Without a place, a new text goes where one looks at the object."""
        for look, shape, normal in (("top", "cube", [0, 0, 1]), ("front", "cube", [0, -1, 0]), ("top", "torus", None)):
            reset()
            self.on(shape)
            engine("view.look", direction=look)
            made = engine("emboss", instance=self.item["id"], text="A", size=4, depth=1)["emboss"]
            middle = [(self.item["min"][i] + self.item["max"][i]) / 2 for i in range(3)]
            if normal is None:  # beside the hole
                self.assertGreater(math.dist(made["point"][:2], middle[:2]), 5)
                continue
            self.same(made["normal"], normal)
            for i in range(3):
                self.assertAlmostEqual(made["point"][i], middle[i] + 15 * normal[i], delta=0.5)
            # Written again without a place, it stays there.
            again = engine("emboss", instance=self.item["id"], volume=made["volume"], text="B", size=5, depth=1, angle=30)["emboss"]
            self.same(again["point"], made["point"])
            self.assertAlmostEqual(again["angle"], 30, places=2)

    def test_on_the_face_one_sees_best(self):
        """Seen from a corner, an object is not written on along its edge. And a second text does not cover the first one."""
        self.on("cube", 30)
        engine("view.look", direction="iso")
        first = engine("emboss", instance=self.item["id"], text="Zoé", size=5, depth=1)
        point, middle = first["emboss"]["point"], [(self.item["min"][i] + self.item["max"][i]) / 2 for i in range(3)]
        self.assertEqual(first["emboss"]["beside"], 0)
        self.assertLess(abs(first["emboss"]["normal"][2]), 0.01)  # upright: easier to read than on its back
        self.assertAlmostEqual(math.dist(point, middle), 15, delta=0.3)
        second = engine("emboss", instance=self.item["id"], text="Léa", size=5, depth=1)
        self.assertEqual(second["emboss"]["beside"], 0)
        boxes = [(v["min"], v["max"]) for v in second["objects"][0]["volumes"] if v["emboss"]]
        self.assertEqual(len(boxes), 2)
        self.assertTrue(any(boxes[0][1][i] < boxes[1][0][i] or boxes[1][1][i] < boxes[0][0][i] for i in range(3)), boxes)
        picture("text-two-faces")

        # On a tag, there is only one good place: its large face, however it is seen.
        reset()
        self.on("cube", 60)
        engine("scale", instances=[self.item["id"]], by=[1, 0.4, 0.05])
        made = engine("emboss", instance=self.item["id"], text="Bonjour", size=6, depth=1)["emboss"]
        self.same(made["normal"], [0, 0, 1])
        self.assertEqual(made["beside"], 0)
        picture("text-tag")

    def test_slides_under_the_finger(self):
        """It follows the surface on the screen, and lands where it was shown."""
        item = self.on("sphere", 40)
        middle = [(item["min"][i] + item["max"][i]) / 2 for i in range(3)]
        engine("view.look", direction="front")
        engine.picture()
        time.sleep(0.35)  # the camera turns there
        made = self.put("OK", at={"point": [middle[0], item["min"][1], middle[2]], "normal": [0, -1, 0]}, angle=20)["emboss"]
        before = picture("text-slide-before")
        middle_pixel, pixel = engine.project(*made["point"]), engine.project(middle[0] + 10, middle[1] - 15, middle[2] + 6)
        # Taken a little beside its middle, it stays as far from the finger.
        beside = lambda at: (at[0] + 9, at[1] - 7)
        self.same(engine.slide(item["id"], made["volume"], beside(middle_pixel), beside(middle_pixel))["hit"], made["point"])
        found = engine.slide(item["id"], made["volume"], beside(middle_pixel), beside(pixel))
        self.assertAlmostEqual(math.dist(found["hit"], middle), 20, delta=0.2)
        self.same(engine.project(*found["hit"]), pixel)
        self.assertNotEqual(found["volume"], made["volume"])
        during = picture("text-slide-during")
        self.assertNotEqual(during, before)
        # What a finger touches there now is the text.
        self.assertEqual(engine.pick(*pixel)["volume"], made["volume"])
        # Beside the ball it stays where it was last.
        self.assertIsNone(engine.slide(item["id"], made["volume"], middle_pixel, (5, 5)))
        self.assertEqual(picture("text-slide-during"), during)
        # Put back, then taken there for good.
        self.assertIsNone(engine.slide(item["id"], 0))
        self.assertEqual(picture("text-slide-back"), before)
        after = self.put("OK", at={"point": found["hit"], "normal": found["normal"]}, volume=made["volume"], angle=20)
        self.same(after["emboss"]["point"], found["hit"])
        self.assertAlmostEqual(after["emboss"]["angle"], 20, places=1)

    def test_moved_as_it_is(self):
        """To another face: turned the same way, made again along the surface, and what follows is one step to undo."""
        self.on()
        made = self.put("OK", angle=25, size=10, depth=1)["emboss"]
        moved = engine("emboss.place", volume=made["volume"], instance=self.item["id"], **self.front)
        now = moved["emboss"]
        self.assertEqual(now["text"], "OK")
        self.same(now["point"], self.front["point"])
        self.same(now["normal"], [0, -1, 0])
        self.assertAlmostEqual(now["angle"], 25, places=1)
        self.assertAlmostEqual(self.part(moved)["min"][1], self.item["min"][1] - 1, delta=0.03)
        self.assertEqual(self.box(self.put("OK", at=self.front, volume=now["volume"], angle=25, size=10, depth=1)), self.box(moved))
        engine("undo")
        engine("undo")
        self.same(engine("emboss.of", volume=made["volume"])["normal"], [0, 0, 1])
        last = made
        for word in ("O", "OU", "OUI"):
            last = self.put(word, volume=last["volume"], more=word != "O")
        self.assertEqual(last["undo"], "Text")
        engine("undo")
        self.assertEqual(engine("emboss.of", volume=made["volume"])["text"], "OK")
        self.assertEqual(engine("redo")["objects"][0]["volumes"][1]["name"], "OUI")

    def test_moved_without_its_font(self):
        """A text of a computer, in a font that is not here, still moves."""
        self.on()
        self.put("OK", wrap="flat", depth=1)
        path = f"{work}/unknown-font.3mf"
        engine("project.save", path=path)
        with zipfile.ZipFile(path) as file:
            parts = {name: file.read(name) for name in file.namelist()}
        with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as file:
            for name, data in parts.items():
                if name.endswith("model_settings.config"):
                    self.assertIn(b"text.ttf", data)
                    data = data.replace(b"text.ttf", b"gone.ttf").replace(b'"text"', b'"gone"')
                file.writestr(name, data)
        scene = engine("project.open", path=path)["scene"]
        volume = scene["objects"][0]["volumes"][1]
        self.item = scene["objects"][0]["instances"][0]
        middle = [(self.item["min"][i] + self.item["max"][i]) / 2 for i in range(3)]
        self.assertFalse(engine("emboss.of", volume=volume["id"])["fontHere"])
        point = [middle[0], self.item["min"][1], 15]
        moved = engine("emboss.place", volume=volume["id"], instance=self.item["id"], point=point, normal=[0, -1, 0])
        self.assertAlmostEqual(self.part(moved)["min"][1], self.item["min"][1] - 1, delta=0.03)
        self.assertEqual(moved["emboss"]["text"], "OK")

    def test_letters_too_thin(self):
        self.on()
        self.assertLess(self.put("Zoé", size=8)["emboss"]["thin"], 0.02)
        self.assertGreater(self.put("Zoé", size=1.5, depth=0.5)["emboss"]["thin"], 0.5)
        # Larger strokes save it.
        self.assertLess(self.put("Zoé", size=1.5, depth=0.5, style={"bold": 0.1, "gap": 0.2})["emboss"]["thin"], 0.1)

    def test_fonts(self):
        """Each of those that come with the app writes French."""
        fonts = engine("emboss.fonts")
        self.assertEqual((len(fonts["shipped"]), fonts["own"]), (11, []))
        self.on("cube", 60)
        for font in fonts["shipped"]:
            made = self.put("Çà, été & cœur !", font=font, size=5, depth=1)
            self.assertEqual((made["emboss"]["missing"], made["emboss"]["fontHere"]), ("", True), font)
            self.assertEqual(self.part(made)["openEdges"], 0, font)
            self.assertLess(made["emboss"]["thin"], 0.12, font)
            picture(f"text-font-{pathlib.Path(font).stem}")
            engine("undo")

    def test_height_of_letters(self):
        self.on()
        for arguments in ({}, {"style": {"skew": 0.3}}, {"wrap": "flat"}):
            part = self.part(self.put("H", size=20, depth=1, **arguments))
            self.assertAlmostEqual(part["max"][1] - part["min"][1], 20, delta=0.05)
            self.assertAlmostEqual((part["max"][1] + part["min"][1]) / 2, self.top["point"][1], delta=2)
            engine("undo")

    def test_reads_upright_on_the_sides(self):
        """On a side, the letters stand up and read from left to right for who looks at it."""
        self.on()
        part = self.part(self.put("HHHH", at=self.front, size=12, depth=2, wrap="flat"))
        self.assertAlmostEqual(part["min"][1], self.item["min"][1] - 2, delta=0.03)
        self.assertGreater(part["max"][0] - part["min"][0], 31)
        self.assertAlmostEqual(part["max"][2] - part["min"][2], 12, delta=0.05)
        engine("view.look", direction="front")
        engine("view.frame")
        picture("text-front")

    def test_stops_where_the_surface_does(self):
        """Letters over the edge would hang in the air. The app says that some of the text is lost."""
        self.on()
        scene = self.put("HHHHHH", size=12)
        self.assertEqual(self.box(scene)[0], 30)
        self.assertGreater(scene["emboss"]["beside"], 0.2)
        self.assertEqual(self.part(scene)["openEdges"], 0)
        self.assertEqual(self.put("H", volume=scene["volume"])["emboss"]["beside"], 0)

    def test_carved(self):
        self.on(size=[30, 30, 1])
        plain = engine("slice")["grams"]
        scene = self.put("HHH", type="negative", depth=2)
        self.assertEqual(self.part(scene)["type"], "negative")
        self.assertLess(engine("slice")["grams"], plain * 0.95)
        engine("undo")
        self.assertEqual(len(engine("scene")["objects"][0]["volumes"]), 1)

    def test_level_with_the_surface_in_another_filament(self):
        self.on(size=[30, 30, 2])
        engine("filaments.set", slots=[{"preset": "Elegoo PLA @EC2", "color": "#FF0000"}, {"preset": "Elegoo PLA @EC2", "color": "#00FF00"}])
        scene = self.put("HO", type="modifier", depth=0.6, extruder=2)
        self.assertEqual((self.part(scene)["type"], self.part(scene)["extruder"]), ("modifier", 2))
        self.assertAlmostEqual(self.box(scene)[2], 0.615, delta=0.011)
        # It looks as it will be printed.
        (red, green, _), (around, other, _) = self.seen(scene, "text-level")
        self.assertGreater(green, 2 * red)
        self.assertGreater(around, 2 * other)
        result = engine("slice")
        self.assertEqual(result["layers"], 10)
        self.assertEqual([f["grams"] > 0 for f in result["filaments"]], [True, True])

    def test_turned_object(self):
        self.on()
        engine("scale", instances=[self.item["id"]], by=[2, 1, 1])
        engine("rotate", instances=[self.item["id"]], axis=[0, 0, 1], angle=30)
        scene = self.put()
        self.assertAlmostEqual(self.part(scene)["max"][2], 31.5, places=2)

    def test_follows_a_round_surface(self):
        """Along the surface the letters are everywhere as thick as asked, all the way around when they turn with it."""
        self.on("cylinder", size=40)
        x, y = self.top["point"][:2]

        def far(scene):
            away = [math.hypot(p[0] - x, p[1] - y) for p in self.points(scene)]
            return round(min(away), 2), round(max(away), 2)

        self.assertFalse(self.put("A", at=self.front, size=6)["emboss"]["flat"])
        engine("undo")
        text = "TOUT AUTOUR"
        sizes = {}
        for wrap in ("flat", "surface", "around", "letters"):
            with self.subTest(wrap=wrap):
                scene = self.put(text, at=self.front, size=8, depth=1, wrap=wrap)
                self.assertEqual(scene["emboss"]["wrap"], wrap)
                self.assertEqual(self.part(scene)["openEdges"], 0)
                sizes[wrap] = self.box(scene)[1]
                near, away = far(scene)
                if wrap in ("surface", "around"):
                    self.assertAlmostEqual(near, 20, delta=0.03)
                if wrap == "around":
                    self.assertAlmostEqual(away, 21, delta=0.2)
                # Wider than the cylinder: some of it has nothing to be on, unless it turns.
                beside = scene["emboss"]["beside"]
                self.assertGreater(beside, 0.1) if wrap in ("flat", "surface") else self.assertLess(beside, 0.02)
                engine("view.look", direction="front")
                engine("view.frame")
                engine.picture()
                time.sleep(0.35)
                picture(f"text-{wrap}")
                engine("undo")
        self.assertGreater(sizes["around"], 25)  # on both sides of it
        # Flat letters reach for the surface they are on.
        scene = self.put("HO", at=self.front, size=8, depth=1, wrap="flat")
        self.assertLess(far(scene)[0], 20)
        self.assertGreater(engine("slice")["layers"], 100)

    def test_carved_along_a_ball(self):
        self.on("sphere", size=40)
        scene = self.put("OK", at=self.front, size=10, depth=1, type="negative")
        x, y, z = self.top["point"][0], self.top["point"][1], (self.item["min"][2] + self.item["max"][2]) / 2
        away = [math.dist(p, (x, y, z)) for p in self.points(scene)]
        self.assertAlmostEqual(max(away), 20, delta=0.05)
        self.assertAlmostEqual(min(away), 19, delta=0.15)
        self.assertEqual(self.part(scene)["openEdges"], 0)

    def test_does_it_again_where_it_is_moved(self):
        self.on("cylinder", size=40)
        scene = self.put("OK", at=self.front, size=8, depth=1)
        x, y = self.top["point"][:2]
        for move in ("move", "scale", "undo"):
            with self.subTest(move=move):
                if move == "move":
                    scene = engine("move", volume=scene["volume"], delta=[8, 0, 5])
                elif move == "scale":
                    scene = engine("scale", volume=scene["volume"], by=[1.4, 1.4, 1.4])
                else:
                    engine("undo")
                    scene = {**engine("undo"), "volume": engine("scene")["objects"][0]["volumes"][1]["id"]}
                away = [math.hypot(p[0] - x, p[1] - y) for p in self.points(scene)]
                self.assertAlmostEqual(min(away), 20, delta=0.03)
                self.assertEqual(self.part(scene)["emboss"], "text")

    def test_says_how_it_was_made(self):
        """What the app shows to change a text is what was asked for, also in a project opened again, or moved, or mirrored."""
        self.on("cylinder", size=40)
        style = {"bold": 0.2, "skew": 0.2, "gap": 0.1, "lineGap": 0.25, "align": "left"}
        asked = {"text": "Été\n2027", "size": 6, "depth": 0.8, "type": "negative", "wrap": "around", "angle": 20, "style": style}
        scene = engine("emboss", instance=self.item["id"], **self.front, **asked)

        def check(volume, **changed):
            state = engine("emboss.of", volume=volume)
            for key, value in {**asked, **self.front, "font": "", "fontHere": True, "alone": False, **changed}.items():
                with self.subTest(key=key):
                    if key == "style":
                        for k, v in value.items():
                            self.assertAlmostEqual(state[key][k], v, places=2) if k != "align" else self.assertEqual(state[key][k], v)
                    elif isinstance(value, list):
                        for a, b in zip(state[key], value):
                            self.assertAlmostEqual(a, b, places=2)
                    elif isinstance(value, float) or isinstance(value, int) and not isinstance(value, bool):
                        self.assertAlmostEqual(state[key], value, places=2)
                    else:
                        self.assertEqual(state[key], value)
            return state

        check(scene["volume"])
        engine("project.save", path=f"{work}/said.3mf")
        engine("project.open", path=f"{work}/said.3mf")
        opened = engine("scene")["objects"][0]
        state = check(opened["volumes"][1]["id"])
        # Changed there, it stays in place.
        again = engine("emboss", **{**state, "text": "Après"})
        self.assertAlmostEqual(self.part(again)["max"][0], self.part({**scene})["max"][0], delta=12)
        check(again["volume"], text="Après")
        engine("undo")
        engine("scale", instances=[opened["instances"][0]["id"]], by=[2, 2, 2])
        volume = engine("scene")["objects"][0]["volumes"][1]["id"]
        state = engine("emboss.of", volume=volume)
        self.assertAlmostEqual(state["size"], 12, places=2)
        self.assertAlmostEqual(state["depth"], 1.6, places=2)

    def test_style(self):
        self.on(size=[90, 90, 5])
        plain = self.box(self.put("HI", size=10))
        engine("undo")
        for style, wider in (({"bold": 0.3}, 0.6), ({"gap": 1}, None), ({"skew": 0.5}, 5)):
            with self.subTest(style=style):
                box = self.box(self.put("HI", size=10, style=style))
                engine("undo")
                if wider is None:
                    self.assertGreater(box[0], plain[0] + 9)
                else:
                    self.assertAlmostEqual(box[0], plain[0] + wider, delta=0.1)
        # Lines beside each other, around the point when it is written there.
        starts = {}
        for align in ("left", "center", "right"):
            part = self.part(self.put("HHHH\nI", style={"align": align}))
            starts[align] = part["min"][0], part["max"][0]
            engine("undo")
        x = self.top["point"][0]
        self.assertAlmostEqual(starts["left"][0], x, delta=1)
        self.assertAlmostEqual(starts["right"][1], x, delta=1)
        self.assertAlmostEqual(sum(starts["center"]) / 2, x, delta=0.6)

    def test_aligned_another_way(self):
        """Of a text that is there, the lines move, and not all of it (but for the space before their first letters)."""
        for shape, wrap, close in (("cube", "flat", 0.15), ("cube", "surface", 0.15), ("cylinder", "around", 0.6)):
            reset()
            self.on(shape, 60)
            made = self.put("HHHH\nI", at=self.front, size=6, wrap=wrap)
            before, middles = self.part(made), []
            for align in ("left", "right", "center"):
                with self.subTest(shape=shape, wrap=wrap, align=align):
                    made = self.put("HHHH\nI", at={"volume": made["volume"]}, size=6, wrap=wrap, style={"align": align})
                    part = self.part(made)
                    for end in ("min", "max"):
                        for i in range(3):
                            self.assertAlmostEqual(part[end][i], before[end][i], delta=close)
                    # That of the second line.
                    low = [p[0] for p in self.points(made) if p[2] < (part["min"][2] + part["max"][2]) / 2]
                    middles.append((min(low) + max(low)) / 2)
            self.assertLess(middles[0], middles[2] - 5)
            self.assertGreater(middles[1], middles[2] + 5)

    def test_letters_of_another_font(self):
        self.on(size=[90, 90, 5])
        knight = self.put("A ♞ B", backup=[])
        self.assertEqual(knight["emboss"]["missing"], "♞")
        engine("undo")
        font = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
        if os.path.exists(font):
            whole = self.put("A ♞ B", backup=[font])
            self.assertEqual(whole["emboss"]["missing"], "")
            self.assertEqual(self.put("Bon", volume=whole["volume"], font=font)["emboss"]["fontName"], "DejaVuSans")
            # Its font is only on another device: what it says stays, and the app can choose another font.
            state = engine("emboss.of", volume=engine("scene")["objects"][0]["volumes"][1]["id"])
            self.assertEqual((state["fontHere"], state["text"]), (False, "Bon"))
            self.assertEqual(engine("emboss", **{**state, "font": ""})["emboss"]["fontHere"], True)

    DRAWING = """<svg xmlns="http://www.w3.org/2000/svg" width="40mm" height="20mm" viewBox="0 0 40 20">
      <path d="M0 0H20V20H0Z M5 5V15H15V5Z" fill="#222"/><circle cx="30" cy="10" r="10" fill="red"/></svg>"""

    def drawing(self, content=DRAWING):
        path = f"{work}/picked.tmp"
        pathlib.Path(path).write_text(content)
        return path

    def test_drawing(self):
        self.on(size=[60, 60, 5])
        scene = engine("emboss", instance=self.item["id"], svg=self.drawing(), name="logo.svg", size=30, depth=1, **self.top)
        self.assertEqual((self.part(scene)["name"], self.part(scene)["emboss"]), ("logo", "drawing"))
        self.same(self.box(scene), [30, 15, 1])
        picture("drawing-raised")
        # Its file is no longer needed, not even in a project opened again.
        os.remove(f"{work}/picked.tmp")
        second = engine("emboss", **{**scene["emboss"], "size": 40, "angle": 90, "type": "negative", "depth": 2})
        self.same(self.box(second), [20, 40, 2])
        engine("project.save", path=f"{work}/drawn.3mf")
        with zipfile.ZipFile(f"{work}/drawn.3mf") as file:
            self.assertIn(b"<circle", file.read("3D/logo.svg"))
        engine("project.open", path=f"{work}/drawn.3mf")
        state = engine("emboss.of", volume=engine("scene")["objects"][0]["volumes"][1]["id"])
        self.assertEqual((state["file"], state["fileHere"], state["type"]), ("logo.svg", True, "negative"))
        self.assertAlmostEqual(state["size"], 40, places=2)
        third = engine("emboss", **{**state, "size": 20, "angle": 0})
        self.same(self.box(third), [20, 10, 2])
        for bad in ("<svg></svg>", "nothing", ""):
            with self.assertRaises(EngineError, msg=bad):
                engine("emboss", instance=self.item["id"], svg=self.drawing(bad), name="x.svg", size=30, depth=1, **self.top)

    def test_alone(self):
        """An object of its own: letters that lie on the plate."""
        scene = engine("emboss", text="Nom", size=20, depth=3)
        item = scene["objects"][0]
        self.assertEqual((item["name"], len(item["volumes"]), scene["emboss"]["alone"]), ("Nom", 1, True))
        self.assertEqual((round(item["instances"][0]["min"][2], 3), round(item["instances"][0]["max"][2], 3)), (0, 3))
        engine("move", instances=[item["instances"][0]["id"]], delta=[30, 10, 0])
        middle = [(engine("scene")["objects"][0]["instances"][0][k][0]) for k in ("min", "max")]
        longer = engine("emboss", **{**engine("emboss.of", volume=scene["volume"]), "text": "Mon nom", "depth": 4})
        item = longer["objects"][0]
        self.assertEqual((item["name"], round(item["instances"][0]["max"][2], 3)), ("Mon nom", 4))
        self.assertAlmostEqual(sum(middle) / 2, (item["instances"][0]["min"][0] + item["instances"][0]["max"][0]) / 2, delta=1.5)
        drawn = engine("emboss", svg=self.drawing(), name="logo.svg", size=50, depth=2)
        self.assertEqual(len(drawn["objects"]), 2)
        self.same(self.box(drawn), [50, 25, 2])
        self.assertGreater(engine("slice")["layers"], 9)

    def test_makes_way_as_it_grows(self):
        """A text by itself next to an object: what is typed does not cover the object, nor go out of sight."""
        cube = engine("shape.add", shape="cube", size=20)["objects"][0]["instances"][0]
        made = engine("emboss", text="N", size=20, depth=3)
        text = made["objects"][1]["instances"][0]
        engine("view.select", instances=[text["id"]])
        engine("view.look", direction="iso")
        engine("view.approach")

        def apart(scene):
            it = scene["objects"][1]["instances"][0]
            return any(it["min"][i] > cube["max"][i] or it["max"][i] < cube["min"][i] for i in range(2))

        self.assertTrue(apart(made))
        for word in ("Nom", "Nom et", "Nom et prénom"):
            made = engine("emboss", **{**engine("emboss.of", volume=made["volume"]), "text": word})
            self.assertTrue(apart(made), word)
            engine("view.approach", again=True)
        time.sleep(0.35)
        picture("text-makes-way")
        it = made["objects"][1]["instances"][0]
        for x in ("min", "max"):
            for y in ("min", "max"):
                left, top = engine.project(it[x][0], it[y][1], 0)
                self.assertTrue(0 <= left <= 900 and 0 <= top <= 1200, (left, top))
        # Put on the object on purpose, it stays there.
        middle = [(cube["min"][i] + cube["max"][i] - it["min"][i] - it["max"][i]) / 2 for i in range(2)]
        engine("move", instances=[it["id"]], delta=[*middle, 0])
        made = engine("emboss", **{**engine("emboss.of", volume=made["volume"]), "text": "Nom"})
        self.assertFalse(apart(made))

    def test_pieces_of_a_text_are_no_text(self):
        self.on(size=[60, 60, 5])
        scene = self.put("HO")
        pieces = engine("split.parts", volume=scene["volume"])["objects"][0]["volumes"]
        self.assertEqual([v["emboss"] for v in pieces], ["", "", ""])

    def test_refusals(self):
        self.on()
        for arguments in (dict(text="  "), dict(size=0), dict(depth=0), dict(font="/nowhere.ttf"), dict(font=str(CUBE))):
            with self.assertRaises(EngineError, msg=str(arguments)):
                self.put(**arguments)
        self.assertEqual(len(engine("scene")["objects"][0]["volumes"]), 1)


class Parts(unittest.TestCase):
    """What an object is made of: where its parts are, and one shape out of two."""

    def setUp(self):
        reset()
        self.item = engine("shape.add", shape="cube", size=20)["objects"][0]
        self.instance = self.item["instances"][0]["id"]

    def part(self, shape="cube", size=10, kind="part", **place):
        """In the middle of the first part, or beside."""
        at = self.center(engine("scene")["objects"][0]["volumes"][0])
        reply = engine("shape.add", shape=shape, size=size, object=self.item["id"], type=kind, at=at)
        made = reply["volume"]
        return self.of(engine("move", volume=made, **place) if place else reply, made)

    def of(self, scene, volume=None):
        volume = volume or scene["volume"]
        return next(v for o in scene["objects"] for v in o["volumes"] if v["id"] == volume)

    def size(self, box):
        return [round(box["max"][i] - box["min"][i], 3) for i in range(3)]

    def center(self, box):
        return [round((box["max"][i] + box["min"][i]) / 2, 3) for i in range(3)]

    def about(self, a, b, places=2):
        for x, y in zip(a, b):
            self.assertAlmostEqual(x, y, places=places, msg=f"{a} {b}")

    def cubic_mm(self, item=None):
        """What is printed of an object, without its negative parts."""
        path = f"{work}/measured.stl"
        engine("export.stl", objects=[(item or engine("scene")["objects"][0])["id"]], path=path)
        data = pathlib.Path(path).read_bytes()
        total = 0
        for i in range(struct.unpack_from("<I", data, 80)[0]):
            a, b, c = (struct.unpack_from("<3f", data, 84 + 50 * i + 12 * k) for k in (1, 2, 3))
            total += sum(a[k] * (b[(k + 1) % 3] * c[(k + 2) % 3] - b[(k + 2) % 3] * c[(k + 1) % 3]) for k in range(3)) / 6
        return total

    def test_a_part_goes_where_it_is_told(self):
        """Along the plate, whatever was done to the object."""
        for turned in (False, True):
            with self.subTest(turned=turned):
                if turned:
                    engine("scale", instances=[self.instance], by=[2, 1, 1.5])
                    engine("rotate", instances=[self.instance], axis=[1, 2, 3], angle=40)
                part = self.part(kind="modifier")
                self.about(self.size(part), [10, 10, 10])
                self.assertTrue(part["square"])
                self.about(self.center(part), self.center(engine("scene")["objects"][0]["instances"][0]))
                scene = engine("move", volume=part["id"], delta=[3, -4, 2])
                self.assertEqual(self.of(scene, part["id"])["triangles"], 12)
                moved = self.of(scene, part["id"])
                self.about(self.center(moved), [c + d for c, d in zip(self.center(part), (3, -4, 2))])
                self.about(self.size(self.of(engine("scale", volume=part["id"], by=[2, 1, 0.5]), part["id"])), [20, 10, 5])
                turn = self.of(engine("rotate", volume=part["id"], axis=[0, 0, 1], angle=90), part["id"])
                self.about(self.size(turn), [10, 20, 5])
                self.about(self.center(turn), self.center(moved))
                # Along the plate again: its own axes are no longer those of the plate, but still lie along them.
                self.about(self.size(self.of(engine("scale", volume=part["id"], by=[3, 1, 1]), part["id"])), [30, 20, 5])
                # Askew, it keeps its proportions.
                askew = self.of(engine("rotate", volume=part["id"], axis=[0, 0, 1], angle=30), part["id"])
                self.assertFalse(askew["square"])
                bigger = self.of(engine("scale", volume=part["id"], by=[2, 1, 1]), part["id"])
                self.about(self.size(bigger), [2 * s for s in self.size(askew)])
                engine("mirror", volume=part["id"], axis=0)
                self.about(self.size(self.of(engine("mirror", volume=part["id"], axis=0), part["id"])), self.size(bigger))
                back = self.of(engine("reset", volume=part["id"]), part["id"])
                self.about(self.center(back), self.center(moved))
                if not turned:
                    self.about(self.size(back), [10, 10, 10])

    def test_a_part_is_added_where_it_is_of_use(self):
        """What takes away goes right through, what adds stands on top, what changes settings is in the middle."""
        add = lambda **more: self.of(engine("shape.add", object=self.item["id"], **more))
        middle = self.center(self.item["instances"][0])
        hole = add(shape="cylinder", type="negative")
        self.about(self.size(hole), [5, 5, 22])
        self.about(self.center(hole), middle)
        self.assertTrue(hole["round"])
        ball = add(shape="sphere", type="negative")
        self.about(self.size(ball), [5, 5, 5], places=1)
        self.assertFalse(ball["round"])
        self.about(self.center(add(shape="cube", type="blocker")), middle)
        file = add(path=str(CUBE), name="Cube 30", type="modifier")
        self.about(self.size(file), [30, 30, 30])
        self.about(self.center(file), middle)
        self.about(self.center(add(shape="cube", type="part", size=4, at=[120, 130, 18])), [120, 130, 18])
        boss = add(shape="cylinder", type="part", size=[6, 6, 4], name="Plot")
        self.about(self.size(boss), [6, 6, 4])
        self.about(boss["min"][2:], [20])
        self.assertEqual(boss["name"], "Plot")
        # Round as long as it stands and has one diameter.
        self.assertTrue(self.of(engine("scale", volume=boss["id"], by=[2, 2, 1]), boss["id"])["round"])
        self.assertFalse(self.of(engine("scale", volume=boss["id"], by=[2, 1, 1]), boss["id"])["round"])
        self.assertFalse(self.of(engine("rotate", volume=hole["id"], axis=[1, 0, 0], angle=90), hole["id"])["round"])
        self.assertFalse(self.item["instances"][0]["round"])
        self.assertTrue(engine("shape.add", shape="cone", size=[20, 20, 30])["objects"][-1]["instances"][0]["round"])
        # Right through again, whatever way it is turned.
        lying = self.of(engine("pierce", volume=hole["id"]), hole["id"])
        self.about(self.size(lying), [5, 22, 5])
        self.about(self.center(lying)[1:2], middle[1:2])
        engine("rotate", volume=hole["id"], axis=[0, 0, 1], angle=45)
        self.about(self.size(self.of(engine("pierce", volume=hole["id"]), hole["id"]))[:2], [((24 + 20) / math.sqrt(2) + 2 + 5) / math.sqrt(2)] * 2) # the stud is 24 wide
        for wrong in ({"shape": "cube", "size": 0}, {"shape": "cube", "size": [10, -1, 10]}, {"shape": "vase"}, {"path": "/nothing.stl"}):
            with self.assertRaises(EngineError, msg=str(wrong)):
                add(type="part", **wrong)

    def test_an_object_grows_along_the_plate(self):
        engine("scale", instances=[self.instance], by=[2, 1, 1])
        turned = engine("rotate", instances=[self.instance], axis=[0, 0, 1], angle=90)["objects"][0]["instances"][0]
        self.about(self.size(turned), [20, 40, 20])
        self.assertTrue(turned["square"])
        self.about(self.size(engine("scale", instances=[self.instance], by=[1, 1, 3])["objects"][0]["instances"][0]), [20, 40, 60])
        self.about(self.size(engine("scale", instances=[self.instance], by=[2, 1, 1])["objects"][0]["instances"][0]), [40, 40, 60])
        for wrong in ([0, 1, 1], [-1, 1, 1], [1, 1, 1e9]):
            with self.assertRaises(EngineError):
                engine("scale", instances=[self.instance], by=wrong)

    def test_mirror_is_seen_as_asked(self):
        """What is on the left goes to the right, even on an object that was turned."""
        reset()
        item = engine("model.add", path=str(TSHAPE))["scene"]["objects"][0]
        self.item, self.instance = item, item["instances"][0]["id"]
        engine("rotate", instances=[self.instance], axis=[0, 0, 1], angle=90)
        part = self.part(size=4, delta=[2, 6, 0])
        whole = engine("scene")["objects"][0]["instances"][0]
        aside = self.center(part)[1] - self.center(whole)[1]
        scene = engine("mirror", instances=[self.instance], axis=1)
        whole = scene["objects"][0]["instances"][0]
        self.assertAlmostEqual(self.center(self.of(scene, part["id"]))[1] - self.center(whole)[1], -aside, places=2)

    def test_the_last_solid_part_stays_solid(self):
        with self.assertRaises(EngineError):
            engine("volume.type", volume=self.item["volumes"][0]["id"], type="modifier")
        engine("volume.type", volume=self.part()["id"], type="negative")
        with self.assertRaises(EngineError):
            engine("delete", volume=self.item["volumes"][0]["id"])

    def test_the_filament_of_a_part(self):
        engine("filaments.set", slots=[{"preset": "Elegoo PLA @EC2", "color": c} for c in ("#FF0000", "#00FF00", "#0000FF")])
        part = self.part()
        self.assertEqual(self.of(engine("extruder", volume=part["id"], extruder=3), part["id"])["extruder"], 3)
        engine("extruder", objects=[self.item["id"]], extruder=2)
        engine("extruder", volume=part["id"], extruder=3)
        again = self.of(engine("extruder", volume=part["id"], extruder=0), part["id"])
        self.assertEqual(again["extruder"], 2)
        self.assertNotIn("extruder", again["config"])
        for wrong in ({"volume": part["id"], "extruder": 4}, {"objects": [self.item["id"]], "extruder": 0}):
            with self.assertRaises(EngineError):
                engine("extruder", **wrong)

    def test_one_shape_out_of_two(self):
        first = self.item["volumes"][0]["id"]
        for operation, left, volume in (("union", 1, 8000 + 500), ("difference", 1, 8000 - 500), ("intersection", 1, 500)):
            with self.subTest(operation):
                second = self.part(delta=[10, 0, 0])
                scene = engine("boolean", operation=operation, volume=first, **{"with": second["id"]})
                self.assertEqual(len(scene["objects"][0]["volumes"]), left)
                self.assertEqual(self.of(scene)["openEdges"], 0)
                self.assertEqual(self.of(scene)["name"], "cube")
                self.assertAlmostEqual(self.cubic_mm(), volume, delta=1)
                picture(f"boolean-{operation}")
                engine("undo")
                engine("undo")
                engine("undo")
        # Kept to be used again.
        second = self.part(delta=[10, 0, 0])
        scene = engine("boolean", operation="difference", volume=first, keep=True, **{"with": second["id"]})
        self.assertEqual(len(scene["objects"][0]["volumes"]), 2)

    def test_what_cannot_be_combined_says_so(self):
        first = self.item["volumes"][0]["id"]
        far = self.part(delta=[60, 0, 0])
        for operation in ("difference", "intersection"):
            with self.assertRaisesRegex(EngineError, "no-overlap"):
                engine("boolean", operation=operation, volume=first, **{"with": far["id"]})
        with self.assertRaisesRegex(EngineError, "nothing-left"):
            engine("boolean", operation="difference", volume=self.part(size=4)["id"], **{"with": first})
        with self.assertRaises(EngineError):
            engine("boolean", operation="union", volume=first, **{"with": first})
        engine("undo")
        scene = engine("boolean", operation="union", volume=first, **{"with": far["id"]})
        self.assertAlmostEqual(self.cubic_mm(), 9000, delta=1)
        self.assertEqual(len(scene["objects"][0]["volumes"]), 1)

    def test_the_last_solid_part_stays(self):
        """An object without any cannot be printed, nor worked on. Whatever would take it is refused, and changes nothing."""
        solid = self.item["volumes"][0]["id"]
        modifier = self.part(kind="modifier", delta=[10, 0, 0])["id"]
        before = engine("scene")["objects"]
        for method, arguments in (("boolean", {"operation": "union", "volume": modifier, "with": solid}), ("boolean", {"operation": "difference", "volume": modifier, "with": solid}),
                                  ("delete", {"volume": solid}), ("volume.type", {"volume": solid, "type": "negative"})):
            with self.subTest(method=method), self.assertRaisesRegex(EngineError, "solid|solide"):
                engine(method, **arguments)
            self.assertEqual(engine("scene")["objects"], before)
        engine("boolean", operation="difference", volume=modifier, keep=True, **{"with": solid})  # it is still there
        self.assertEqual(len(engine("fuse", object=self.item["id"])["objects"]), 1)

    def test_with_shapes_in_several_pieces(self):
        """Two bars drilled at once."""
        path = f"{work}/bars.stl"
        write_stl(path, box_triangles(0, 0, 0, 40, 10, 10) + box_triangles(0, 20, 0, 40, 30, 10))
        reset()
        self.item = engine("model.add", path=path)["scene"]["objects"][0]
        drill = self.part(shape="cylinder", size=6)
        engine("scale", volume=drill["id"], by=[1, 1, 8])
        engine("rotate", volume=drill["id"], axis=[1, 0, 0], angle=90)
        scene = engine("boolean", operation="difference", volume=self.item["volumes"][0]["id"], **{"with": drill["id"]})
        self.assertAlmostEqual(self.cubic_mm(), 2 * (4000 - math.pi * 9 * 10), delta=6)
        self.assertEqual(self.of(scene)["openEdges"], 0)
        picture("boolean-drill")

    def test_objects_together(self):
        other = engine("shape.add", shape="cylinder", size=20)["objects"][1]
        here, there = (o["instances"][0] for o in engine("scene")["objects"])
        engine("move", instances=[there["id"]], delta=[self.center(here)[i] - self.center(there)[i] + (0, 0, 5)[i] for i in range(3)])
        engine("drop", instances=[there["id"]], auto=False)
        engine("move", instances=[there["id"]], delta=[0, 0, 5])
        scene = engine("boolean", operation="difference", objects=[self.item["id"], other["id"]])
        self.assertEqual([o["name"] for o in scene["objects"]], ["cube"])
        self.assertAlmostEqual(self.cubic_mm(), 8000 - math.pi * 100 * 15, delta=20)
        self.about(self.center(scene["objects"][0]["instances"][0]), self.center(here))
        engine("undo")
        scene = engine("boolean", operation="intersection", objects=[self.item["id"], other["id"]], keep=True)
        self.assertEqual(len(scene["objects"]), 2)
        self.assertAlmostEqual(self.cubic_mm(), math.pi * 100 * 15, delta=20)

    def test_fuse(self):
        self.part(delta=[10, 0, 0])
        self.part(size=4, kind="negative")
        modifier = self.part(kind="modifier")
        engine("object.config", object=self.item["id"], key="wall_loops", value=5)
        item = engine("fuse", object=self.item["id"])["objects"][0]
        self.assertEqual([v["type"] for v in item["volumes"]], ["part", "modifier"])
        self.assertEqual(item["volumes"][1]["id"], modifier["id"])
        self.assertEqual(item["config"]["wall_loops"], "5")
        self.assertAlmostEqual(self.cubic_mm(), 8500 - 64, delta=1)
        self.assertGreater(engine("slice")["grams"], 1)

    def test_painting_stays(self):
        engine("view.look", direction="top")
        time.sleep(0.35)
        engine.picture()
        engine("paint.begin", kind="support")
        engine("paint.tool", tool="sphere", radius=3, state=1)
        x, y = engine.project(128, 128, 20)
        engine.paint(0, x, y), engine.paint(2, x, y)
        engine("paint.end", keep=True)
        first = engine("scene")["objects"][0]["volumes"][0]
        self.assertTrue(first["supportPainted"])
        second = self.part(delta=[10, 0, 0])
        for method, arguments in (("boolean", {"operation": "difference", "volume": first["id"], "with": second["id"]}), ("fuse", {"object": self.item["id"]}),
                                  ("units", {"objects": [self.item["id"]], "unit": "inch"}), ("simplify", {"volume": first["id"], "keep": 0.9})):
            with self.subTest(method):
                scene = engine(method, **arguments)
                self.assertTrue(scene["objects"][0]["volumes"][0]["supportPainted"])
                engine("undo")

    def test_painted_parts_kilometres_apart(self):
        """So far away, numbers have no more tenths of a millimetre: their facets were cut in two without end, until the engine stopped."""
        reset()
        balls = [engine("shape.add", shape="sphere", name=str(i))["objects"][-1] for i in range(2)]
        engine("view.look", direction="top")
        time.sleep(0.35)
        engine.picture()
        engine("paint.begin", kind="support", instance=balls[1]["instances"][0]["id"])
        engine("paint.tool", tool="sphere", radius=2, state=1)
        ball = engine("scene")["objects"][1]["instances"][0]
        x, y = engine.project(*[(a + b) / 2 for a, b in zip(ball["min"][:2], ball["max"])], ball["max"][2])
        engine.paint(0, x, y), engine.paint(2, x, y)
        engine("paint.end", keep=True)
        engine("move", instances=[ball["id"]], delta=[0, 1e7, 0])
        scene = engine("merge", objects=[c["id"] for c in balls])
        self.assertTrue(any(v["supportPainted"] for v in scene["objects"][0]["volumes"]))
        with self.assertRaisesRegex(EngineError, "ten-metres"):
            engine("fuse", object=scene["objects"][0]["id"])
        self.assertEqual(len(engine("scene")["objects"][0]["volumes"]), 2)

    def test_the_painting_of_a_giant_takes_little_memory(self):
        """Read in the wrong unit, a rabbit is three metres long: its painting took six gigabytes, more than a phone has."""
        reset()
        item = engine("model.add", ready="bunny", name="Bunny")["scene"]["objects"][0]
        engine("view.look", direction="top")
        time.sleep(0.35)
        engine.picture()
        (low, high), = [(i["min"], i["max"]) for i in item["instances"]]
        engine("paint.begin", kind="fuzzy")
        engine("paint.tool", tool="sphere", radius=12, state=1)
        for part in (0.3, 0.5, 0.7):
            x, y = engine.project(*[a + (b - a) * k for a, b, k in zip(low, high, (part, 0.5, 1))])
            engine.paint(0, x, y), engine.paint(2, x, y)
        engine("paint.end", keep=True)
        engine("units", objects=[item["id"]], unit="inch")
        most = lambda: resource.getrusage(resource.RUSAGE_SELF).ru_maxrss // 1024
        before, start = most(), time.time()
        volume = engine("simplify", objects=[item["id"]], keep=0.49)["objects"][0]["volumes"][0]
        self.assertTrue(volume["fuzzyPainted"])
        self.assertLess(most() - before, 500)
        self.assertLess(time.time() - start, 20)

    def test_units(self):
        """A file says numbers, not what they are."""
        path = f"{work}/unit.stl"
        write_stl(path, box_triangles(0, 0, 0, 1, 1, 2) + box_triangles(3, 0, 0, 4, 1, 2))
        reset()
        item = engine("model.add", path=path)["scene"]["objects"][0]
        self.assertEqual(item["unit"], "inch")  # guessed: it would be tiny
        engine("split.parts", object=item["id"])
        scene = engine("units", objects=[item["id"]], unit="mm")
        self.about(self.size(scene["objects"][0]["instances"][0]), [4, 1, 2])
        self.assertEqual((scene["objects"][0]["unit"], len(scene["objects"][0]["volumes"])), ("mm", 2))
        scene = engine("units", objects=[item["id"]], unit="meter")
        self.about(self.size(scene["objects"][0]["instances"][0]), [4000, 1000, 2000])
        scene = engine("units", objects=[item["id"]], unit="inch")
        self.about(self.size(scene["objects"][0]["instances"][0]), [4 * 25.4, 25.4, 2 * 25.4])
        with self.assertRaises(EngineError):
            engine("units", objects=[item["id"]], unit="feet")

    def test_another_version_of_a_model(self):
        """The hole moved in the drawing: the rest stays in place, with what was decided for it."""
        before, after = f"{work}/before.stl", f"{work}/after.stl"
        write_stl(before, box_triangles(0, 0, 0, 20, 20, 10))
        write_stl(after, box_triangles(0, 0, 0, 20, 20, 10) + box_triangles(20, 0, 0, 30, 20, 10))
        reset()
        item = engine("model.add", path=before)["scene"]["objects"][0]
        engine("rotate", instances=[item["instances"][0]["id"]], axis=[0, 0, 1], angle=90)
        engine("object.config", object=item["id"], key="wall_loops", value=6)
        old = engine("scene")["objects"][0]["instances"][0]
        scene = engine("replace", volume=item["volumes"][0]["id"], path=after, name="Pièce v2.stl")
        new = scene["objects"][0]
        self.assertEqual((new["name"], new["config"]["wall_loops"]), ("Pièce v2", "6"))
        self.assertEqual(scene["volume"], new["volumes"][0]["id"])
        self.about(new["instances"][0]["min"], old["min"])
        self.about(self.size(new["instances"][0]), [20, 30, 10])
        # Drawn somewhere else: around the same centre.
        write_stl(after, box_triangles(500, 0, 0, 512, 12, 10))
        scene = engine("replace", volume=scene["volume"], path=after)
        self.about(self.center(scene["objects"][0]["instances"][0])[:2], self.center(new["instances"][0])[:2])
        with self.assertRaises(EngineError):
            engine("replace", volume=scene["volume"], path=f"{work}/nothing.stl")

    def test_a_file_in_place_of_a_shape_of_the_app(self):
        """A shape of the app is drawn around its own middle, a file wherever its author liked."""
        path = f"{work}/file.stl"
        write_stl(path, box_triangles(0, 0, 0, 30, 30, 30))
        old = self.item["instances"][0]
        scene = engine("replace", volume=self.item["volumes"][0]["id"], path=path, name="Pièce.stl")
        new = scene["objects"][0]["instances"][0]
        self.about(self.center(new)[:2], self.center(old)[:2])
        self.about(self.size(new), [30, 30, 30])
        # From then on the file says where.
        write_stl(path, box_triangles(0, 0, 0, 30, 30, 30) + box_triangles(30, 0, 0, 40, 30, 30))
        scene = engine("replace", volume=scene["volume"], path=path)
        self.about(scene["objects"][0]["instances"][0]["min"], new["min"])

    def test_smooth(self):
        before = self.item["volumes"][0]["triangles"]
        scene = engine("smooth", objects=[self.item["id"]])
        self.assertEqual(scene["objects"][0]["volumes"][0]["triangles"], before * 4)
        self.assertLess(self.cubic_mm(), 7000)
        path = f"{work}/hole.stl"
        write_stl(path, box_triangles(0, 0, 0, 20, 20, 20)[:-1])
        with self.assertRaisesRegex(EngineError, "repair-first"):
            engine("smooth", objects=[engine("model.add", path=path)["scene"]["objects"][-1]["id"]])

    def test_pieces_stay_where_they_were(self):
        """Also those of a part that was turned and stretched."""
        path = f"{work}/three.stl"
        write_stl(path, box_triangles(0, 0, 0, 4, 4, 4) + box_triangles(10, 0, 0, 14, 4, 4))
        reset()
        self.item = engine("model.add", path=path)["scene"]["objects"][0]
        engine("boolean", operation="union", volume=self.item["volumes"][0]["id"], **{"with": self.part(size=2, delta=[0, 20, 0])["id"]})
        first = self.part(size=6, delta=[0, 0, 30])
        whole = engine("scene")["objects"][0]["volumes"][0]
        engine("scale", volume=whole["id"], by=[2, 1, 1])
        before = self.of(engine("rotate", volume=whole["id"], axis=[0, 0, 1], angle=90), whole["id"])
        parts = [v for v in engine("split.parts", volume=whole["id"])["objects"][0]["volumes"] if v["id"] != first["id"]]
        self.assertEqual(len(parts), 3)
        self.about([min(p["min"][i] for p in parts) for i in range(3)], before["min"])
        self.about([max(p["max"][i] for p in parts) for i in range(3)], before["max"])
        engine("undo")
        # The same alone, into objects.
        scene = engine("delete", volume=first["id"])
        box = scene["objects"][0]["instances"][0]
        self.about(self.size(box), self.size(before))
        boxes = [o["instances"][0] for o in engine("split.objects", object=scene["objects"][0]["id"])["objects"]]
        self.assertEqual(len(boxes), 3)
        self.about([min(b["min"][i] for b in boxes) for i in range(2)], box["min"][:2])
        self.about([max(b["max"][i] for b in boxes) for i in range(2)], box["max"][:2])

    def test_ears_follow_the_last_part(self):
        """The part left becomes the object: its ears stay under it."""
        second = self.part(delta=[0, 0, 2])
        first = self.item["volumes"][0]["id"]
        engine("rotate", volume=first, axis=[0, 0, 1], angle=90)
        engine("move", volume=first, delta=[-9, 4, 0])
        self.assertEqual(engine("ears.auto", instance=self.instance, size=8)["objects"][0]["ears"], 4)
        item = engine("delete", volume=second["id"])["objects"][0]
        self.assertEqual(item["ears"], 4)
        engine("view.look", direction="top")
        time.sleep(0.35)
        x, y = engine.project(*item["instances"][0]["min"])
        # The finger takes it away: it is there.
        self.assertEqual(engine("ears.touch", instance=item["instances"][0]["id"], x=x, y=y, size=8)["objects"][0]["ears"], 3)

    def test_the_part_worked_on(self):
        """It is seen and touched through the others, and moves alone."""
        inside = self.part(kind="negative")
        engine("view.look", direction="front")
        time.sleep(0.35)
        plain = picture("part-none")
        spot = engine.project(128, 100, 10)
        self.assertEqual(engine.pick(*spot)["volume"], self.item["volumes"][0]["id"])
        engine("view.select", instances=[self.instance], volume=inside["id"])
        shown = picture("part-selected")
        self.assertNotEqual(plain, shown)
        self.assertEqual(engine.pick(*spot)["volume"], inside["id"])
        engine.drag(0, 0, 12)
        self.assertNotEqual(picture("part-dragged"), shown)
        self.assertEqual(engine.pick(*engine.project(128, 100, 10))["volume"], self.item["volumes"][0]["id"])
        self.assertEqual(engine.pick(*engine.project(128, 100, 25))["volume"], inside["id"])
        # A part that is gone is no longer the one worked on.
        left = engine("delete", volume=inside["id"])["objects"][0]["volumes"]
        self.assertEqual((len(left), engine.pick(*spot)["volume"]), (1, left[0]["id"]))


class Filaments(unittest.TestCase):
    """Objects name their filament by its number: it follows when another one is taken away."""

    COLORS = ["#E53935", "#43A047", "#1E88E5"]

    def setUp(self):
        reset()
        engine("filaments.set", slots=[{"preset": "Elegoo PLA @EC2", "color": color} for color in self.COLORS])

    def test_painted_and_below_the_bed(self):
        """Without bottom layers, or without top ones, the desktop stops there too."""
        item = engine("shape.add", shape="cube", size=20)["objects"][0]
        engine("drop", instances=[item["instances"][0]["id"]], auto=False)
        low = engine("move", instances=[item["instances"][0]["id"]], delta=[0, 0, -3])["objects"][0]["instances"][0]
        self.assertEqual((low["min"][2], low["max"][2]), (-3, 17))
        engine("view.look", direction="iso")
        engine("view.frame")
        picture("painted-low")
        time.sleep(0.4)
        engine("paint.begin", kind="color")
        engine("paint.tool", tool="fill", state=2, angle=30)
        spot = engine.project(128, 128, 17)
        engine.paint(0, *spot)
        engine.paint(2, *spot)
        engine("paint.end")
        self.assertEqual(engine("scene")["usedFilaments"], [1, 2])
        engine("config.set", type="print", values={"bottom_shell_layers": 0})
        self.assertEqual(len(engine("slice")["filaments"]), 2)
        engine("config.set", type="print", values={"bottom_shell_layers": 3, "top_shell_layers": 0})
        self.assertGreater(engine("slice")["time"], 0)

    def colors(self):
        return [f["color"] for f in engine("presets")["filaments"]]

    def used(self):
        scene = engine("scene")
        return [o["extruder"] for o in scene["objects"]]

    def three_cubes(self):
        for i in range(3):
            item = engine("shape.add", shape="cube", name=f"cube {i}", size=10)["objects"][-1]
            engine("extruder", objects=[item["id"]], extruder=i + 1)
        return engine("scene")["objects"]

    def test_the_next_ones_move(self):
        self.three_cubes()
        engine("config.set", type="print", values={"support_filament": 3, "support_interface_filament": 2})
        engine("layer.code", z=4, type="filament", filament=3)
        scene = engine("filament.remove", slot=1, instead=2)
        self.assertTrue(scene["presets"])
        self.assertEqual(self.colors(), [self.COLORS[0], self.COLORS[2]])
        self.assertEqual(self.used(), [1, 2, 2])
        self.assertEqual([c["filament"] for c in scene["layerCodes"]], [2])
        values = engine("config", type="print")["values"]
        self.assertEqual((values["support_filament"], values["support_interface_filament"]), ("2", "2"))
        self.assertGreater(engine("slice")["filamentChanges"], 0)

        engine("undo")
        self.assertEqual((self.colors(), self.used()), (self.COLORS, [1, 2, 3]))
        values = engine("config", type="print")["values"]
        self.assertEqual((values["support_filament"], values["support_interface_filament"]), ("3", "2"))
        engine("redo")
        self.assertEqual((self.colors(), self.used()), ([self.COLORS[0], self.COLORS[2]], [1, 2, 2]))
        engine("config.set", type="print", values={"support_filament": 0, "support_interface_filament": 0})

    def test_parts_and_paint(self):
        item = engine("model.add", path=str(CUBE))["scene"]["objects"][0]
        part = engine("shape.add", shape="cube", size=6, object=item["id"], type="part", at=[128, 128, 15])["objects"][0]["volumes"][-1]["id"]
        engine("extruder", volume=part, extruder=3)
        engine("range.put", object=item["id"], **{"from": 2, "to": 6})
        engine("paint.begin", kind="color")
        engine("paint.tool", tool="fill", state=3, angle=30)
        engine.picture()
        x, y = engine.project(128, 128, 30)
        engine.paint(0, x, y)
        engine.paint(2, x, y)
        engine("paint.end", keep=True)
        self.assertEqual(engine("scene")["usedFilaments"], [1, 3])
        scene = engine("filament.remove", slot=0)
        # What had the first one takes the next, by itself.
        self.assertEqual((scene["objects"][0]["extruder"], scene["objects"][0]["volumes"][-1]["extruder"]), (1, 2))
        self.assertEqual(scene["usedFilaments"], [1, 2])
        self.assertTrue(scene["objects"][0]["volumes"][0]["colorPainted"])
        scene = engine("filament.remove", slot=1, instead=0)
        self.assertEqual(scene["usedFilaments"], [1])
        self.assertEqual(engine("slice")["filamentChanges"], 0)

    def test_fewer_filaments_than_the_objects_use(self):
        self.three_cubes()
        engine("filaments.set", slots=[{"preset": "Elegoo PLA @EC2", "color": "#FFFFFF"}, {"preset": "Elegoo PLA @EC2", "color": "#000000"}])
        self.assertEqual(self.used(), [1, 2, 1])
        # Going back must not bring a filament that is no longer there.
        engine("undo")
        self.assertLessEqual(max(self.used()), 2)

    def test_another_nozzle_keeps_them(self):
        self.three_cubes()
        engine("printer.select", preset="Elegoo Centauri 2 0.6 nozzle")
        self.assertEqual(self.colors(), self.COLORS)
        self.assertEqual(self.used(), [1, 2, 3])
        engine("filaments.set", slots=[{"preset": "Elegoo PETG @EC2", "color": "#FFFFFF"}, {"preset": "Elegoo PLA @EC2", "color": "#000000"}])
        engine("printer.select", preset="Elegoo Neptune 4 0.4 nozzle")
        filaments = engine("presets")["filaments"]
        self.assertEqual([(f["type"], f["color"]) for f in filaments], [("PETG", "#FFFFFF"), ("PLA", "#000000")])
        self.assertNotIn("EC2", filaments[0]["preset"])

    def test_refusals(self):
        for wrong in ({"slot": 3}, {"slot": 1, "instead": 1}, {"slot": 0, "instead": 3}):
            with self.subTest(wrong), self.assertRaises(EngineError):
                engine("filament.remove", **wrong)
        engine("filaments.set", slots=[{"preset": "Elegoo PLA @EC2", "color": "#FFFFFF"}])
        with self.assertRaises(EngineError):
            engine("filament.remove", slot=0)


class Purge(unittest.TestCase):
    """What is purged between two filaments."""

    BLACK, WHITE, RED = ({"preset": "Elegoo PLA @EC2", "color": color} for color in ("#000000", "#FFFFFF", "#E53935"))

    def setUp(self):
        reset()

    def volumes(self, name="volumes"):
        return engine("flush")["nozzles"][0][name]

    def test_automatic(self):
        engine("filaments.set", slots=[self.BLACK, self.WHITE])
        state = engine("flush")
        nozzle = state["nozzles"][0]
        self.assertEqual(nozzle["volumes"], nozzle["automatic"])
        self.assertEqual((nozzle["volumes"][0][0], nozzle["multiplier"]), (0, 1))
        # Black leaves more traces in white than the other way.
        self.assertGreater(nozzle["volumes"][0][1], nozzle["volumes"][1][0] + 50)
        self.assertAlmostEqual(state["densities"][0], 1.26, delta=0.05)

    def test_by_hand(self):
        engine("filaments.set", slots=[self.BLACK, self.WHITE])
        engine("flush.set", nozzle=0, **{"from": 0}, to=1, volume=123)
        engine("flush.set", nozzle=0, multiplier=1.5)
        self.assertEqual(self.volumes()[0][1], 123)
        # Another filament comes: what was set stays.
        engine("filaments.set", slots=[self.RED, self.BLACK, self.WHITE])
        self.assertNotEqual(self.volumes(), self.volumes("automatic")) if self.volumes()[1][2] == 123 else None
        engine("filaments.set", slots=[self.BLACK, self.WHITE])
        engine("flush.set", nozzle=0, **{"from": 0}, to=1, volume=123)
        engine("filaments.set", slots=[self.BLACK, self.WHITE, self.RED])
        self.assertEqual(self.volumes()[0][1], 123)
        self.assertEqual(self.volumes()[0][2], self.volumes("automatic")[0][2])
        # The first one goes: the others move.
        engine("flush.set", nozzle=0, **{"from": 1}, to=2, volume=77)
        engine("filaments.set", slots=[self.WHITE, self.RED])
        self.assertEqual(self.volumes()[0][1], 77)
        self.assertEqual(self.volumes()[1][0], self.volumes("automatic")[1][0])
        # Another colour: what was set for the old one means nothing.
        engine("filaments.set", slots=[self.WHITE, self.BLACK])
        self.assertEqual(self.volumes(), self.volumes("automatic"))
        self.assertEqual(engine("flush")["nozzles"][0]["multiplier"], 1.5)
        engine("flush.set", automatic=True)
        self.assertEqual(engine("flush")["nozzles"][0]["multiplier"], 1)

    def test_kept_with_the_session_and_the_project(self):
        engine("filaments.set", slots=[self.BLACK, self.WHITE])
        engine("flush.set", nozzle=0, **{"from": 1}, to=0, volume=111)
        engine("flush.set", nozzle=0, multiplier=0.8)
        engine("model.add", path=str(CUBE))
        session = engine("session")
        engine("project.save", path=f"{work}/purge.3mf")
        for again in (lambda: engine("session.restore", **session), lambda: engine("project.open", path=f"{work}/purge.3mf")):
            engine("filaments.set", slots=[self.RED])
            again()
            nozzle = engine("flush")["nozzles"][0]
            self.assertEqual((nozzle["volumes"][1][0], nozzle["multiplier"]), (111, 0.8))

    def test_less_is_wasted(self):
        engine("filaments.set", slots=[self.BLACK, self.WHITE])
        item = engine("model.add", path=str(CUBE))["scene"]["objects"][0]
        engine("shape.add", shape="cube", size=10, object=item["id"], type="part", at=[128, 128, 15])
        part = engine("scene")["objects"][0]["volumes"][-1]["id"]
        engine("move", volume=part, delta=[14, 14, 12])
        engine("extruder", volume=part, extruder=2)
        wasted = lambda: sum(f["flushed"] for f in engine("slice")["filaments"])
        before = wasted()
        engine("flush.set", nozzle=0, multiplier=0.5)
        self.assertLess(wasted(), before * 0.7)

    def two_colours(self):
        """A cube with a white block inside, two colours at each layer."""
        engine("filaments.set", slots=[self.BLACK, self.WHITE])
        engine("flush.set", automatic=True)
        item = engine("shape.add", shape="cube", size=40)["objects"][0]
        engine("shape.add", shape="cube", size=12, object=item["id"], type="part", at=[128, 128, 6])
        part = engine("scene")["objects"][0]["volumes"][-1]["id"]
        engine("extruder", volume=part, extruder=2)
        return item["id"]

    @staticmethod
    def thrown(result):
        return sum(f["flushed"] + f["tower"] for f in result["filaments"])

    def test_the_infill_takes_the_purge(self):
        """What is tried is what is applied, and the plate stays as it is until then."""
        self.two_colours()
        before = engine("slice")
        state = engine("flush")
        same = engine("advice.try", sameSupports=True)
        self.assertAlmostEqual(self.thrown(same), self.thrown(before), delta=0.05)
        self.assertAlmostEqual(same["time"], before["time"], delta=2)
        inside = engine("advice.try", values={"flush_into_infill": True}, sameSupports=True)
        less = engine("advice.try", values={"flush_into_infill": True}, purge=0.7, sameSupports=True)
        self.assertLess(self.thrown(inside), self.thrown(before) - 1)
        self.assertLess(self.thrown(less), self.thrown(inside) * 0.8)
        self.assertEqual(engine("flush"), state)
        self.assertTrue(engine("scene")["plates"][0]["result"]["fresh"])
        undo = engine("scene")["undo"]
        engine("advice.apply", values={"flush_into_infill": True}, purge=0.7)
        self.assertEqual(engine("flush")["nozzles"][0]["multiplier"], 0.7)
        self.assertAlmostEqual(self.thrown(engine("slice")), self.thrown(less), delta=0.05)
        scene = engine("undo")
        self.assertTrue(scene["presets"])
        self.assertEqual((engine("flush"), engine("scene")["undo"]), (state, undo))
        self.assertAlmostEqual(self.thrown(engine("slice")), self.thrown(before), delta=0.05)

    def test_one_object_after_the_other(self):
        engine("filaments.set", slots=[self.BLACK, self.WHITE])
        first = engine("shape.add", shape="cube", size=20)["objects"][0]["id"]
        second = engine("shape.add", shape="cube", size=20)["objects"][-1]["id"]
        engine("extruder", objects=[second], extruder=2)
        before = engine("slice")
        self.assertGreater(before["filamentChanges"], 50)
        apart = engine("advice.try", oneByOne=True, sameSupports=True)
        self.assertLessEqual(apart["filamentChanges"], 2)
        self.assertLess(self.thrown(apart), self.thrown(before) / 10)
        engine("advice.apply", oneByOne=True)
        self.assertEqual(engine("slice")["filamentChanges"], apart["filamentChanges"])
        engine("undo")
        self.assertEqual(engine("slice")["filamentChanges"], before["filamentChanges"])
        # Alone, or with no room between them, there is no other way to print.
        engine("shape.add", shape="cube", size=200)
        with self.assertRaises(EngineError):
            engine("advice.try", oneByOne=True, sameSupports=True)
        reset()
        engine("shape.add", shape="cube", size=20)
        with self.assertRaises(EngineError):
            engine("advice.try", oneByOne=True, sameSupports=True)

    def test_refusals(self):
        engine("filaments.set", slots=[self.BLACK, self.WHITE])
        for wrong in ({"from": 0, "to": 0, "volume": 100}, {"from": 0, "to": 2, "volume": 100}, {"from": 0, "to": 1, "volume": 0},
                      {"from": 0, "to": 1, "volume": 50000}, {"multiplier": 0}, {"multiplier": 4}, {"nozzle": 1, "multiplier": 1}):
            with self.subTest(wrong), self.assertRaises(EngineError):
                engine("flush.set", **wrong)


class Ranges(unittest.TestCase):
    """Settings of an object between two heights."""

    def setUp(self):
        reset()
        self.item = engine("model.add", path=str(CUBE))["scene"]["objects"][0]["id"]

    def put(self, start, end, **more):
        return engine("range.put", object=self.item, **{"from": start}, to=end, **more)["objects"][0]["ranges"]

    def layers(self):
        engine("slice")
        engine("gcode.save", path=f"{work}/ranges.gcode")
        return [float(z) for z in re.findall(r"^; ?Z_HEIGHT: ?([\d.]+)|^;Z:([\d.]+)", pathlib.Path(f"{work}/ranges.gcode").read_text(), re.M) for z in z if z]

    def test_place(self):
        self.assertEqual([(r["from"], r["to"]) for r in self.put(0, 2)], [(0, 2)])
        self.assertEqual([(r["from"], r["to"]) for r in self.put(1, 9)], [(0, 2), (2, 9)])  # stops where another one starts
        self.assertEqual([(r["from"], r["to"]) for r in self.put(20, 80)][-1], (20, 30))  # and at the top
        engine("object.config", object=self.item, range=1, key="wall_loops", value=5)
        moved = self.put(10, 12.5, range=1)
        self.assertEqual([(r["from"], r["to"], r["config"]) for r in moved][1], (10, 12.5, {"wall_loops": "5"}))
        with self.assertRaises(EngineError):
            self.put(0.5, 1.5)
        with self.assertRaises(EngineError):
            self.put(5, 5)
        left = engine("range.delete", object=self.item, range=0)["objects"][0]["ranges"]
        self.assertEqual([r["from"] for r in left], [10, 20])
        self.assertEqual(len(engine("undo")["objects"][0]["ranges"]), 3)
        with self.assertRaises(EngineError):
            engine("range.delete", object=self.item, range=7)

    def test_layers(self):
        self.put(10, 15)
        engine("object.config", object=self.item, range=0, key="layer_height", value=0.1)
        heights = self.layers()
        steps = lambda low, high: {round(b - a, 2) for a, b in zip(heights, heights[1:]) if a >= low and b <= high}
        self.assertEqual((steps(1, 9.9), steps(10.2, 14.9), steps(15.2, 29)), ({0.2}, {0.1}, {0.2}))
        for wrong in (0.01, 0.5):
            with self.assertRaisesRegex(EngineError, r"0\.08 - 0\.28 mm"):
                engine("object.config", object=self.item, range=0, key="layer_height", value=wrong)
        # Without a height of its own, a range has the one of the plate.
        engine("object.config", object=self.item, range=0, key="layer_height", value=None)
        engine("config.set", type="print", values={"layer_height": 0.16})
        heights = self.layers()
        self.assertEqual(steps(1, 29), {0.16})

    def test_one_way_to_vary_the_layers(self):
        """Heights along the whole object and heights of a range: the last one asked for wins, and says so."""
        self.put(10, 15)
        engine("layers.adaptive", object=self.item)
        scene = engine("object.config", object=self.item, range=0, key="layer_height", value=0.12)
        self.assertEqual(scene["note"], "layers-lost")
        self.assertIsNone(engine("object.config", object=self.item, range=0, key="wall_loops", value=4).get("note"))
        scene = engine("layers.adaptive", object=self.item)
        self.assertEqual(scene["note"], "heights-lost")
        self.assertEqual(scene["objects"][0]["ranges"][0]["config"], {"wall_loops": "4"})  # only the height goes
        self.assertIsNone(engine("layers.adaptive", object=self.item).get("note"))
        self.assertEqual(engine("undo")["objects"][0]["ranges"][0]["config"], {"wall_loops": "4"})
        self.assertEqual(engine("undo")["objects"][0]["ranges"][0]["config"], {"wall_loops": "4", "layer_height": "0.12"})

    def test_in_a_project(self):
        self.put(5, 10)
        self.put(20, 25)
        engine("object.config", object=self.item, range=0, key="sparse_infill_density", value="60%")
        engine("object.config", object=self.item, range=1, key="layer_height", value=0.12)
        before = engine("scene")["objects"][0]["ranges"]
        engine("project.save", path=f"{work}/ranges.3mf")
        # The desktop needs the height of the layers of each range.
        with zipfile.ZipFile(f"{work}/ranges.3mf") as archive:
            text = archive.read("Metadata/layer_config_ranges.xml").decode()
        self.assertEqual(re.findall(r'opt_key="layer_height">([\d.]+)<', text), ["0.2", "0.12"])
        self.assertEqual(engine("scene")["objects"][0]["ranges"], before)
        again = engine("project.open", path=f"{work}/ranges.3mf")["scene"]["objects"][0]["ranges"]
        self.assertEqual(again, before)

    def test_shown(self):
        engine("view.look", direction="front")
        time.sleep(0.35)
        plain = picture("range-off")
        engine("view.band", object=self.item, **{"from": 10}, to=20)
        band = picture("range-on")
        x, y = (int(v) for v in engine.project(128, 113, 15))
        at = lambda pixels, y: pixels[(y * 900 + x) * 4:(y * 900 + x) * 4 + 3]
        self.assertEqual(at(plain, y), at(band, y))
        below = int(engine.project(128, 113, 5)[1])
        self.assertNotEqual(at(plain, below), at(band, below))
        engine("view.band")
        self.assertEqual(picture("range-end"), plain)


class Ears(unittest.TestCase):
    """Discs that hold the corners of an object."""

    def setUp(self):
        reset()
        item = engine("model.add", path=str(CUBE))["scene"]["objects"][0]
        self.item, self.instance = item["id"], item["instances"][0]["id"]

    def brim(self):
        engine("slice")
        engine("gcode.save", path=f"{work}/ears.gcode")
        text = pathlib.Path(f"{work}/ears.gcode").read_text()
        found, on = [], False
        for line in text.splitlines():
            if line.startswith((";TYPE:", "; FEATURE:")):
                on = "Brim" in line
            elif on and (move := re.match(r"G1 X([\d.-]+) Y([\d.-]+).* E[\d.]", line)):
                found.append((float(move[1]), float(move[2])))
        return found

    def test_automatic(self):
        size = engine("ears")["size"]
        self.assertEqual(size, 8)
        item = engine("ears.auto", instance=self.instance, size=size)["objects"][0]
        self.assertEqual((item["ears"], item["config"]["brim_type"]), (4, "painted"))
        around = self.brim()
        corners = [(x, y) for x in (113, 143) for y in (113, 143)]
        for x, y in around:
            self.assertLess(min(math.dist((x, y), c) for c in corners), 4.5)
        for c in corners:
            self.assertGreater(sum(math.dist(p, c) < 4.5 for p in around), 5)
        self.assertEqual(engine("undo")["objects"][0]["ears"], 0)
        engine("redo")
        item = engine("ears.clear", object=self.item)["objects"][0]
        self.assertEqual((item["ears"], "brim_type" in item["config"]), (0, False))

    def test_a_round_object_has_no_corner(self):
        engine("clear")
        item = engine("shape.add", shape="cylinder", size=20)["objects"][0]["instances"][0]["id"]
        with self.assertRaisesRegex(EngineError, "no-corner"):
            engine("ears.auto", instance=item, size=8)
        self.assertEqual(engine("scene")["undo"], "Add shape")

    def test_by_finger(self):
        engine("view.look", direction="top")
        engine("view.ears", instance=self.instance)
        time.sleep(0.35)
        engine.picture()

        def touch(x, y, z=0):
            px, py = engine.project(x, y, z)
            reply = engine("ears.touch", instance=self.instance, x=px, y=py, size=10)
            return reply["objects"][0]["ears"] if reply["changed"] else None

        self.assertEqual(touch(128, 142, 30), 1)  # the middle of an edge, seen on the top of the cube
        self.assertEqual(touch(116, 114, 30), 2)  # goes to the corner nearby
        self.assertIsNone(touch(60, 60))  # far away
        around = self.brim()
        self.assertGreater(sum(math.dist(p, (128, 143)) < 5.2 for p in around), 5)
        self.assertGreater(sum(math.dist(p, (113, 113)) < 5.2 for p in around), 5)
        picture("ears")
        self.assertEqual(touch(112, 112), 1)  # the finger on it takes it away
        self.assertEqual(engine("ears.size", object=self.item, size=20)["objects"][0]["ears"], 1)
        with self.assertRaises(EngineError):
            engine("ears.size", object=self.item, size=100)
        engine("view.ears")

    def test_turned(self):
        engine("ears.auto", instance=self.instance, size=8)
        turned = engine("rotate", instances=[self.instance], axis=[0, 0, 1], angle=45)
        self.assertEqual((turned["objects"][0]["ears"], turned.get("note")), (4, None))
        around = self.brim()
        self.assertGreater(sum(math.dist(p, (128, 128 + 15 * 2 ** 0.5)) < 4.2 for p in around), 5)
        turned = engine("rotate", instances=[self.instance], axis=[1, 0, 0], angle=180)
        self.assertEqual((turned["objects"][0]["ears"], turned["note"]), (0, "ears-lost"))
        self.assertNotIn("brim_type", turned["objects"][0]["config"])

    def test_assembled(self):
        engine("ears.auto", instance=self.instance, size=8)
        other = engine("model.add", path=str(TSHAPE))["objects"][0]
        engine("merge", objects=[self.item, other])
        scene = engine("scene")
        self.assertEqual((len(scene["objects"]), scene["objects"][0]["ears"]), (1, 4))
        self.assertGreater(len(self.brim()), 20)


class Measuring(unittest.TestCase):
    """What a finger touches, and what is between two touches."""

    def setUp(self):
        reset()
        engine("view.look", direction="iso")

    def look(self, direction="iso"):
        engine("view.look", direction=direction)
        engine("view.frame")
        time.sleep(0.35)
        engine.picture()

    def touch(self, x, y, z, dx=0, dy=0, **more):
        """At a point of the plate, some pixels beside."""
        px, py = engine.project(x, y, z)
        return engine("measure.touch", x=px + dx, y=py + dy, **more)

    def one(self, touch):
        return engine("measure", touches=[touch])["features"][0]

    def test_a_cube(self):
        engine("model.add", path=str(CUBE))  # 30 mm, in the middle: 113 to 143
        self.look()
        corner = self.touch(143, 113, 30, dx=3, dy=2)
        self.assertEqual(corner["kind"], "corner")
        self.assertLess(math.dist(self.one(corner)["point"], (143, 113, 30)), 1e-3)
        edge = self.touch(128, 113, 30, dy=6)
        self.assertEqual(edge["kind"], "edge")
        self.assertAlmostEqual(self.one(edge)["length"], 30, places=3)
        top = self.touch(128, 128, 30)
        self.assertEqual(top["kind"], "face")
        face = self.one(top)
        self.assertAlmostEqual(face["area"], 900, places=1)
        self.assertAlmostEqual(face["slope"], 0, places=2)
        side = self.touch(128, 113, 15)
        self.assertEqual(side["kind"], "face")
        self.assertAlmostEqual(self.one(side)["slope"], 90, places=2)

        between = engine("measure", touches=[top, side])
        self.assertAlmostEqual(between["angle"], 90, places=2)
        self.assertEqual(between["touches"], [top, side])
        self.assertNotIn("distance", between)
        between = engine("measure", touches=[corner, self.touch(113, 113, 0)])
        self.assertAlmostEqual(between["distance"], math.hypot(30, 30), places=2)
        self.assertEqual([round(v, 2) for v in between["delta"]], [30, 0, 30])
        # From a corner to the line of an edge, then to a plane.
        between = engine("measure", touches=[self.touch(113, 113, 0), top])
        self.assertAlmostEqual(between["distance"], 30, places=3)
        engine("measure", touches=[])

    def test_a_hole(self):
        """The diameter from its edge or from its wall, and from one hole to the next."""
        item = engine("model.add", path=str(CUBE))["scene"]["objects"][0]
        for x in (-7, 8):
            scene = engine("shape.add", object=item["id"], shape="cylinder", size=6, type="negative")
            scene = engine("scale", volume=scene["volume"], by=[1, 1, 10])
            volume = [v for v in scene["objects"][0]["volumes"] if v["type"] == "negative"][-1]["id"]
            engine("move", volume=volume, delta=[x, 0, 0])
        engine("fuse", object=item["id"])
        self.look()
        rim = self.touch(121, 125, 30, dy=2)
        self.assertEqual(rim["kind"], "circle")
        about = self.one(rim)
        self.assertAlmostEqual(about["diameter"], 6, places=2)
        self.assertLess(math.dist(about["center"], (121, 128, 30)), 0.02)
        other = self.touch(136, 125, 30)
        between = engine("measure", touches=[rim, other])
        self.assertAlmostEqual(between["distance"], 15, places=2)
        self.assertAlmostEqual(between["axes"], 15, places=2)
        picture("measure-holes")

    def test_a_round_wall(self):
        engine("shape.add", shape="cylinder", size=20)
        self.look()
        wall = self.touch(128, 118, 8)
        self.assertEqual(wall["kind"], "wall")
        about = self.one(wall)
        self.assertAlmostEqual(about["diameter"], 20, places=2)
        self.assertFalse(about["hollow"])
        self.assertLess(math.dist(about["center"][:2], (128, 128)), 0.01)
        picture("measure-wall")
        # Stretched, it is no longer round: nothing pretends it is.
        scene = engine("scene")["objects"][0]["instances"][0]["id"]
        engine("scale", instances=[scene], by=[2, 1, 1])
        self.look()
        self.assertEqual(self.touch(128, 118, 8)["kind"], "point")

    def test_a_ball(self):
        engine("shape.add", shape="sphere", size=20)
        self.look()
        ball = self.touch(128, 118, 10)
        self.assertEqual(ball["kind"], "ball")
        about = self.one(ball)
        self.assertAlmostEqual(about["diameter"], 20, places=3)
        self.assertLess(math.dist(about["center"], (128, 128, 10)), 0.001)
        picture("measure-ball")

    def test_what_moves(self):
        """The marks follow the object, and a wanted size comes from a scale."""
        item = engine("model.add", path=str(CUBE))["scene"]["objects"][0]["instances"][0]["id"]
        self.look()
        edge = self.touch(128, 113, 30)
        engine("measure", touches=[edge])
        engine("rotate", instances=[item], axis=[0, 0, 1], angle=30)
        engine("scale", instances=[item], by=[0.5, 0.5, 0.5])
        self.assertAlmostEqual(self.one(edge)["length"], 15, places=3)
        picture("measure-moved")
        # Touched twice, it is one thing.
        self.assertEqual(engine("measure", touches=[edge, edge])["touches"], [edge])
        engine("delete", instances=[item])
        gone = engine("measure", touches=[edge])
        self.assertEqual((gone["features"], gone["touches"]), ([], []))

    def test_very_point(self):
        engine("shape.add", shape="torus", size=20)
        self.look()
        self.assertEqual(self.touch(128, 116, 3)["kind"], "point")
        engine("clear")
        engine("model.add", path=str(CUBE))
        self.look()
        free = self.touch(143, 113, 30, dx=-9, dy=4, free=True)
        self.assertEqual(free["kind"], "point")
        self.assertGreater(math.dist(self.one(free)["point"], (143, 113, 30)), 0.05)
        self.assertIsNone(engine("measure.touch", x=5, y=5))


class Order(unittest.TestCase):
    def setUp(self):
        reset()

    def names(self, scene):
        return [o["name"] for o in scene["objects"]]

    def test_order(self):
        for shape in ("cube", "cone", "sphere"):
            scene = engine("shape.add", shape=shape, size=15)
        self.assertEqual(self.names(engine("order", object=scene["objects"][2]["id"], to=0)), ["sphere", "cube", "cone"])
        self.assertEqual(self.names(engine("undo")), ["cube", "cone", "sphere"])
        # One after the other: in this order.
        engine("config.set", type="print", values={"print_sequence": "by object"}, answers=[True] * 3)
        scene = engine("arrange", distance=5)

        def printed():
            engine("slice")
            engine("gcode.save", path=f"{work}/order.gcode")
            boxes = {o["name"]: (o["instances"][0]["min"], o["instances"][0]["max"]) for o in engine("scene")["objects"]}
            order = []
            for x, y in re.findall(r"^G1 X([\d.-]+) Y([\d.-]+) .*E[\d.]", pathlib.Path(f"{work}/order.gcode").read_text(), re.M):
                for name, (low, high) in boxes.items():
                    if low[0] <= float(x) <= high[0] and low[1] <= float(y) <= high[1] and name not in order[-1:]:
                        order.append(name)
            return order

        self.assertEqual(printed(), ["cube", "cone", "sphere"])
        engine("order", object=scene["objects"][0]["id"], to=2)
        self.assertEqual(printed(), ["cone", "sphere", "cube"])
        with self.assertRaises(EngineError):
            engine("order", object=scene["objects"][0]["id"], to=3)

    def test_separate_copies(self):
        item = engine("shape.add", shape="cube", size=10)["objects"][0]
        engine("shape.add", shape="cone", size=10)
        before = engine("duplicate", objects=[item["id"]], copies=2)
        places = [i["offset"] for i in before["objects"][0]["instances"]]
        scene = engine("separate", object=item["id"])
        self.assertEqual(self.names(scene), ["cube", "cube 2", "cube 3", "cone"])
        self.assertEqual([o["instances"][0]["offset"] for o in scene["objects"][:3]], places)
        self.assertEqual({len(o["instances"]) for o in scene["objects"]}, {1})
        # Each one has its own settings now.
        scene = engine("object.config", object=scene["objects"][1]["id"], key="wall_loops", value=4)
        self.assertEqual(["wall_loops" in o["config"] for o in scene["objects"]], [False, True, False, False])


class Calibration(unittest.TestCase):
    """The test prints change one thing along their height, and nothing in the settings of the user."""

    def setUp(self):
        reset()

    def start(self, kind, **arguments):
        scene = engine("calibration.start", kind=kind, name="Test", **arguments)
        self.assertEqual({i["state"] for o in scene["objects"] for i in o["instances"]}, {"inside"})
        self.assertEqual(scene["calibration"]["kind"], kind)
        return scene

    def gcode(self):
        """Each line with the height of its layer."""
        engine("slice")
        path = f"{work}/calibration.gcode"
        engine("gcode.save", path=path)
        z = 0
        for line in pathlib.Path(path).read_text().splitlines():
            if line.startswith(";Z:"):
                z = float(line[3:])
            elif line.startswith("; filament end gcode") or line.startswith("; EXECUTABLE_BLOCK_END"):
                break
            yield z, line.strip()

    def height(self, scene):
        return max(i["max"][2] for o in scene["objects"] for i in o["instances"])

    def assertPresetsUntouched(self):
        state = engine("presets")
        for kind in ("printer", "print", "filament"):
            self.assertEqual(engine("config", type=kind)["saved"], {}, kind)
        return state

    def test_temperature(self):
        scene = self.start("temperature", start=230, end=190)
        self.assertAlmostEqual(self.height(scene), 90, delta=0.01)
        engine("view.frame")
        picture("calibration-temperature")
        seen = {}
        for z, line in self.gcode():
            if (found := re.match(r"M10[49] S(\d+)", line)) and z > 0.3:
                seen[z] = int(found[1])
        self.assertEqual(sorted(set(seen.values())), list(range(190, 235, 5)))
        for z, degrees in seen.items():
            self.assertAlmostEqual(degrees, 230 - 5 * math.floor(z / 10), delta=5 if min(z % 10, 10 - z % 10) < 0.5 else 0)
        self.assertPresetsUntouched()

    def test_pressure(self):
        scene = self.start("pressure", start=0, end=0.06, step=0.002)
        self.assertAlmostEqual(self.height(scene), 31, delta=0.01)
        seen = {}
        for z, line in self.gcode():
            if (found := re.match(r"(?:SET_PRESSURE_ADVANCE ADVANCE=|M900 K)([\d.]+)", line)) and z > 0.3:
                seen[z] = float(found[1])
        self.assertGreater(len(seen), 100)
        for z, value in seen.items():
            self.assertAlmostEqual(value, 0.002 * math.floor(z + 1e-4), delta=0.0021 if abs(z - round(z)) < 0.01 else 1e-4)
        self.assertPresetsUntouched()

    def test_retraction(self):
        scene = self.start("retraction", start=0.2, end=2, step=0.1)
        self.assertAlmostEqual(self.height(scene), 19.4, delta=0.01)
        picture("calibration-retraction")
        seen = {}
        for z, line in self.gcode():
            if (found := re.match(r"G1 (?:X\S+ Y\S+ )?E-([\d.]+)", line)) and z > 1:
                seen.setdefault(math.floor(z - 0.4 + 1e-4), set()).add(float(found[1]))
        for step in range(1, 18):
            self.assertLessEqual(max(seen[step]), 0.2 + 0.1 * step + 1e-3, (step, seen[step]))
        self.assertGreater(max(seen[17]), 5 * max(seen[1]) * 0.9)

    def test_volumetric(self):
        scene = self.start("volumetric", start=5, end=20, step=0.5)
        self.assertAlmostEqual(self.height(scene), 32, delta=0.01)
        seen, speed, spot = {}, 0, None
        for z, line in self.gcode():
            if not line.startswith("G1 "):
                continue
            values = {word[0]: float(word[1:]) for word in line.split(";")[0].split()[1:]}
            speed = values.get("F", speed)
            here = (values["X"], values["Y"]) if "X" in values and "Y" in values else None
            if spot and here and values.get("E", 0) > 0 and 3 < z < 31:
                length = math.dist(spot, here)
                if length > 5:  # millimetres of 1.75 filament in a second
                    seen.setdefault(round(values.get("Z", z), 1), []).append(values["E"] * math.pi * 1.75**2 / 4 / (length / (speed / 60)))
            spot = here or spot
        self.assertGreater(len(seen), 50)
        for z, flows in seen.items():
            # The speed is a whole number, for the theoretical section of the line.
            self.assertAlmostEqual(max(flows) / (5 + 0.5 * z), 1, delta=0.05)

    def test_flow(self):
        for fine in (False, True):
            scene = self.start("flow", fine=fine)
            picture(f"calibration-flow-{fine}")
            test = scene["calibration"]
            self.assertEqual(len(scene["objects"]), len(test["modifiers"]))
            self.assertAlmostEqual(self.height(scene), 2, delta=0.01)
            self.assertAlmostEqual(min(test["modifiers"]), -max(test["modifiers"]), delta=0.02)
            for item in scene["objects"]:
                modifier = float(item["name"].split()[-1])
                self.assertAlmostEqual(float(item["config"]["print_flow_ratio"]), 1 + modifier / test["flow"], places=3)
        result = engine("slice")
        self.assertEqual(result["layers"], 10)
        self.assertPresetsUntouched()

    def along(self, pattern, above=0.3):
        """What a command says on each layer."""
        seen = {}
        for z, line in self.gcode():
            if (found := re.search(pattern, line)) and z > above:
                seen[z] = float(found[1])
        return seen

    def test_speed(self):
        scene = self.start("vfa", start=40, end=200, step=20)
        self.assertAlmostEqual(self.height(scene), 45, delta=0.01)
        picture("calibration-vfa")
        fastest, printing = {}, False
        for z, line in self.gcode():
            if line.startswith(";TYPE:"):
                printing = line == ";TYPE:Outer wall"
            if printing and 1 < z < 44.5 and (found := re.match(r"G1 F(\d+)$", line)):
                fastest[z] = int(found[1]) / 60
        self.assertGreater(len(fastest), 8)
        for z, speed in fastest.items():
            self.assertAlmostEqual(speed, 40 + 20 * math.floor(z / 5 + 1e-6), delta=20.1 if min(z % 5, 5 - z % 5) < 0.21 else 0.6)
        self.assertEqual({round(v) for v in fastest.values()}, set(range(40, 201, 20)))
        self.assertPresetsUntouched()

    def test_frequency(self):
        choices = engine("calibration.choices")
        self.assertIn("MZV", choices["shapers"])
        self.assertEqual(choices["corners"]["unit"], "mm/s")
        scene = self.start("frequency", start=15, end=110, shaper="MZV")
        self.assertAlmostEqual(self.height(scene), 60, delta=0.01)
        picture("calibration-frequency")
        seen = self.along(r"^SET_INPUT_SHAPER SHAPER_FREQ_X=([\d.]+) SHAPER_FREQ_Y=\1$", above=0.5)
        self.assertGreater(len(seen), 200)
        for z, value in seen.items():
            self.assertAlmostEqual(value, 15 + 95 * z / 60, delta=0.7)
        text = "\n".join(line for z, line in self.gcode())
        for line in ("SET_INPUT_SHAPER SHAPER_TYPE=MZV", "SET_VELOCITY_LIMIT MINIMUM_CRUISE_RATIO=0", "SET_VELOCITY_LIMIT ACCEL=20000"):
            self.assertIn(line, text)
        self.assertPresetsUntouched()
        # One range for each direction, on the smaller tower.
        self.start("frequency", start=20, end=60, startY=30, endY=90, model="fast", shaper="EI")
        along_x, along_y = self.along(r"SHAPER_FREQ_X=([\d.]+)$", 30), self.along(r"SHAPER_FREQ_Y=([\d.]+)$", 30)
        self.assertAlmostEqual(max(along_x.values()), 60, delta=0.3)
        self.assertAlmostEqual(max(along_y.values()), 90, delta=0.3)

    def test_damping(self):
        self.start("damping", start=0, end=0.4, x=42, y=38, shaper="ZV")
        seen = self.along(r"^SET_INPUT_SHAPER DAMPING_RATIO_X=([\d.]+) DAMPING_RATIO_Y=\1$", above=0.5)
        self.assertGreater(len(seen), 200)
        for z, value in seen.items():
            self.assertAlmostEqual(value, 0.4 * z / 60, delta=0.004)
        text = "\n".join(line for z, line in self.gcode())
        self.assertIn("SET_INPUT_SHAPER SHAPER_TYPE=ZV SHAPER_FREQ_X=42.00", text)
        self.assertIn("SET_INPUT_SHAPER SHAPER_TYPE=ZV SHAPER_FREQ_Y=38.00", text)

    def test_cornering(self):
        for model, height in (("ringing", 60), ("corners", 100)):
            scene = self.start("cornering", start=1, end=15, model=model)
            self.assertAlmostEqual(self.height(scene), height, delta=0.01)
            picture(f"calibration-cornering-{model}")
            seen = self.along(r"^SET_VELOCITY_LIMIT SQUARE_CORNER_VELOCITY=([\d.]+)", above=0.5)
            self.assertGreater(len(seen), 150)
            for z, value in seen.items():
                self.assertAlmostEqual(value, 1 + 14 * z / height, delta=0.12)
        self.assertPresetsUntouched()

    def test_pressure_lines(self):
        self.start("pressure", way="line", start=0, end=0.1, step=0.002)
        values = [float(found[1]) for z, line in self.gcode() if (found := re.match(r"SET_PRESSURE_ADVANCE ADVANCE=([\d.]+)", line))]
        for i in range(51):
            self.assertIn(round(0.002 * i, 4), values)
        engine("preview.show", on=True)
        picture("calibration-lines")
        engine("preview.show", on=False)
        self.assertPresetsUntouched()

    def test_pressure_pattern(self):
        scene = self.start("pressure", way="pattern", start=0, end=0.08, step=0.005)
        self.assertEqual(scene["layerCodes"], [])
        lines = [line for z, line in self.gcode()]
        values = [float(found[1]) for line in lines if (found := re.match(r"SET_PRESSURE_ADVANCE ADVANCE=([\d.]+)", line))]
        for i in range(17):
            # Once on each layer.
            self.assertGreaterEqual(values.count(round(0.005 * i, 4)), 4)
        self.assertEqual(sum(line.startswith("; start pressure advance pattern") for line in lines), 4)
        engine("preview.show", on=True)
        picture("calibration-pattern")
        engine("preview.show", on=False)
        self.assertPresetsUntouched()

        def left():
            points, inside = [], False
            for z, line in self.gcode():
                if "pressure advance pattern for layer" in line:
                    inside = line.startswith("; start")
                elif inside and (found := re.match(r"G1 X([\d.]+) Y[\d.]+ E", line)):
                    points.append(float(found[1]))
            return min(points), max(points)

        # It goes where its block goes, but not off the plate.
        before, instance = left(), scene["objects"][0]["instances"][0]["id"]
        self.assertAlmostEqual(sum(before) / 2, 128, delta=8)
        engine("move", instances=[instance], delta=[-15, 0, 0])
        after = left()
        self.assertAlmostEqual(after[0], before[0] - 15, delta=0.01)
        engine("move", instances=[instance], delta=[115, 0, 0])
        with self.assertRaises(EngineError):
            engine("slice")

    def test_other_nozzles(self):
        for nozzle in ("0.2", "0.8"):
            engine("printer.select", preset=f"Elegoo Centauri 2 {nozzle} nozzle")
            scene = self.start("temperature", start=220, end=200)
            self.assertAlmostEqual(self.height(scene), 50 * float(nozzle) / 0.4, delta=0.02)
            engine("slice")
            self.start("flow", fine=False)
            engine("slice")

    def test_follows_its_object(self):
        self.start("temperature", start=220, end=200)
        engine("project.save", path=f"{work}/tower.3mf")
        scene = self.start("pressure", start=0, end=0.02, step=0.002)
        scene = engine("undo")
        self.assertEqual((scene["calibration"]["kind"], scene["calibration"]["end"]), ("temperature", 200))
        self.assertIsNone(engine("undo")["calibration"])
        self.assertEqual(engine("redo")["calibration"]["kind"], "temperature")
        engine("clear")
        self.assertIsNone(engine("shape.add", shape="cube")["calibration"])
        # The object is kept in a project with what it is for.
        scene = engine("project.open", path=f"{work}/tower.3mf", settings=False)["scene"]
        self.assertEqual(scene["calibration"]["start"], 220)
        self.assertTrue(any(line.startswith("M104 S205") for z, line in self.gcode() if z > 5))

    def test_refusals(self):
        for arguments in (
            dict(kind="temperature", start=200, end=200),
            dict(kind="temperature", start=600, end=200),
            dict(kind="pressure", start=0, end=1, step=0.002),
            dict(kind="retraction", start=1, end=0.5, step=0.1),
            dict(kind="volumetric", start=5, end=20, step=0.01),
            dict(kind="vfa", start=5, end=200, step=10),
            dict(kind="vfa", start=40, end=400, step=1),
            dict(kind="frequency", start=100, end=20),
            dict(kind="frequency", start=20, end=100, shaper="Jelly"),
            dict(kind="frequency", start=20, end=100, model="corners"),
            dict(kind="damping", start=0, end=0.4),
            dict(kind="cornering", start=1, end=400),
            dict(kind="pressure", start=0, end=0.1, step=0.002, way="guess"),
            dict(kind="pressure", start=0, end=0.2, step=0.002, way="line"),
            dict(kind="pressure", start=0, end=0.4, step=0.002, way="pattern"),
            dict(kind="other"),
        ):
            with self.assertRaises(EngineError, msg=str(arguments)):
                engine("calibration.start", **arguments)
        self.assertEqual(engine("scene")["objects"], [])


@unittest.skipUnless(os.environ.get("ELEGOO_SLICER"), "ELEGOO_SLICER is not set")
class Afresh(unittest.TestCase):
    """What was sliced before changes nothing: the desktop keeps some distances of its first supports until it is closed."""

    SCRIPT = """
import hashlib, re, sys
from engine import Engine
e = Engine(*sys.argv[1:5])
for kind in sys.argv[5:]:
    e("clear")
    e("shape.add", shape="sphere", size=40)
    for key, value in {"enable_support": True, "support_type": kind}.items():
        e("config.set", type="print", values={key: value}, answers=[True] * 3)
    e("slice")
    e("gcode.save", path=sys.argv[4] + "/afresh.gcode")
moves = [line.split(";")[0] for line in open(sys.argv[4] + "/afresh.gcode") if re.match("G[0-9]", line)]
print(">>", len(moves), hashlib.md5("".join(moves).encode()).hexdigest())
e.close()
"""

    def last_of(self, name, *kinds):
        folders = [f"{work}/afresh-{name}-{kind}" for kind in ("data", "temp")]
        for folder in folders:
            os.makedirs(folder, exist_ok=True)
        done = subprocess.run([sys.executable, "-c", self.SCRIPT, LIBRARY, RESOURCES, *folders, *kinds],
                              capture_output=True, text=True, cwd=pathlib.Path(__file__).parent, timeout=300)
        self.assertEqual(done.returncode, 0, done.stderr[-2000:])
        return re.search(r"^>> (.*)$", done.stdout, re.M)[1]

    def test_supports_after_others(self):
        alone = self.last_of("alone", "tree(auto)")
        self.assertGreater(int(alone.split()[0]), 1000)
        self.assertEqual(self.last_of("after", "normal(auto)", "tree(auto)"), alone)


class SameAsDesktop(unittest.TestCase):
    """The moves must be the ones of the official ElegooSlicer, for the same model at the same place."""

    def compare(self, name, model, printer=None, slots=None, prepare=None, reopen=False, **settings):
        reset()
        if printer:
            engine("printer.select", preset=printer)
        if slots:
            engine("filaments.set", slots=slots)
        item = engine("model.add", path=str(model))["scene"]["objects"][0]
        for key, value in settings.items():
            reply = engine("config.set", type="print", values={key: value}, answers=[True] * 3)
            self.assertNotIn("question", reply)
        if prepare:
            prepare(item)
        project, output = f"{work}/same.3mf", f"{work}/official"
        engine("project.save", path=project)
        if reopen:
            self.assertTrue(engine("project.open", path=project)["settings"])
        engine("slice")
        self.desktop(project, output)
        self.same(name, f"{output}/plate_1.gcode")

    def desktop(self, project, output):
        home = os.environ["ELEGOO_SLICER"]
        shutil.rmtree(output, ignore_errors=True)
        os.makedirs(output)
        env = dict(os.environ, LD_LIBRARY_PATH=f"{home}/bin:{home}/lib:{home}/usr/lib")
        # Its tree supports depend on the number of threads: as many as the engine, which leaves one core to the interface.
        cores = f"0-{max(os.cpu_count() - 1, 1) - 1}"
        done = subprocess.run(["taskset", "-c", cores, "xvfb-run", "-a", f"{home}/bin/elegoo-slicer", "--slice", "0", "--outputdir", output, project],
                              env=env, capture_output=True, text=True, timeout=300)
        self.assertEqual(done.returncode, 0, done.stdout[-2000:] + done.stderr[-2000:])

    def same(self, name, desktop):
        path = f"{work}/ours.gcode"
        engine("gcode.save", path=path)
        ours, official = normalized(pathlib.Path(path).read_text()), normalized(pathlib.Path(desktop).read_text())
        if OUTPUT:
            pathlib.Path(f"{OUTPUT}/ours-{name}.gcode").write_text("\n".join(ours))
            pathlib.Path(f"{OUTPUT}/official-{name}.gcode").write_text("\n".join(official))
        moves = lambda lines: [line.split(";")[0].strip() for line in lines if re.match(r"[GMT]\d", line)]
        a, b = moves(ours), moves(official)
        self.assertGreater(len(a), 1000)
        different = sum(x != y for x, y in zip(a, b)) + abs(len(a) - len(b))
        self.assertEqual(different, 0, f"{different} of {len(b)} commands differ")

    def test_cube(self):
        self.compare("cube", CUBE)

    def test_automatic_supports(self):
        self.compare("supports", TSHAPE, enable_support=True)

    def test_tree_supports(self):
        self.compare("tree", TSHAPE, enable_support=True, support_type="tree(auto)")

    # Not fuzzy skin: it is random, so two official runs differ as well.
    def test_surface_settings(self):
        self.compare("surface", CUBE, layer_height=0.12, wall_generator="classic", ironing_type="top", sparse_infill_pattern="gyroid",
                     sparse_infill_density="25%", brim_type="outer_only", seam_position="back")

    def test_spiral_vase(self):
        self.compare("vase", CUBE, spiral_mode=True)

    def test_other_printer_and_filament(self):
        self.compare("neptune", TSHAPE, printer="Elegoo Neptune 4 Pro 0.4 nozzle")

    def test_several_objects(self):
        def prepare(item):
            engine("model.add", path=str(TSHAPE))
            engine("duplicate", objects=[item["id"]], copies=2)
            engine("rotate", instances=[item["instances"][0]["id"]], axis=[0, 0, 1], angle=30)
            engine("arrange", distance=8)
            engine("object.config", object=item["id"], key="wall_loops", value=4)
            engine("layers.adaptive", object=item["id"], quality=0.5)
        # Layer heights are rounded in the project file, which is what the official application reads.
        self.compare("several", CUBE, prepare=prepare, reopen=True)

    def test_height_ranges_and_ears(self):
        def prepare(item):
            engine("range.put", object=item["id"], **{"from": 4}, to=9)
            engine("range.put", object=item["id"], **{"from": 12}, to=20)
            engine("object.config", object=item["id"], range=0, key="layer_height", value=0.12)
            engine("object.config", object=item["id"], range=1, key="sparse_infill_density", value="60%")
            engine("object.config", object=item["id"], range=1, key="wall_loops", value=4)
            engine("ears.auto", instance=item["instances"][0]["id"], size=8)
        self.compare("ranges", CUBE, prepare=prepare)

    def test_one_object_after_the_other(self):
        def prepare(item):
            engine("shape.add", shape="cone", size=20)
            scene = engine("shape.add", shape="cylinder", size=16)
            engine("order", object=scene["objects"][2]["id"], to=0)
            engine("arrange", distance=5)
        self.compare("order", CUBE, prepare=prepare, print_sequence="by object")

    def test_several_plates(self):
        """Each plate with its own settings, its own filaments and its own prime tower."""
        reset()
        engine("filaments.set", slots=Plates.TWO)
        engine("model.add", path=str(CUBE))
        engine("shape.add", shape="cone", size=30)
        engine("plate.config", plate=0, key="print_sequence", value="by object")
        engine("arrange", distance=5)
        engine("plate.add")
        item = engine("model.add", path=str(CUBE))["scene"]["objects"][0]
        engine("shape.add", shape="cube", size=12, object=item["id"], type="part", at=[128, 128, 15])
        part = engine("scene")["objects"][0]["volumes"][-1]["id"]
        engine("move", volume=part, delta=[15, 0, 0])
        engine("extruder", volume=part, extruder=2)
        engine("tower.move", x=40, y=60)
        engine("plate.config", plate=1, key="first_layer_print_sequence", value=[2, 1])
        engine("plate.add")
        engine("model.add", path=str(TSHAPE))
        engine("plate.config", plate=2, key="spiral_mode", value=True)
        # The desktop starts each loop from the corner nearest to its first plate: the same as here on its first row only,
        # which has three plates when there are five.
        for size in (10, 12):
            engine("plate.add")
            engine("shape.add", shape="cube", size=size)
        project, output = f"{work}/plates.3mf", f"{work}/official-plates"
        engine("project.save", path=project)
        self.desktop(project, output)
        for plate in range(3):
            engine("plate.select", plate=plate)
            engine("slice")
            self.same(f"plate-{plate + 1}", f"{output}/plate_{plate + 1}.gcode")

    def test_purge_by_hand(self):
        def prepare(item):
            engine("shape.add", shape="cube", size=12, object=item["id"], type="part", at=[128, 128, 15])
            part = engine("scene")["objects"][0]["volumes"][-1]["id"]
            engine("move", volume=part, delta=[15, 0, 0])
            engine("extruder", volume=part, extruder=2)
            engine("flush.set", nozzle=0, **{"from": 0}, to=1, volume=150)
            engine("flush.set", nozzle=0, multiplier=0.7)
        self.compare("purge", CUBE, slots=[{"preset": "Elegoo PLA @EC2", "color": "#000000"}, {"preset": "Elegoo PLA @EC2", "color": "#FFFFFF"}], prepare=prepare)

    def test_two_colors(self):
        def prepare(item):
            engine("view.look", direction="top")
            time.sleep(0.35)
            engine.picture()
            engine("paint.begin", kind="color")
            engine("paint.tool", tool="sphere", radius=6, state=2)
            x, y = engine.project(128, 128, 30)
            self.assertTrue(engine.paint(0, x, y))
            engine.paint(2, x, y)
            engine("paint.end")
        self.compare("two-colors", CUBE, slots=[{"preset": "Elegoo PLA @EC2", "color": "#E53935"}, {"preset": "Elegoo PLA Matte @EC2", "color": "#FFFFFF"}],
                     prepare=prepare)


if __name__ == "__main__":
    unittest.main()

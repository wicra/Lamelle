"""Anything, in any order: looks for what makes the engine crash, hang, or lose something.

    SLICER_ENGINE_LIB=… SLICER_RESOURCES=… python3 monkey.py [first seed] [seeds] [steps] [together]

Each seed is a process of its own that calls the engine at random, as a hurried user would. What is looked for:
- a crash, or a call that takes more than two minutes;
- an error that says nothing to the user (of the C++ library or of the JSON one);
- a refused action that changed something all the same;
- an action that « undo » does not take back.
Prints the seed and its last calls. A seed always gives the same calls again.
"""
import collections
import concurrent.futures
import json
import os
import pathlib
import random
import re
import shutil
import subprocess
import sys
import tempfile
import time

from engine import Engine, EngineError

# What the libraries say, not the app.
FOREIGN = re.compile(r"json\.exception|_M_|std::|basic_string|bad_|optional|unordered_map|\bat\(\)|vector|stoi|stod|assert|map::", re.I)
# Without a step to undo, or that undo things themselves.
NO_STEP = {"slice", "undo", "redo", "scene", "result", "config", "presets", "printers", "session", "advice", "advice.try", "measure", "measure.touch", "memory", "gcode.save",
           "export.stl", "project.save", "preview.show", "preview.info", "preview.mode", "preview.toggle", "preview.gcode", "view.look", "view.select", "view.cut", "view.ears", "view.band",
           "view.theme", "view.segments", "cut.groove", "cut.points", "cut.touch", "flush", "layout", "definitions", "plates.pictures", "emboss.of", "config.set", "print.select",
           "printer.select", "project.open", "paint.tool", "paint.undo", "paint.redo", "paint.overhangs", "paint.clear", "plate.select", "calibration.choices", "profiles", "filaments.set",
           "session.restore", "plate.set", "preset.discard", "filament.remove", "calibration.start", "clear", "file.plates", "view.frame", "view.snapshot", "language", "flush.set"}
SHAPES = ["cube", "cylinder", "sphere", "cone", "pyramid", "torus", "wedge", "nothing like it"]
READY = ["benchy", "cat", "bunny"]
FILAMENTS = ["Elegoo PLA @EC2", "Elegoo PETG @EC2", "Elegoo PLA Matte @EC2"]
PRINTS = ["0.20mm Standard @Elegoo C2 0.4 nozzle", "0.12mm Fine @Elegoo C2 0.4 nozzle", "0.28mm Extra Draft @Elegoo C2 0.4 nozzle"]


class Monkey:
    def __init__(self, seed, folder):
        self.random = random.Random(seed)
        self.folder = folder
        self.engine = Engine(os.environ["SLICER_ENGINE_LIB"], os.environ["SLICER_RESOURCES"], f"{folder}/data", f"{folder}/temp")
        self.log = open(f"{folder}/calls.txt", "w")
        self.found = open(f"{folder}/found.txt", "w")
        self.engine("printer.select", preset="Elegoo Centauri 2 0.4 nozzle")
        self.engine.lib.sc_view_resize(self.engine.handle, 400, 600)
        self.keys = {type: [d for d in self.engine("definitions", type=type) if not d.get("readonly")] for type in ("print", "filament", "printer")}
        self.shown = self.engine("scene")
        self.painting = False
        self.actions = [getattr(self, name) for name in dir(self) if name.startswith("do_")]

    # ---- What there is to choose from

    def some(self, *choices): return self.random.choice(choices)
    def number(self, low, high): return round(self.random.uniform(low, high), 2)
    def wild(self, low, high):
        """Usually sensible, sometimes not."""
        return self.some(0, -1, 1e-9, 1e7) if self.random.random() < 0.08 else self.number(low, high)

    def object(self): return self.random.choice(self.shown["objects"]) if self.shown["objects"] else {"id": 999999, "instances": [], "volumes": [], "ranges": []}
    def ids(self, item, key): return self.random.choice(item[key])["id"] if item.get(key) else 888888
    def instance(self): return self.ids(self.object(), "instances")
    def volume(self): return self.ids(self.object(), "volumes")
    def axis(self): return self.some([1, 0, 0], [0, 1, 0], [0, 0, 1], [0.6, 0, 0.8])
    def target(self): return self.some({"instances": [self.instance()]}, {"volume": self.volume()}, {"instances": [i["id"] for i in self.object()["instances"]]})
    def several(self): return [o["id"] for o in self.random.sample(self.shown["objects"], min(len(self.shown["objects"]), self.random.randint(1, 3)))]
    def plate(self): return self.random.randint(0, len(self.shown.get("plates") or [0]))

    def value(self, definition):
        if self.random.random() < 0.1: return self.some(None, "", "x", -5, 1e9, [], True)
        if definition.get("choices"): one = self.random.choice(definition["choices"])[0]
        elif definition["type"] == "bool": one = self.some(True, False)
        elif definition["type"] == "int": one = self.random.randint(int(max(definition.get("min", 0), 0)), int(min(definition.get("max", 8), 12)) if definition.get("max", 8) >= 0 else 8)
        elif definition["type"] in ("float", "percent", "floatOrPercent"): one = round(self.random.uniform(max(definition.get("min", 0), 0), min(definition.get("max", 60), 60)), 2)
        else: one = self.some("", "0x0", "1", "#112233", "G1 X1")
        return one

    # ---- Calls

    def call(self, method, **arguments):
        self.log.write(json.dumps([method, arguments]) + "\n")
        self.log.flush()
        start = time.perf_counter()
        try:
            return self.engine(method, **arguments)
        except EngineError as error:
            if FOREIGN.search(str(error)): self.report(f"says « {error} »", method, arguments)
            raise
        finally:
            if (spent := time.perf_counter() - start) > 60: self.report(f"took {spent:.0f} s", method, arguments)

    def view(self, name, *arguments):
        self.log.write(json.dumps([name, arguments]) + "\n")
        self.log.flush()
        return getattr(self.engine.lib, name)(self.engine.handle, *arguments)

    def report(self, what, method, arguments):
        self.found.write(f"{method} {json.dumps(arguments)[:300]} {what}\n")
        self.found.flush()

    @staticmethod
    def plain(scene):
        """What undo has to bring back."""
        def clean(value):
            if isinstance(value, dict): return {k: clean(v) for k, v in value.items() if k not in ("id", "revision", "note", "result", "undo", "redo", "canUndo", "canRedo", "notes", "volume", "instance")}
            if isinstance(value, list): return [clean(v) for v in value]
            return round(value, 3) + 0. if isinstance(value, float) else value
        return clean({key: scene.get(key) for key in ("objects", "plates", "layerCodes", "tower")})

    def edit(self, method, **arguments):
        before = self.plain(self.call("scene"))
        try:
            self.call(method, **arguments)
        except EngineError as error:
            if method not in NO_STEP and (now := self.plain(self.call("scene"))) != before:
                self.report(f"was refused (« {error} »), but changed something: {self.difference(before, now)}", method, arguments)
            return
        after = self.plain(self.call("scene"))
        if method not in NO_STEP and not self.painting and after != before and self.random.random() < 0.3:
            back = self.plain(self.call("undo"))
            if back != before: self.report(f"is not undone: {self.difference(before, back)}", method, arguments)
            again = self.plain(self.call("redo"))
            if again != after: self.report(f"is not done again: {self.difference(after, again)}", method, arguments)

    def difference(self, a, b, path=""):
        if type(a) is not type(b): return f"{path}: {str(a)[:80]} / {str(b)[:80]}"
        if isinstance(a, dict):
            for key in a.keys() | b.keys():
                if a.get(key) != b.get(key): return self.difference(a.get(key), b.get(key), f"{path}.{key}")
        if isinstance(a, list):
            if len(a) != len(b): return f"{path}: {len(a)} / {len(b)} items"
            for i, (x, y) in enumerate(zip(a, b)):
                if x != y: return self.difference(x, y, f"{path}[{i}]")
        return f"{path}: {str(a)[:80]} / {str(b)[:80]}"

    # ---- What a user does. The more often a name is here, the more often it happens.

    def do_shape(self):
        if len(self.shown["objects"]) < 5: self.edit("shape.add", shape=self.random.choice(SHAPES), size=[self.wild(3, 60) for _ in range(3)])
    def do_part(self):
        self.edit("shape.add", object=self.object()["id"], shape=self.random.choice(SHAPES), type=self.some("part", "negative", "modifier", "blocker", "enforcer", "support_blocker"), size=[self.wild(2, 30) for _ in range(3)])
    def do_ready(self):
        if len(self.shown["objects"]) < 3: self.edit("model.add", ready=self.random.choice(READY), name=self.some("Pièce", "", "é/\\:*"))
    def do_move(self): self.edit("move", **self.target(), delta=[self.wild(-150, 150), self.wild(-150, 150), self.wild(-10, 10)])
    def do_rotate(self): self.edit("rotate", **self.target(), axis=self.axis(), angle=self.wild(-180, 180))
    def do_scale(self): self.edit("scale", **self.target(), by=self.some([self.wild(0.2, 3)] * 3, [self.wild(0.2, 3) for _ in range(3)]))
    def do_mirror(self): self.edit("mirror", **self.target(), axis=self.random.randint(0, 3))
    def do_place(self): self.edit(self.some("reset", "fit", "drop", "orient"), instances=[self.instance()])
    def do_layflat(self): self.edit("layflat", instance=self.instance(), normal=self.axis())
    def do_copies(self):
        if sum(len(o["instances"]) for o in self.shown["objects"]) < 12: self.edit("duplicate", objects=self.several(), copies=self.random.randint(0, 3))
    def do_delete(self): self.edit("delete", **self.some({"objects": self.several()}, {"volume": self.volume()}, {"instances": [self.instance()]}))
    def do_arrange(self): self.edit(self.some("arrange", "plates.arrange"), distance=self.wild(1, 20))
    def do_history(self): self.edit(self.some("undo", "undo", "redo"))
    def do_type(self): self.edit("volume.type", volume=self.volume(), type=self.some("part", "negative", "modifier", "blocker", "enforcer"))
    def do_extruder(self): self.edit("extruder", **self.some({"objects": self.several()}, {"volume": self.volume()}), extruder=self.random.randint(0, 3))
    def do_split(self): self.edit(self.some("split.objects", "split.parts", "fuse", "separate"), object=self.object()["id"])
    def do_merge(self): self.edit("merge", objects=self.several())
    def do_boolean(self): self.edit("boolean", operation=self.some("union", "difference", "intersection"), volume=self.volume(), **{"with": self.volume()})
    def do_mesh(self): self.edit(self.some("simplify", "smooth", "repair"), objects=self.several(), **({"keep": self.wild(0.05, 1)}))
    def do_units(self): self.edit("units", objects=self.several(), unit=self.some("inch", "meter"))
    def do_order(self): self.edit("order", object=self.object()["id"], to=self.random.randint(-1, 5))
    def do_printable(self): self.edit("printable", instances=[self.instance()], value=self.some(True, False))
    def do_own_setting(self):
        item = self.object()
        definition = self.random.choice([d for d in self.keys["print"] if d.get("scope")] if self.random.random() < 0.9 else self.keys["print"])
        target = self.some({"object": item["id"]}, {"volume": self.ids(item, "volumes")}, {"object": item["id"], "range": self.random.randint(0, 2)})
        self.edit("object.config", **target, key=definition["key"], value=self.value(definition))
    do_own_setting_again = do_own_setting
    def do_same_settings(self): self.edit("object.settings", objects=self.several(), **self.some({}, {"from": self.object()["id"]}))
    def do_range(self):
        start = self.wild(0, 30)
        self.edit("range.put", object=self.object()["id"], **{"from": start}, to=start + self.wild(1, 20), **self.some({}, {}, {"range": self.random.randint(0, 2)}))
    def do_range_height(self): self.edit("object.config", object=self.object()["id"], range=self.random.randint(0, 2), key="layer_height", value=self.some(None, self.wild(0.08, 0.28)))
    def do_range_delete(self): self.edit("range.delete", object=self.object()["id"], range=self.random.randint(0, 2))
    def do_layers(self): self.edit("layers.adaptive", object=self.object()["id"], **self.some({}, {"off": True}, {"quality": self.wild(0, 1), "smooth": self.random.randint(0, 9)}))
    def do_code(self): self.edit("layer.code", z=self.wild(0.2, 30), type=self.some("pause", "filament", "code", None), filament=self.random.randint(0, 3), text=self.some("", "M117 x", "\n\n"))
    def do_ears(self): item = self.object(); self.edit(self.some("ears.auto", "ears.auto", "ears.clear"), object=item["id"], instance=self.ids(item, "instances"), size=self.wild(2, 20))
    def do_ears_touch(self): self.edit("ears.touch", instance=self.instance(), x=self.number(0, 400), y=self.number(0, 600), size=self.wild(2, 20))
    def do_cut(self):
        where = {"instance": self.instance(), "axis": self.random.randint(0, 2), "at": self.wild(0, 140), "turn": self.some(0, 30), "tilt": self.some(0, 10)}
        if self.random.random() < 0.3: where["groove"] = {"width": self.wild(2, 20), "depth": self.wild(1, 8), "gap": self.wild(0, 0.4)}
        self.call("view.cut", **where)
        if self.random.random() < 0.6: self.edit("cut", **where, keepUpper=self.some(True, False), keepLower=self.some(True, True, False))
        self.call("view.cut")
    def do_text(self): self.edit("emboss", instance=self.some(self.object()["id"], self.instance()), text=self.some("Ici", "", "ÉÀ\n2", "  "), size=self.wild(3, 30), depth=self.wild(0.2, 4),
                                 point=[self.number(100, 150), self.number(100, 150), self.number(0, 30)], normal=self.axis())
    def do_plate(self):
        if len(self.shown.get("plates") or []) < 4 or self.random.random() < 0.3:
            self.edit(self.some("plate.add", "plate.duplicate", "plate.delete", "plate.lock", "plate.order", "plate.rename"), plate=self.plate(), to=self.plate(), locked=self.some(True, False), name=self.some("A", "", "é/"))
    def do_plate_select(self): self.edit("plate.select", plate=self.plate())
    def do_plate_move(self): self.edit("plate.move", instances=[self.instance()], plate=self.plate())
    def do_plate_config(self):
        key, value = self.some(("spiral_mode", True), ("print_sequence", "by object"), ("curr_bed_type", "Textured PEI Plate"), ("first_layer_print_sequence", [2, 1]))
        self.edit("plate.config", plate=self.plate(), key=key, value=self.some(None, value, value))
    def do_setting(self):
        type = self.some("print", "print", "print", "filament", "printer")
        definition = self.random.choice(self.keys[type])
        self.edit("config.set", type=type, values={definition["key"]: self.value(definition)})
    do_setting_again = do_setting
    def do_discard(self): self.edit("preset.discard", type=self.some("print", "print", "filament", "printer"))
    def do_filaments(self): self.edit("filaments.set", slots=[{"preset": self.random.choice(FILAMENTS), "color": self.some("#112233", "#FFFFFF")} for _ in range(self.random.randint(1, 4))])
    def do_filament_remove(self): self.edit("filament.remove", slot=self.random.randint(0, 2), instead=self.random.randint(0, 2))
    def do_print(self): self.edit("print.select", preset=self.random.choice(PRINTS))
    def do_printer(self):
        if self.random.random() < 0.2:
            self.edit("printer.select", preset=self.some("Elegoo Neptune 4 (Pro) 0.4 nozzle", "Elegoo Centauri 2 0.4 nozzle", "Elegoo Centauri 2 0.4 nozzle"))
    def do_paint(self):
        self.call("paint.begin", instance=self.instance(), kind=self.some("support", "seam", "color", "fuzzy"))
        self.painting = True
        try:
            for _ in range(self.random.randint(1, 3)):
                self.call("paint.tool", tool=self.some("circle", "sphere", "fill", "height"), radius=self.wild(1, 15), state=self.random.randint(0, 3))
                x, y = self.number(100, 300), self.number(200, 400)
                for phase in (0, 1, 1, 2): self.view("sc_view_paint", phase, x + phase * 20, y)
                if self.random.random() < 0.3: self.edit(self.some("paint.undo", "paint.redo", "paint.clear", "paint.overhangs"), angle=45, state=1)
        finally:
            self.painting = False
            self.call("paint.end", **self.some({"keep": True}, {}, {"keep": False}))
    def do_look(self): self.edit("view.look", direction=self.some("iso", "top", "front", "left", "bottom"))
    def do_fingers(self):
        for _ in range(4): self.view("sc_view_gesture", self.random.randint(0, 2), self.number(0.5, 20), self.number(-20, 20), self.number(0, 400))
        self.engine.picture(400, 600)
        self.view("sc_view_handles", self.random.randint(0, 3), 2.)
    def do_select(self): self.edit("view.select", instances=[self.instance()])
    def do_measure(self):
        for _ in range(2): self.edit("measure.touch", x=self.number(0, 400), y=self.number(0, 600))
    def do_advice(self): self.edit("advice", object=self.object()["id"], glance=self.some(True, False))
    def do_advice_apply(self): self.edit("advice.apply", objects=self.several(), values=self.some({}, {"enable_support": True}), turns=self.some([], [{"object": self.object()["id"], "up": self.axis()}]), bridges=self.some(True, False))
    def do_session(self): self.edit("session")
    def do_memory(self): self.edit("memory", trim=True)
    def do_project(self):
        path = f"{self.folder}/monkey.3mf"
        if not self.shown["objects"] or any(plate.get("file") for plate in self.shown["plates"]): return
        self.call("project.save", path=path)
        before = self.plain(self.call("scene"))
        if self.random.random() < 0.3:
            self.call("project.open", path=path)
            after = self.plain(self.call("plate.select", plate=self.shown["plate"]))
            for key in ("objects", "layerCodes"):
                if len(after[key]) != len(before[key]): self.report(f"lost {key}: {before[key]}", "project.open", {})
    def do_slice(self):
        if sum(v.get("triangles", 0) for o in self.shown["objects"] for v in o["volumes"]) > 300000: return
        self.edit("slice", mixed=True)
        self.edit("result")
        if self.random.random() < 0.6:
            info = self.call("preview.info")
            if not info: return  # refused: nothing was sliced
            layers = len(info["layers"])
            self.call("preview.show", on=True)
            for _ in range(3):
                self.view("sc_view_layers", *sorted((self.random.randint(0, max(layers - 1, 0)), self.random.randint(0, max(layers - 1, 0)))))
                self.edit("view.segments", most=self.some(0, 30000, 150000))
                self.edit("preview.mode", type=self.random.randint(0, 14))
                self.engine.picture(400, 600)
            self.edit("preview.gcode", line=self.random.randint(0, 9999), count=20)
            self.call("preview.show", on=False)

    def run(self, steps):
        for _ in range(steps):
            try:
                self.random.choice(self.actions)()
            except EngineError:
                pass
            self.shown = self.call("scene")


def one(seed, steps):
    folder = pathlib.Path(tempfile.mkdtemp(prefix=f"monkey-{seed}-"))
    try:
        with open(folder / "output.txt", "w") as output:
            try:
                code = subprocess.run([sys.executable, "-X", "faulthandler", __file__, "--one", str(seed), str(steps), str(folder)], stdout=output, stderr=output, timeout=900).returncode
            except subprocess.TimeoutExpired:
                code = "too long"
        calls = (folder / "calls.txt").read_text().splitlines()
        found = (folder / "found.txt").read_text().splitlines()
        if code: found.append(f"ended with {code}: " + " | ".join((folder / "output.txt").read_text().strip().splitlines()[-1:])[:300] + "\n    " + "\n    ".join(c[:400] for c in calls[-6:]))
        return seed, collections.Counter(json.loads(call)[0] for call in calls if call.endswith("]")), found
    finally:
        shutil.rmtree(folder, ignore_errors=True)


def main():
    if sys.argv[1:2] == ["--one"]:
        Monkey(int(sys.argv[2]), sys.argv[4]).run(int(sys.argv[3]))
        sys.stdout.flush()
        os._exit(0)
    if missing := [name for name in ("SLICER_ENGINE_LIB", "SLICER_RESOURCES") if name not in os.environ]: sys.exit(f"{missing[0]} is not set")
    first, seeds, steps, together = [int(v) for v in sys.argv[1:5]] + [1, 8, 200, 2][len(sys.argv) - 1:]
    total, bad = collections.Counter(), 0
    with concurrent.futures.ThreadPoolExecutor(together) as pool:
        for seed, calls, found in pool.map(one, range(first, first + seeds), [steps] * seeds):
            total += calls
            bad += bool(found)
            for line in found: print(f"seed {seed}: {line}", flush=True)
    print(f"{seeds} seeds, {sum(total.values())} calls of {len(total)} functions, {bad} seeds with something to look at")
    sys.exit(bad > 0)


if __name__ == "__main__":
    main()

# SPDX-License-Identifier: Apache-2.0
"""Tests for the Blender render path helpers that run without Blender (tools/render-blender/mgrender)."""
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import struct
import sys
import tempfile
import types
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "render-blender"))

import render_variants  # noqa: E402
from mgrender import busyguard, faststart, frames, presets  # noqa: E402
from mgrender import manifest as mf  # noqa: E402

FPS = 24


def make_glb(times, angles, extra_animation=False, child=True, value_count=None, channels=None, roots=None,
             gltf_edit=None):
    """One parent node turning about +Y (glTF up) with an optional child offset along +X.

    `value_count` overrides the rotation accessor's count, `channels` the animation's channel list and `roots` the scene's
    root nodes; `gltf_edit(gltf)` changes the glTF JSON before it is packed (ordinary malformed exports for the
    checker's bounds).
    """
    tbytes = struct.pack(f"<{len(times)}f", *times)
    rbytes = b"".join(struct.pack("<4f", 0.0, math.sin(a / 2), 0.0, math.cos(a / 2)) for a in angles)
    binary = tbytes + rbytes
    nodes = [{"name": "gear", "children": [1] if child else []}]
    if child:
        nodes.append({"name": "tooth_marker", "translation": [1.0, 0.0, 0.0]})
    anim = {"name": "mechanism", "samplers": [{"input": 0, "output": 1, "interpolation": "LINEAR"}],
            "channels": channels or [{"sampler": 0, "target": {"node": 0, "path": "rotation"}}]}
    gltf = {
        "asset": {"version": "2.0"},
        "scene": 0, "scenes": [{"nodes": roots or [0]}], "nodes": nodes,
        "buffers": [{"byteLength": len(binary)}],
        "bufferViews": [{"buffer": 0, "byteOffset": 0, "byteLength": len(tbytes)},
                        {"buffer": 0, "byteOffset": len(tbytes), "byteLength": len(rbytes)}],
        "accessors": [{"bufferView": 0, "componentType": 5126, "count": len(times), "type": "SCALAR",
                       "min": [min(times)], "max": [max(times)]},
                      {"bufferView": 1, "componentType": 5126, "count": value_count or len(angles), "type": "VEC4"}],
        "animations": [anim] + ([dict(anim, name="other")] if extra_animation else []),
    }
    if gltf_edit:
        gltf_edit(gltf)
    js = json.dumps(gltf).encode()
    js += b" " * (-len(js) % 4)
    binary += b"\0" * (-len(binary) % 4)
    body = struct.pack("<II", len(js), 0x4E4F534A) + js + struct.pack("<II", len(binary), 0x004E4942) + binary
    return struct.pack("<III", 0x46546C67, 2, 12 + len(body)) + body


class ExportFixture:
    def __init__(self, tmp, frames=5, **glb_kwargs):
        self.dir = Path(tmp)
        times = [f / FPS for f in range(frames)]
        angles = [math.radians(10 * f) for f in range(frames)]
        self.glb = self.dir / "scene.glb"
        self.glb.write_bytes(make_glb(times, angles, **glb_kwargs))
        self.manifest = {
            "format": mf.FORMAT,
            "engine": {"name": "MartyGraphics", "commit": "a" * 40},
            "scene": {"id": "unit-gear"},
            "glb": {"file": "scene.glb", "sha256": hashlib.sha256(self.glb.read_bytes()).hexdigest()},
            "fps": FPS, "frameCount": frames,
            "parts": [{"name": "gear"}],
        }
        self.write()

    def write(self):
        self.path = self.dir / "scene.manifest.json"
        self.path.write_text(json.dumps(self.manifest))
        return str(self.path)


class RenderArgsTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # The entry point imports Blender modules, but parse_args does not use them.
        modules = {"bpy": mock.Mock(), "mathutils": mock.Mock()}
        with mock.patch.dict(sys.modules, modules):
            import render
        cls.render = render

    def test_turntable_refuses_non_auto_cameras(self):
        for camera in ("export", "hero"):
            with self.subTest(camera=camera):
                with self.assertRaisesRegex(self.render.Refused, "requires an automatic camera") as error:
                    self.render.parse_args(["scene.json", "out", "--turntable", "--camera", camera])
                self.assertEqual(error.exception.code, 2)

    def test_alpha_refuses_shadow_backdrop(self):
        with self.assertRaisesRegex(self.render.Refused, "without a shadow catcher") as error:
            self.render.parse_args(["scene.json", "out", "--alpha", "--backdrop", "shadow"])
        self.assertEqual(error.exception.code, 2)

    def test_alpha_refuses_nvenc(self):
        with self.assertRaisesRegex(self.render.Refused, "cannot be combined with --nvenc") as error:
            self.render.parse_args(["scene.json", "out", "--alpha", "--nvenc"])
        self.assertEqual(error.exception.code, 2)

    def test_alpha_sets_no_backdrop(self):
        self.assertEqual(self.render.parse_args(["scene.json", "out", "--alpha"])["backdrop"], "none")

    def snapshot(self, checked, frame_count):
        """What Blender shows when it matches the export: {frame: {object name: world matrix}}."""
        nodes = checked["gltf"]["nodes"]
        return {f: {nodes[i]["name"]: mf.to_blender(m) for i, m in
                    mf.world_matrices(checked["gltf"], checked["animation"], f / FPS).items()}
                for f in range(frame_count)}

    def test_motion_check_refuses_nonfinite_blender_matrices(self):
        objects = [types.SimpleNamespace(name=n, type="MESH") for n in ("gear", "tooth_marker")]
        with tempfile.TemporaryDirectory() as tmp:
            checked = mf.verify(ExportFixture(tmp, frames=3).write())
        self.assertTrue(self.render.compare_with_gltf(checked, self.snapshot(checked, 3), objects)["pass"])
        for bad in (math.nan, math.inf):
            with self.subTest(bad=bad):
                snap = self.snapshot(checked, 3)
                snap[1]["gear"][0][1] = bad
                with self.assertRaisesRegex(self.render.Refused, "motion error of 'gear' at frame 1") as error:
                    self.render.compare_with_gltf(checked, snap, objects)
                self.assertEqual(error.exception.code, 4)
                # The snapshot itself refuses too: the look-dev check compares two snapshots with max().
                gear = types.SimpleNamespace(name="gear", matrix_world=snap[1]["gear"])
                with self.assertRaisesRegex(self.render.Refused, "world matrix of 'gear' at frame 1 is not finite"):
                    self.render.blender_snapshot(mock.Mock(), [gear], [1])

    def test_bounds_check_refuses_nonfinite_bounds(self):
        def bounds_error(top, corner):
            gltf = {"nodes": [{"name": "gear", "mesh": 0}],
                    "meshes": [{"primitives": [{"attributes": {"POSITION": 0}}]}],
                    "accessors": [{"min": [0, 0, 0], "max": [0, top, 0]}]}
            gear = types.SimpleNamespace(name="gear", type="MESH", bound_box=[(0, 0, 0), (0, 0, corner)])
            with mock.patch.object(self.render, "Vector", tuple):
                return self.render.compare_bounds({"gltf": gltf}, [gear])

        self.assertEqual(bounds_error(1, 1), 0)
        for top, corner, message in ((math.nan, 0, "glTF POSITION min/max of 'gear'"),
                                     (0, math.nan, "Blender bounds of 'gear'")):
            with self.subTest(message), self.assertRaisesRegex(self.render.Refused, message):
                bounds_error(top, corner)


class RenderVariantsTests(unittest.TestCase):
    def test_commands_use_nvenc_for_opaque_aspects_and_alpha_for_portrait_master(self):
        with tempfile.TemporaryDirectory() as tmp:
            fixture = ExportFixture(tmp)
            out = Path(tmp) / "out"
            argv = ["render_variants.py", str(fixture.path), str(out), "--blender", "test-blender",
                    "--ffmpeg", "test-ffmpeg", "--preset", "hero", "--samples", "8", "--busy-wait", "30",
                    "--turntable", "--alpha", "--resume", "--no-motion-blur"]
            probe = subprocess.CompletedProcess([], 0, " V....D h264_nvenc NVIDIA H.264")
            success = subprocess.CompletedProcess([], 0)
            with mock.patch.object(sys, "argv", argv), mock.patch.object(
                    subprocess, "run", side_effect=[probe, success, success, success, success]) as run:
                self.assertEqual(render_variants.main(), 0)

            render = Path(render_variants.__file__).with_name("render.py").resolve()
            prefix = ["test-blender", "-b", "--factory-startup", "-P", str(render), "--",
                      str(fixture.path.resolve())]
            options = ["--preset", "hero", "--camera", "auto", "--no-burn-in", "--ffmpeg", "test-ffmpeg",
                       "--samples", "8", "--busy-wait", "30", "--turntable", "--resume", "--no-motion-blur"]
            expected = [mock.call(["test-ffmpeg", "-hide_banner", "-encoders"],
                                  capture_output=True, text=True, check=True)]
            for name, resolution, flag in (("16x9", "1080p", "--nvenc"), ("1x1", "1:1", "--nvenc"),
                                           ("9x16", "9:16", "--nvenc"), ("alpha", "9:16", "--alpha")):
                expected.append(mock.call(prefix + [str(out.resolve() / name), "--resolution", resolution, flag]
                                          + options))
            self.assertEqual(run.call_args_list, expected)

    def test_refuses_missing_nvenc_before_launching_blender(self):
        with tempfile.TemporaryDirectory() as tmp:
            fixture = ExportFixture(tmp)
            argv = ["render_variants.py", str(fixture.path), str(Path(tmp) / "out")]
            probe = subprocess.CompletedProcess([], 0, " V....D prores_ks ProRes")
            with mock.patch.object(sys, "argv", argv), mock.patch.object(
                    subprocess, "run", return_value=probe) as run, mock.patch("sys.stderr") as stderr:
                with self.assertRaises(SystemExit) as error:
                    render_variants.main()
            self.assertEqual(error.exception.code, 1)
            self.assertIn("h264_nvenc", stderr.write.call_args.args[0])
            run.assert_called_once_with(["ffmpeg", "-hide_banner", "-encoders"],
                                        capture_output=True, text=True, check=True)


class ManifestTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)

    def test_valid_export_passes_and_labels(self):
        fx = ExportFixture(self.tmp.name)
        c = mf.verify(fx.write())
        self.assertEqual(c["frame_count"], 5)
        self.assertEqual(c["animated_nodes"], [0])
        self.assertEqual(mf.provenance_label(c), "Rendered in Blender Cycles from a verified MartyGraphics "
                         f"export (engine {'a' * 40}, scene unit-gear)")

    def test_refuses_sha_mismatch(self):
        fx = ExportFixture(self.tmp.name)
        data = bytearray(fx.glb.read_bytes())
        data[-1] ^= 1
        fx.glb.write_bytes(bytes(data))
        with self.assertRaisesRegex(mf.ExportError, "SHA-256 mismatch"):
            mf.verify(fx.write())

    def test_refuses_frame_count_mismatch(self):
        fx = ExportFixture(self.tmp.name)
        fx.manifest["frameCount"] = 6
        with self.assertRaisesRegex(mf.ExportError, "frame count mismatch"):
            mf.verify(fx.write())

    def test_refuses_fps_mismatch(self):
        fx = ExportFixture(self.tmp.name)
        fx.manifest["fps"] = 30          # keys at k/24 s are off the 30 fps grid
        with self.assertRaisesRegex(mf.ExportError, "frame grid"):
            mf.verify(fx.write())

    def test_refuses_non_integer_fps_and_bad_commit(self):
        fx = ExportFixture(self.tmp.name)
        fx.manifest["fps"] = 23.976
        with self.assertRaisesRegex(mf.ExportError, "fps"):
            mf.verify(fx.write())
        fx.manifest["fps"] = FPS
        fx.manifest["engine"]["commit"] = "main"
        with self.assertRaisesRegex(mf.ExportError, "engine.commit"):
            mf.verify(fx.write())

    def test_refuses_escaping_glb_path(self):
        fx = ExportFixture(self.tmp.name)
        fx.manifest["glb"]["file"] = "../scene.glb"
        with self.assertRaisesRegex(mf.ExportError, "relative path"):
            mf.verify(fx.write())

    def test_refuses_two_animations_and_unknown_part(self):
        fx = ExportFixture(self.tmp.name, extra_animation=True)
        with self.assertRaisesRegex(mf.ExportError, "exactly one animation"):
            mf.verify(fx.write())
        fx = ExportFixture(self.tmp.name)
        fx.manifest["parts"].append({"name": "missing_part"})
        with self.assertRaisesRegex(mf.ExportError, "missing_part"):
            mf.verify(fx.write())

    def test_part_fields_from_the_exporter(self):
        fx = ExportFixture(self.tmp.name)
        fx.manifest["parts"] = [{"name": "gear", "label": "Sun gear 1", "gltfMaterial": "steel", "material": {}}]
        mf.verify(fx.write())
        for empty in (None, "", {}):
            fx.manifest["parts"][0]["material"] = empty
            mf.verify(fx.write())
        bad = [({"label": 7}, "label must be a string"),
               ({"material": {"preset": "gold_leaf"}}, "unknown material preset"),
               ({"material": {"baseColor": [1, 0]}}, "baseColor"),
               ({"material": "glass"}, "material must be an object")]
        for extra, message in bad:
            fx.manifest["parts"] = [dict({"name": "gear"}, **extra)]
            with self.assertRaisesRegex(mf.ExportError, message):
                mf.verify(fx.write())

    def test_world_matrices_follow_parent_rotation(self):
        fx = ExportFixture(self.tmp.name)
        c = mf.verify(fx.write())
        world = mf.world_matrices(c["gltf"], c["animation"], 3 / FPS)      # gear at 30 deg about +Y
        x, y, z = (world[1][i][3] for i in range(3))
        self.assertAlmostEqual(x, math.cos(math.radians(30)), places=6)
        self.assertAlmostEqual(z, -math.sin(math.radians(30)), places=6)
        self.assertAlmostEqual(y, 0.0, places=6)
        # Halfway between keys: linear slerp gives 25 deg.
        world = mf.world_matrices(c["gltf"], c["animation"], 2.5 / FPS)
        self.assertAlmostEqual(world[1][0][3], math.cos(math.radians(25)), places=6)

    def test_axis_conversion_matches_blender_importer(self):
        m = mf.trs_matrix((1.0, 2.0, 3.0), (0, 0, 0, 1), (1, 1, 1))
        b = mf.to_blender(m)
        self.assertEqual([b[i][3] for i in range(3)], [1.0, -3.0, 2.0])


class ManifestBoundsTests(unittest.TestCase):
    """Size and count bounds of the export check, with ordinary exports at and just over each limit."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)

    def test_frame_count_is_at_most_the_exporter_cap(self):
        fx = ExportFixture(self.tmp.name)
        fx.manifest["frameCount"] = mf.MAX_FRAMES          # inside the cap: the GLB check runs (and differs)
        with self.assertRaisesRegex(mf.ExportError, "frame count mismatch"):
            mf.verify(fx.write())
        fx.manifest["frameCount"] = mf.MAX_FRAMES + 1
        with self.assertRaisesRegex(mf.ExportError, f"frameCount must be an integer 1..{mf.MAX_FRAMES}"):
            mf.verify(fx.write())
        self.assertEqual(mf.MAX_FRAMES, 14_400)

    def test_glb_and_manifest_sizes_are_checked_before_reading(self):
        fx = ExportFixture(self.tmp.name)
        size = fx.glb.stat().st_size
        with mock.patch.object(mf, "MAX_GLB_BYTES", size):
            mf.verify(fx.write())
        with mock.patch.object(mf, "MAX_GLB_BYTES", size - 1), \
                mock.patch.object(mf, "sha256_file", side_effect=AssertionError("read before the size check")):
            with self.assertRaisesRegex(mf.ExportError, "GLB is larger than"):
                mf.verify(fx.write())
        path = fx.write()
        with mock.patch.object(mf, "MAX_MANIFEST_BYTES", os.path.getsize(path) - 1):
            with self.assertRaisesRegex(mf.ExportError, "manifest is larger than"):
                mf.verify(path)

    def test_accessor_elements_lie_inside_their_buffer_view(self):
        fx = ExportFixture(self.tmp.name, value_count=6)    # 5 rotations stored, 6 declared
        with self.assertRaisesRegex(mf.ExportError, "accessor 1: elements lie outside bufferView 1"):
            mf.verify(fx.write())

        def times_view_one_key_short(gltf):                 # the next 4 bytes are inside the chunk, but not the view
            gltf["bufferViews"][0]["byteLength"] -= 4
        fx = ExportFixture(self.tmp.name, gltf_edit=times_view_one_key_short)
        with self.assertRaisesRegex(mf.ExportError, "accessor 0: elements lie outside bufferView 0"):
            mf.verify(fx.write())

        def rotation_view_past_the_chunk(gltf):
            gltf["bufferViews"][1]["byteLength"] += 16
        fx = ExportFixture(self.tmp.name, gltf_edit=rotation_view_past_the_chunk)
        with self.assertRaisesRegex(mf.ExportError, "accessor 1: bufferView 1 lies outside buffer 0"):
            mf.verify(fx.write())

        def rotation_accessor_offset(gltf):                 # the view holds exactly 5 rotations from its start
            gltf["accessors"][1]["byteOffset"] = 16
        fx = ExportFixture(self.tmp.name, gltf_edit=rotation_accessor_offset)
        with self.assertRaisesRegex(mf.ExportError, "accessor 1: elements lie outside bufferView 1"):
            mf.verify(fx.write())

    def test_buffer_views_lie_inside_the_declared_buffer(self):
        # The fixture's binary is 100 bytes (5 times, 5 rotations), so its BIN chunk has no padding.
        def three_padding_bytes_then_a_view_into_them(g):   # 97 declared: the chunk adds 3 padding bytes (allowed),
            g["buffers"][0]["byteLength"] = 97              # but the rotation view ends at byte 100
        fx = ExportFixture(self.tmp.name, gltf_edit=three_padding_bytes_then_a_view_into_them)
        with self.assertRaisesRegex(mf.ExportError, "accessor 1: bufferView 1 lies outside buffer 0"):
            mf.verify(fx.write())
        for name, length in {"larger than the chunk": 104, "4 bytes short (more than padding)": 96, "zero": 0,
                             "true": True, "a string": "100"}.items():
            with self.subTest(name):
                fx = ExportFixture(self.tmp.name, gltf_edit=lambda g: g["buffers"][0].update(byteLength=length))
                message = r"accessor 0: buffer 0 byteLength .* does not match the GLB binary chunk \(100 bytes"
                with self.assertRaisesRegex(mf.ExportError, message):
                    mf.verify(fx.write())
        fx = ExportFixture(self.tmp.name, gltf_edit=lambda g: g["buffers"][0].pop("byteLength"))
        with self.assertRaisesRegex(mf.ExportError, "buffer 0 byteLength None does not match"):
            mf.verify(fx.write())

    def test_an_explicit_byte_stride_must_be_valid(self):
        fx = ExportFixture(self.tmp.name, gltf_edit=lambda g: g["bufferViews"][1].update(byteStride=16))
        mf.verify(fx.write())                               # the packed stride, given explicitly
        for stride in (0, False, -16, None, 2, 18, 256):
            with self.subTest(stride=stride):
                fx = ExportFixture(self.tmp.name, gltf_edit=lambda g: g["bufferViews"][1].update(byteStride=stride))
                with self.assertRaisesRegex(mf.ExportError, re.escape(
                        f"accessor 1: bufferView 1 byteStride {stride!r} must be an integer 4..252")):
                    mf.verify(fx.write())

    def test_buffer_views_name_the_binary_chunk(self):
        cases = {
            "no buffer": lambda g: g["bufferViews"][1].pop("buffer"),
            "buffer 1": lambda g: g["bufferViews"][1].update(buffer=1),
            "buffer false": lambda g: g["bufferViews"][1].update(buffer=False),
            "external buffer": lambda g: g["buffers"][0].update(uri="scene.bin"),
            "no buffers": lambda g: g.pop("buffers"),
        }
        for name, edit in cases.items():
            with self.subTest(name):
                fx = ExportFixture(self.tmp.name, gltf_edit=edit)
                with self.assertRaisesRegex(mf.ExportError, r"data must be in the GLB binary chunk \(buffer 0\)"):
                    mf.verify(fx.write())

    def test_indices_are_checked_before_they_are_used(self):
        # Each index below except the last two would read another, existing entry if Python indexed with it (a
        # negative index counts from the end of the list), so the export would pass.
        cases = {
            "sampler": (lambda g: g["animations"][0]["channels"][0].update(sampler=-1), "sampler -1 does not exist"),
            "input accessor": (lambda g: g["animations"][0]["samplers"][0].update(input=-2),
                               "input accessor -2 does not exist"),
            "output accessor": (lambda g: g["animations"][0]["samplers"][0].update(output=-1),
                                "output accessor -1 does not exist"),
            "bufferView": (lambda g: g["accessors"][1].update(bufferView=-1), "accessor 1: bufferView -1 does not exist"),
            "scene": (lambda g: g.update(scene=-1), "GLB scene -1 does not exist"),
            "child": (lambda g: g["nodes"][0].update(children=[-1]), "GLB node 0: child node -1 does not exist"),
            "sampler past the end": (lambda g: g["animations"][0]["channels"][0].update(sampler=1),
                                     "sampler 1 does not exist"),
            "sampler true": (lambda g: g["animations"][0]["channels"][0].update(sampler=True),
                             "sampler True does not exist"),
        }
        for name, (edit, message) in cases.items():
            with self.subTest(name):
                fx = ExportFixture(self.tmp.name, gltf_edit=edit)
                with self.assertRaisesRegex(mf.ExportError, re.escape(message)):
                    mf.verify(fx.write())

    def test_keys_per_sampler_are_bounded(self):
        fx = ExportFixture(self.tmp.name)
        with mock.patch.object(mf, "MAX_KEYS", 5):
            mf.verify(fx.write())
        with mock.patch.object(mf, "MAX_KEYS", 4):
            with self.assertRaisesRegex(mf.ExportError, r"count must be a positive integer \(at most 4\)"):
                mf.verify(fx.write())

    def test_channels_are_one_per_node_and_path(self):
        rotation = {"sampler": 0, "target": {"node": 0, "path": "rotation"}}
        fx = ExportFixture(self.tmp.name, channels=[rotation, rotation])
        with self.assertRaisesRegex(mf.ExportError, "node 0 has two rotation channels"):
            mf.verify(fx.write())
        fx = ExportFixture(self.tmp.name, channels=[rotation] * 7)     # 2 nodes: at most 6 channels
        with self.assertRaisesRegex(mf.ExportError, "more than 3 channels per node"):
            mf.verify(fx.write())
        fx = ExportFixture(self.tmp.name, channels=[{"sampler": 0, "target": {"node": 0, "path": "translation"}}])
        with self.assertRaisesRegex(mf.ExportError, "wrong accessor types"):
            mf.verify(fx.write())

    def test_each_node_has_one_parent(self):
        fx = ExportFixture(self.tmp.name, roots=[0, 1])     # node 1 is a root and also node 0's child
        with self.assertRaisesRegex(mf.ExportError, r"not a tree \(scene 0 lists node 1, which has a parent\)"):
            mf.verify(fx.write())

    def test_hierarchy_check_covers_every_node(self):
        def two_nodes_outside_any_scene_in_a_cycle(g):
            g["nodes"] += [{"name": "a", "children": [3]}, {"name": "b", "children": [2]}]

        def a_node_outside_any_scene_that_is_its_own_child(g):
            g["nodes"].append({"name": "a", "children": [2]})

        def another_scenes_root_claims_a_child(g):
            g["nodes"].append({"name": "a", "children": [1]})
            g["scenes"].append({"nodes": [2]})

        def another_scene_lists_a_child(g):
            g["scenes"].append({"nodes": [1]})

        def another_scene_lists_a_root_twice(g):
            g["scenes"].append({"nodes": [0, 0]})

        cases = {
            two_nodes_outside_any_scene_in_a_cycle: "a children cycle",
            a_node_outside_any_scene_that_is_its_own_child: "a children cycle",
            another_scenes_root_claims_a_child: "node 1 has two parents",
            another_scene_lists_a_child: "scene 1 lists node 1, which has a parent",
            another_scene_lists_a_root_twice: "scene 1 lists a node twice",
        }
        for edit, message in cases.items():
            with self.subTest(edit.__name__):
                fx = ExportFixture(self.tmp.name, gltf_edit=edit)
                with self.assertRaisesRegex(mf.ExportError, re.escape(f"GLB node hierarchy is not a tree ({message})")):
                    mf.verify(fx.write())

    def test_a_forest_across_scenes_passes(self):
        def forest(g):        # a second tree outside the default scene, and a second scene that holds it
            g["nodes"] += [{"name": "a", "children": [3]}, {"name": "b"}]
            g["scenes"].append({"nodes": [2]})
        mf.verify(ExportFixture(self.tmp.name, gltf_edit=forest).write())
        # Without scenes, the roots are the nodes without a parent.
        gltf = {"nodes": [{"children": [2]}, {}, {}]}
        self.assertEqual(sorted(mf.check_hierarchy(gltf)), [0, 1])
        self.assertEqual(sorted(mf.world_matrices(gltf)), [0, 1, 2])

    def test_a_nan_middle_rotation_is_refused(self):
        # The first and last keys are good, and NaN loses every comparison, so only a check of the values finds it.
        glb = make_glb([0, 1 / FPS, 2 / FPS], [0.0, math.nan, 0.2])
        with mock.patch(f"{__name__}.make_glb", return_value=glb):
            fx = ExportFixture(self.tmp.name, frames=3)
        with self.assertRaisesRegex(mf.ExportError, "accessor 1: element 1 is not finite"):
            mf.verify(fx.write())

    def test_a_zero_length_rotation_key_is_refused(self):
        def zero_middle_key(times, angles):
            data = make_glb(times, angles)
            key = struct.pack("<4f", 0.0, math.sin(angles[1] / 2), 0.0, math.cos(angles[1] / 2))
            self.assertEqual(data.count(key), 1)
            return data.replace(key, bytes(16))
        glb = zero_middle_key([0, 1 / FPS, 2 / FPS], [0.0, 0.1, 0.2])
        with mock.patch(f"{__name__}.make_glb", return_value=glb):
            fx = ExportFixture(self.tmp.name, frames=3)
        with self.assertRaisesRegex(mf.ExportError, "node 0 has a rotation key of length zero"):
            mf.verify(fx.write())

    def test_static_transforms_are_finite(self):
        matrix = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]
        cases = {
            "NaN translation": ({"translation": [math.nan, 0, 0]}, "GLB node 1: translation is not finite"),
            "infinite scale": ({"scale": [1, math.inf, 1]}, "GLB node 1: scale is not finite"),
            "NaN matrix": ({"matrix": matrix[:12] + [math.nan, 0, 0, 1]}, "GLB node 1: matrix is not finite"),
            "zero rotation": ({"rotation": [0, 0, 0, 0]}, "GLB node 1: rotation has length zero"),
            "huge rotation": ({"rotation": [1e200, 0, 0, 0]}, "GLB node 1: rotation has length zero or is too large"),
        }
        for name, (values, message) in cases.items():
            with self.subTest(name):
                fx = ExportFixture(self.tmp.name, gltf_edit=lambda g: g["nodes"][1].update(values))
                with self.assertRaisesRegex(mf.ExportError, message):
                    mf.verify(fx.write())

    def test_a_finite_transform_that_overflows_is_refused(self):
        def overflow(g):
            g["nodes"][0]["scale"] = [1e200] * 3
            g["nodes"][1]["translation"] = [1e200, 0, 0]
        fx = ExportFixture(self.tmp.name, gltf_edit=overflow)
        with self.assertRaisesRegex(mf.ExportError, "GLB node 1: world matrix is not finite at t=0"):
            mf.verify(fx.write())

    def test_any_other_failure_is_a_refusal_with_a_reason(self):
        fx = ExportFixture(self.tmp.name)
        for error in (TypeError("unexpected type"), IndexError("index"), AttributeError("attribute"), struct.error("unpack")):
            with self.subTest(error=type(error).__name__), mock.patch.object(mf, "_verify", side_effect=error):
                with self.assertRaisesRegex(mf.ExportError, f"malformed export \\({type(error).__name__}"):
                    mf.verify(fx.write())


def box(kind, payload):
    return struct.pack(">I4s", 8 + len(payload), kind) + payload


class FaststartTests(unittest.TestCase):
    def test_moves_moov_and_fixes_offsets(self):
        ftyp = box(b"ftyp", b"isom\0\0\0\0isom")
        media = b"FRAME-ONE" + b"FRAME-TWO"
        mdat = box(b"mdat", media)
        first = len(ftyp) + 8
        stco = lambda offsets: box(b"stco", struct.pack(">II", 0, len(offsets)) +  # noqa: E731
                                   b"".join(struct.pack(">I", o) for o in offsets))
        moov = box(b"moov", box(b"trak", box(b"mdia", box(b"minf", box(b"stbl", stco([first, first + 9]))))))
        data = ftyp + mdat + moov
        self.assertFalse(faststart.is_faststart(data))
        out = faststart.faststart_bytes(data)
        self.assertTrue(faststart.is_faststart(out))
        self.assertEqual(len(out), len(data))
        idx = out.index(b"stco")
        o1, o2 = struct.unpack_from(">II", out, idx + 4 + 8)
        self.assertEqual(out[o1:o1 + 9], b"FRAME-ONE")
        self.assertEqual(out[o2:o2 + 9], b"FRAME-TWO")
        self.assertIs(faststart.faststart_bytes(out), out)


class BusyguardTests(unittest.TestCase):
    def test_off_unless_configured(self):
        cfg = busyguard.Config.from_env(env={})
        self.assertFalse(cfg.enabled)
        self.assertEqual(busyguard.status(cfg), (True, []))

    def test_env_and_options_combine(self):
        env = {"BUSY_LOCK_PATH": os.pathsep.join(["/a.lock", "/b.lock"]), "BUSY_PROCESS_PATTERN": "x"}
        cfg = busyguard.Config.from_env(["/c.lock"], None, "true", env=env)
        self.assertEqual(cfg.locks, ["/a.lock", "/b.lock", "/c.lock"])
        self.assertEqual((cfg.pattern, cfg.command), ("x", "true"))

    def test_detects_matching_processes(self):
        with tempfile.TemporaryDirectory() as proc:
            for pid, cmd in ((101, b"/opt/sim/bin/heavy-sim\0--world\0a"),
                             (102, b"python3\0/usr/lib/heavy-sim/runner.py\0--fast"),
                             (103, b"blender\0-b\0-P\0render.py"),
                             (104, b"grep\0-rn\0heavy-simulation-notes")):
                os.makedirs(f"{proc}/{pid}")
                Path(f"{proc}/{pid}/cmdline").write_bytes(cmd)
            pids = sorted(p for p, _ in busyguard.running_processes(r"(^|/)heavy-sim(/|\b(?!-))", proc))
            self.assertEqual(pids, [101, 102])

    def test_reads_held_lock_without_locking(self):
        with tempfile.TemporaryDirectory() as tmp:
            lock = Path(tmp) / "busy.lock"
            lock.write_text("")
            st = os.stat(lock)
            dev = f"{os.major(st.st_dev):02x}:{os.minor(st.st_dev):02x}:{st.st_ino}"
            table = Path(tmp) / "locks"
            table.write_text(f"1: FLOCK  ADVISORY  WRITE 4242 {dev} 0 EOF\n")
            self.assertEqual(busyguard.held_locks([str(lock)], str(table)), [str(lock)])
            table.write_text("1: FLOCK  ADVISORY  WRITE 4242 00:01:1 0 EOF\n")
            self.assertEqual(busyguard.held_locks([str(lock)], str(table)), [])

    def test_command_exit_status(self):
        busy, why = busyguard.command_busy(f"{sys.executable} -c \"print('job running')\"")
        self.assertTrue(busy)
        self.assertIn("job running", why)
        busy, _ = busyguard.command_busy(f"{sys.executable} -c \"import sys; sys.exit(1)\"")
        self.assertFalse(busy)

    def test_bad_settings_are_refused_not_ignored(self):
        self.assertTrue(busyguard.Config(pattern="(").problems())
        with tempfile.TemporaryDirectory() as tmp:
            no_proc = os.path.join(tmp, "missing")
            self.assertTrue(busyguard.Config(locks=["/x.lock"]).problems(proc=no_proc))
            self.assertEqual(busyguard.Config(command="true").problems(proc=no_proc), [])


class PresetTests(unittest.TestCase):
    PARAMS = {"color": None, "metallic": 0.0, "roughness": 0.5, "alpha": 1.0, "transmission": 0.0,
              "textured": False}

    def test_name_rules(self):
        cases = {"cover_window": "glass", "rubber_foot_2": "rubber", "carbon_back_panel": "carbon_fibre",
                 "lp_shaft": "polished_metal", "bearing_outer": "polished_metal", "fan_blade_03": "brushed_metal",
                 "motor_arm": "anodised_aluminium", "nacelle": "painted_metal"}
        for name, want in cases.items():
            self.assertEqual(presets.choose_preset(name, self.PARAMS)[0], want, name)

    def test_label_comes_before_the_node_name(self):
        # Exporter node names are part ids; the readable name is the manifest label.
        self.assertEqual(presets.choose_preset("p07", self.PARAMS, label="Output shaft"),
                         ("polished_metal", "label contains 'shaft'"))
        self.assertEqual(presets.choose_preset("cover_3", self.PARAMS, label="Sun gear 1"),
                         ("brushed_metal", "label contains 'sun'"))
        # No rule in the label: the node name rules still apply.
        self.assertEqual(presets.choose_preset("planet1a", self.PARAMS, label="Part 12"),
                         ("brushed_metal", "name contains 'planet'"))
        self.assertEqual(presets.choose_preset("sun1", self.PARAMS, label=None)[0], "brushed_metal")
        # The manifest preset still wins over the label.
        self.assertEqual(presets.choose_preset("sun1", self.PARAMS, "glass", label="Sun gear 1"),
                         ("glass", "manifest"))

    def test_exporter_material_name_comes_before_the_label(self):
        # The exporter colour-codes the spools: the material name must win over "shaft" in the label.
        self.assertEqual(presets.choose_preset("lpShaft", self.PARAMS, label="LP shaft (N1)",
                                               gltf_material="anodized.blue"),
                         ("anodised_aluminium", "gltfMaterial contains 'anodiz'"))
        cases = {"polishedSteel": "polished_metal", "darkSteel": "brushed_metal", "brass": "brushed_metal",
                 "titanium": "brushed_metal", "composite": "carbon_fibre", "ceramic": "plastic",
                 "plastic.white": "plastic"}
        for material, want in cases.items():
            self.assertEqual(presets.choose_preset("n", self.PARAMS, label="Nacelle (inlet and fan cowl)",
                                                   gltf_material=material)[0], want, material)
        # A material name without a rule falls through to the label.
        self.assertEqual(presets.choose_preset("n", self.PARAMS, label="Nacelle", gltf_material="mat_07"),
                         ("painted_metal", "label contains 'nacelle'"))

    def test_empty_material_means_no_override(self):
        for empty in (None, "", {}):
            self.assertEqual(presets.part_material({"name": "x", "material": empty}), {})
        self.assertEqual(presets.part_material({"name": "x"}), {})
        self.assertEqual(presets.part_material({"name": "x", "material": {"preset": "rubber"}}),
                         {"preset": "rubber"})

    def test_manifest_override_and_material_fallback(self):
        self.assertEqual(presets.choose_preset("gear", self.PARAMS, "glass"), ("glass", "manifest"))
        with self.assertRaises(ValueError):
            presets.choose_preset("gear", self.PARAMS, "gold_leaf")
        self.assertEqual(presets.choose_preset("x1", dict(self.PARAMS, metallic=1.0, roughness=0.1))[0],
                         "polished_metal")
        self.assertEqual(presets.choose_preset("x1", dict(self.PARAMS, alpha=0.3))[0], "glass")


if __name__ == "__main__":
    unittest.main()


class FramesIdentityTests(unittest.TestCase):
    """--resume keeps only frames of the same verified export and pixel settings (review of 41b55f66)."""
    CHECKED = {"glb_sha256": "a" * 64, "scene_id": "gearbox", "engine_commit": "c" * 40, "fps": 24, "frame_count": 48}
    SETTINGS = {"preset": "preview", "resolution": [960, 540], "samples_max": 64, "motion_blur": True,
                "lighting": {"fallback": "procedural-world/1"}}

    def ident(self, **change):
        checked = dict(self.CHECKED, **{k: v for k, v in change.items() if k in self.CHECKED})
        settings = dict(self.SETTINGS, **{k: v for k, v in change.items() if k in self.SETTINGS})
        return frames.identity(checked, change.get("manifest", "m" * 64), settings)

    def folder(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        return tmp.name

    def test_new_folder_writes_the_record(self):
        d = self.folder()
        self.assertIsNone(frames.prepare(d, self.ident(), resume=False))
        with open(os.path.join(d, frames.RECORD), encoding="utf-8") as f:
            self.assertEqual(json.load(f), self.ident())

    def test_resume_keeps_frames_of_the_same_identity(self):
        d = self.folder()
        frames.prepare(d, self.ident(), resume=False)
        Path(d, "frame_0000.png").write_bytes(b"png")
        self.assertIsNone(frames.prepare(d, self.ident(), resume=True))
        self.assertEqual(Path(d, "frame_0000.png").read_bytes(), b"png")

    def test_other_export_or_settings_are_refused(self):
        for change in ({"glb_sha256": "b" * 64}, {"manifest": "n" * 64}, {"scene_id": "turbofan"},
                       {"fps": 30}, {"frame_count": 49}, {"preset": "hero"}, {"resolution": [1920, 1080]},
                       {"motion_blur": False}):
            with self.subTest(change=change):
                d = self.folder()
                frames.prepare(d, self.ident(), resume=False)
                Path(d, "frame_0000.png").write_bytes(b"png")
                reason = frames.prepare(d, self.ident(**change), resume=True)
                self.assertIsNotNone(reason)
                self.assertIn("another export or other settings", reason)
                self.assertEqual(Path(d, "frame_0000.png").read_bytes(), b"png")  # never deleted or changed

    def test_resume_refuses_a_change_of_lighting_source(self):
        hdri = frames.lighting_identity("/assets/studio.hdr", lambda path: "h" * 64)
        fallback = frames.lighting_identity(None, lambda path: self.fail("no hash without an HDRI"))
        self.assertEqual(fallback, {"fallback": frames.PROCEDURAL_WORLD})
        other_hdri = frames.lighting_identity("/assets/studio.hdr", lambda path: "i" * 64)
        for before, after in ((fallback, hdri), (hdri, fallback), (hdri, other_hdri)):
            with self.subTest(before=before, after=after):
                d = self.folder()
                frames.prepare(d, self.ident(lighting=before), resume=False)
                Path(d, "frame_0000.png").write_bytes(b"png")
                self.assertIn("another export or other settings",
                              frames.prepare(d, self.ident(lighting=after), resume=True))
        d = self.folder()
        frames.prepare(d, self.ident(lighting=hdri), resume=False)
        Path(d, "frame_0000.png").write_bytes(b"png")
        self.assertIsNone(frames.prepare(d, self.ident(lighting=dict(hdri)), resume=True))

    def test_frames_without_a_record_are_never_adopted(self):
        d = self.folder()
        Path(d, "frame_0000.png").write_bytes(b"png")
        self.assertIn("without a readable", frames.prepare(d, self.ident(), resume=True))
        Path(d, frames.RECORD).write_text("{not json", encoding="utf-8")
        self.assertIn("without a readable", frames.prepare(d, self.ident(), resume=True))

    def test_existing_frames_without_resume_are_refused(self):
        d = self.folder()
        frames.prepare(d, self.ident(), resume=False)
        Path(d, "frame_0000.png").write_bytes(b"png")
        self.assertIn("use --resume", frames.prepare(d, self.ident(), resume=False))


class SetupPinTests(unittest.TestCase):
    """setup.sh enforces the committed Blender SHA-256, not only mirror agreement (review of 41b55f66)."""
    HERE = Path(__file__).resolve().parents[1] / "render-blender"

    def test_setup_pin_equals_assets_md(self):
        setup = (self.HERE / "setup.sh").read_text(encoding="utf-8")
        assets = (self.HERE / "ASSETS.md").read_text(encoding="utf-8")
        pin = re.search(r'5\.2\.4\) echo "([0-9a-f]{64})"', setup)
        self.assertIsNotNone(pin)
        self.assertIn(pin.group(1), assets)
        self.assertIn('[ "$expected" = "$PINNED" ]', setup)          # the mirrors must agree with the pin
        self.assertIn('[ "$actual" = "$PINNED" ]', setup)            # and so must the downloaded archive

    @unittest.skipUnless(all(shutil.which(t) for t in ("bash", "curl", "sha256sum", "tar", "xz")),
                         "setup.sh tools not installed")
    def test_version_without_a_pin_is_refused_before_any_download(self):
        with tempfile.TemporaryDirectory() as opt:
            run = subprocess.run(["bash", str(self.HERE / "setup.sh")], capture_output=True, text=True, timeout=60,
                                 env=dict(os.environ, BLENDER_VERSION="9.9.9", OPT_DIR=opt,
                                          MG_RENDER_ASSETS=os.path.join(opt, "assets")))
            self.assertEqual(run.returncode, 2)
            self.assertIn("no committed SHA-256 pin", run.stderr)
            self.assertEqual(os.listdir(opt), [])                     # nothing downloaded or extracted


class SelftestPinTests(unittest.TestCase):
    """selftest.sh attests to the pinned Blender: 127 without an executable, 3 for any other version."""
    HERE = Path(__file__).resolve().parents[1] / "render-blender"

    def test_selftest_pin_is_the_setup_pin(self):
        selftest = (self.HERE / "selftest.sh").read_text(encoding="utf-8")
        setup = (self.HERE / "setup.sh").read_text(encoding="utf-8")
        pin = re.search(r'^PINNED_BLENDER_VERSION="([0-9.]+)"$', selftest, re.M).group(1)
        self.assertIn('BLENDER_VERSION="${BLENDER_VERSION:-%s}"' % pin, setup)
        self.assertIn("| %s LTS" % pin, (self.HERE / "ASSETS.md").read_text(encoding="utf-8"))

    def run_selftest(self, home, fake=None, version=None, status=0, **env):
        """Run selftest.sh with a fake `blender` at `fake` whose `--version` prints `version` and exits `status`;
        everything else fails."""
        if fake:
            fake.parent.mkdir(parents=True, exist_ok=True)
            fake.write_text('#!/bin/sh\n[ "$1" = --version ] && { echo "Blender %s"; exit %d; }\nexit 1\n'
                            % (version, status))
            fake.chmod(0o755)
        environment = {k: v for k, v in os.environ.items() if not k.startswith(("BLENDER", "BUSY_"))}
        environment.update(HOME=str(home), **env)
        return subprocess.run(["bash", str(self.HERE / "selftest.sh"), str(home / "work")], capture_output=True,
                              text=True, timeout=60, env=environment)

    @unittest.skipUnless(os.name == "posix" and shutil.which("bash") and shutil.which("python3"), "needs bash")
    def test_missing_and_wrong_blender_fail_with_their_own_codes(self):
        with tempfile.TemporaryDirectory() as temp:
            home = Path(temp)
            default = home / "opt" / "blender-5.2.4" / "blender"
            missing = self.run_selftest(home)
            self.assertEqual(missing.returncode, 127, missing.stderr)
            self.assertIn("Blender not found", missing.stderr)
            other = home / "other" / "blender"
            newer = home / "opt" / "blender-5.3.0" / "blender"
            for fake, version, status, env in [
                    (default, "5.2.3 LTS", 0, {}), (default, "unparsable", 0, {}),
                    (default, "5.2.4 Alpha", 0, {}), (default, "5.2.4 Beta", 0, {}), (default, "5.2.4 RC1", 0, {}),
                    (default, "5.2.4 LTS (hash cd5dc428cce1)", 0, {}), (default, "5.2.4-cd5dc428cce1", 0, {}),
                    (default, "5.2.4 LTS", 1, {}), (default, "5.2.4", 2, {}),
                    (other, "5.2.40", 0, {"BLENDER": str(other)}),
                    (newer, "5.3.0 LTS", 0, {"BLENDER_VERSION": "5.3.0"})]:
                with self.subTest(version=version, status=status, env=env):
                    run = self.run_selftest(home, fake, version, status, **env)
                    self.assertEqual(run.returncode, 3, run.stderr)
                    self.assertIn("not the pinned 5.2.4", run.stderr)
            for fake, version, env in [(default, "5.2.4 LTS", {}), (default, "5.2.4", {}),
                                       (other, "5.2.4 LTS", {"BLENDER": str(other)})]:
                with self.subTest(pinned=str(fake), version=version):
                    run = self.run_selftest(home, fake, version, **env)
                    self.assertEqual(run.returncode, 1, run.stderr)  # past the pin check; the fake cannot export
                    self.assertIn("Blender 5.2.4 (the pinned version)", run.stdout)
                    self.assertIn("export failed", run.stderr)

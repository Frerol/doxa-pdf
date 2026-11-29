# SPDX-License-Identifier: GPL-3.0-or-later

import hashlib
import io
from pathlib import Path
import tarfile
from tempfile import TemporaryDirectory
import unittest

from update_tabler_icons import bundle, dart_name, parse_css


def make_archive(members):
    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode="w:gz") as archive:
        for name, contents in members.items():
            member = tarfile.TarInfo(name)
            member.size = len(contents)
            archive.addfile(member, io.BytesIO(contents))
    return buffer.getvalue()


class TablerIconsTest(unittest.TestCase):
    def test_dart_names_are_usable_as_icon_constants(self):
        for css_name, expected in (
            ("arrow-back-up", "arrowBackUp"),
            ("123", "n123"),
            ("switch", "switchIcon"),
            ("class", "classIcon"),
        ):
            with self.subTest(css_name=css_name):
                self.assertEqual(dart_name(css_name), expected)

    def test_parses_outline_and_filled_stylesheets(self):
        outline = r'''
            .ti { display: inline-block; }
            .ti-arrow-back-up:before {
                content: "\ea09";
            }
            .ti-arrow-back-up:before { content: "\EA09"; }
        '''
        filled = r'''
            /* .ti-ignored:before { content: "\f000"; } */
            .ti-seeding:before { content: "\10006"; }
        '''
        self.assertEqual(parse_css(outline), {"arrowBackUp": 0xEA09})
        self.assertEqual(parse_css(filled), {"seeding": 0x10006})

    def test_rejects_distinct_css_names_with_same_dart_name(self):
        for first, second in (("123", "n123"), ("switch", "switch-icon")):
            with self.subTest(first=first, second=second):
                css = rf'''
                    .ti-{first}:before {{ content: "\ea09"; }}
                    .ti-{second}:before {{ content: "\ea09"; }}
                '''
                with self.assertRaisesRegex(ValueError, "Dart name collision"):
                    parse_css(css)

    def test_rejects_conflicting_codepoints_for_one_css_name(self):
        css = r'''
            .ti-star:before { content: "\ea09"; }
            .ti-star:before { content: "\ea10"; }
        '''
        with self.assertRaisesRegex(ValueError, r"Conflicting codepoints for \.ti-star"):
            parse_css(css)

    def test_checksum_mismatch_leaves_existing_output_intact(self):
        data = make_archive({"package/LICENSE": b"unverified license"})
        with TemporaryDirectory() as directory:
            root = Path(directory)
            license_path = root / "app/assets/licenses/tabler.txt"
            license_path.parent.mkdir(parents=True)
            license_path.write_bytes(b"existing license")
            with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
                bundle(root, data, "1.0.0", "0" * 64)
            self.assertEqual(license_path.read_bytes(), b"existing license")
            self.assertEqual(list(root.rglob("*.ttf")), [])

    def test_only_expected_members_are_written_to_fixed_paths(self):
        css = rb'.ti-star:before { content: "\ea09"; }'
        data = make_archive({
            "package/LICENSE": b"test license",
            "package/dist/fonts/tabler-icons.ttf": b"outline font",
            "package/dist/fonts/tabler-icons-filled.ttf": b"filled font",
            "package/dist/tabler-icons.css": css,
            "package/dist/tabler-icons-filled.css": css,
            "outside.txt": b"outside package",
            "package/../../escaped.txt": b"path traversal",
            "package/dist/../LICENSE": b"disguised license",
        })
        with TemporaryDirectory() as directory:
            container = Path(directory)
            root = container / "repo"
            bundle(root, data, "1.0.0", hashlib.sha256(data).hexdigest())
            self.assertEqual(
                {path.relative_to(root).as_posix()
                 for path in container.rglob("*") if path.is_file()},
                {
                    "app/assets/fonts/tabler-icons.ttf",
                    "app/assets/fonts/tabler-icons-filled.ttf",
                    "app/assets/licenses/tabler.txt",
                    "app/lib/src/icons/tabler_icons.g.dart",
                },
            )
            self.assertEqual(
                (root / "app/assets/licenses/tabler.txt").read_bytes(), b"test license"
            )


if __name__ == "__main__":
    unittest.main()

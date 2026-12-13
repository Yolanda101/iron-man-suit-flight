#!/usr/bin/env python3
"""Convert your licensed, extracted Mark 7 source into a new local asset directory."""

import argparse
import json
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory


TOOLS = Path(__file__).resolve().parent
ROOT = TOOLS.parents[1]


def output_path(path):
    """Never write into tracked source folders or reuse a destination."""
    destination = path.expanduser()
    if destination.is_symlink() or destination.exists():
        raise ValueError("Choose a new output directory, not an existing path")
    destination = destination.resolve()
    if ROOT in destination.parents and ROOT / "LocalAssets" not in destination.parents:
        raise ValueError("Inside this checkout, outputs must go under LocalAssets/")
    return destination


def convert(source, blender, output, size):
    from pack_mark7_materials import pack
    from preview_glb import export_preview

    destination = output_path(output)
    source = source.expanduser().resolve()
    blend = source / "IronMan.blend"
    textures = source / "Texturas" / "Traje"
    if not blend.is_file() or not textures.is_dir() or not any(textures.glob("*.1001.png")):
        raise ValueError("Expected IronMan.blend and Texturas/Traje/*.1001.png inside --source")
    if source in destination.parents:
        raise ValueError("Keep the output outside the source asset directory")
    if any(p.is_symlink() for p in (blend, textures.parent, textures)):
        raise ValueError("Use a local source directory without linked input files")
    executable = shutil.which(str(Path(blender).expanduser()))
    if not executable:
        raise ValueError("Blender was not found. Supply its executable with --blender")
    command = [
        executable, "--factory-startup", "--disable-autoexec", "--offline-mode",
        "--background", "--threads", "4", str(blend), "--python-exit-code", "1",
        "--python", str(TOOLS / "import_mark7_suit.py"), "--",
    ]
    destination.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=destination.parent, prefix=".mark7-") as tmp:
        profile = Path(tmp) / "profile.json"
        stage = Path(tmp) / "build"
        subprocess.run([*command, "--profile", profile], check=True)
        pack(textures, json.loads(profile.read_text()), stage, (size, size))
        materials = stage / "materials.json"
        subprocess.run([*command, materials, stage], check=True)
        materials.unlink()
        export_preview(stage, stage / "Mark7.glb")
        # The final mkdir refuses a concurrent export, even to an empty folder.
        destination.mkdir(mode=0o700)
        for artifact in stage.iterdir():
            artifact.rename(destination / artifact.name)
    print(f"Created {destination}. Keep the converted model and textures local.")


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--source", type=Path, required=True, help="Folder containing IronMan.blend")
    cli.add_argument("--blender", default="blender", help="Blender 4.5.3 LTS executable")
    cli.add_argument("--output", type=Path, default=ROOT / "LocalAssets" / "Mark7")
    cli.add_argument("--size", type=int, choices=(512, 768, 896, 1024, 2048), default=896)
    args = cli.parse_args()
    try:
        convert(args.source, args.blender, args.output, args.size)
    except (ValueError, OSError, subprocess.CalledProcessError, ImportError) as error:
        cli.exit(1, f"Could not build Mark 7: {error}\n")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
# Built by Olivia -- https://discord.gg/ojailbreaks
"""
Strip a mod (OneState.dylib and any prior libACscript.dylib) back out of a
FiveCity IPA, leaving a clean vanilla IPA you can keep and re-inject later.

Usage:
    python devanilla.py <modded.ipa> <vanilla_out.ipa>

Requires: pip install lief
"""
import os, sys, shutil, zipfile, tempfile, stat

try:
    import lief
except ImportError:
    print("[!] Install lief: pip install lief")
    sys.exit(1)

STRIP_TOKENS = ("OneState.dylib", "libACscript.dylib")


def find_app_bundle(payload_dir):
    for entry in os.listdir(payload_dir):
        if entry.endswith(".app"):
            return os.path.join(payload_dir, entry)
    raise RuntimeError("No .app bundle inside Payload/")


def strip_load_commands(binary_path):
    fat = lief.MachO.parse(binary_path)
    if fat is None:
        raise RuntimeError(f"Cannot parse Mach-O: {binary_path}")
    removed = 0
    LD = lief.MachO.LoadCommand.TYPE.LOAD_DYLIB
    for mh in fat:
        victims = [c for c in mh.commands
                   if c.command == LD and any(tok in c.name for tok in STRIP_TOKENS)]
        for c in victims:
            name = c.name
            mh.remove(c)
            removed += 1
            print(f"[-] removed LC_LOAD_DYLIB -> {name}")
    if removed:
        fat.write(binary_path)
    else:
        print("[i] no mod LC_LOAD_DYLIB present, binary already clean")
    return removed


def repack_ipa(root_dir, out_path):
    with zipfile.ZipFile(out_path, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for base, dirs, files in os.walk(root_dir):
            for f in files:
                full = os.path.join(base, f)
                rel = os.path.relpath(full, root_dir).replace("\\", "/")
                zi = zipfile.ZipInfo.from_file(full, rel)
                perms = 0o755 if (os.stat(full).st_mode & stat.S_IXUSR) else 0o644
                zi.external_attr = perms << 16
                zi.compress_type = zipfile.ZIP_DEFLATED
                with open(full, "rb") as fh:
                    z.writestr(zi, fh.read())


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(1)
    ipa_in, ipa_out = sys.argv[1], sys.argv[2]
    if not os.path.isfile(ipa_in):
        print(f"[!] not found: {ipa_in}")
        sys.exit(1)

    with tempfile.TemporaryDirectory(prefix="acdevan_") as tmp:
        print(f"[.] extracting {ipa_in}")
        with zipfile.ZipFile(ipa_in, "r") as z:
            z.extractall(tmp)

        payload = os.path.join(tmp, "Payload")
        if not os.path.isdir(payload):
            raise RuntimeError("IPA missing Payload/")

        app_dir = find_app_bundle(payload)
        app_name = os.path.basename(app_dir).replace(".app", "")
        binary_path = os.path.join(app_dir, app_name)
        fw_dir = os.path.join(app_dir, "Frameworks")

        if os.path.isdir(fw_dir):
            for entry in list(os.listdir(fw_dir)):
                full = os.path.join(fw_dir, entry)
                if any(tok in entry for tok in STRIP_TOKENS):
                    print(f"[-] deleting {entry} from Frameworks/")
                    if os.path.isdir(full):
                        shutil.rmtree(full)
                    else:
                        os.remove(full)

        strip_load_commands(binary_path)

        print(f"[.] repacking vanilla IPA -> {ipa_out}")
        repack_ipa(tmp, ipa_out)
        size_mb = os.path.getsize(ipa_out) / 1_048_576
        print(f"[OK] {ipa_out} ({size_mb:.1f} MB)")
        print("    -> now run inject.py with your freshly compiled dylib")


if __name__ == "__main__":
    main()

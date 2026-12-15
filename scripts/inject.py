#!/usr/bin/env python3
# Built by Olivia -- https://discord.gg/ojailbreaks
"""
Inject libACscript.dylib into a vanilla FiveCity IPA.
Produces a complete IPA ready to be sent straight into eSign for re-signing.

Usage:
    python inject.py <vanilla.ipa> <libACscript.dylib> <output.ipa>

Requires:
    pip install lief
"""
import os, sys, shutil, zipfile, tempfile, stat

try:
    import lief
except ImportError:
    print("[!] Missing dependency: pip install lief")
    sys.exit(1)

DYLIB_NAME     = "libACscript.dylib"
LOAD_PATH      = "@executable_path/Frameworks/" + DYLIB_NAME


def find_app_bundle(payload_dir):
    for entry in os.listdir(payload_dir):
        if entry.endswith(".app"):
            return os.path.join(payload_dir, entry)
    raise RuntimeError("No .app bundle inside Payload/")


def already_injected(fat):
    for mh in fat:
        for cmd in mh.commands:
            name = getattr(cmd, "name", "")
            if DYLIB_NAME in str(name):
                return True
    return False


def inject_load_command(binary_path):
    fat = lief.MachO.parse(binary_path)
    if fat is None:
        raise RuntimeError(f"Cannot parse Mach-O: {binary_path}")
    if already_injected(fat):
        print("[i] LC_LOAD_DYLIB already present -- skipping add")
        return
    for mh in fat:
        cmd = lief.MachO.DylibCommand.load_dylib(LOAD_PATH)
        mh.add(cmd)
    fat.write(binary_path)
    print(f"[+] Added LC_LOAD_DYLIB -> {LOAD_PATH}")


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
    if len(sys.argv) != 4:
        print(__doc__)
        sys.exit(1)
    ipa_in, dylib_in, ipa_out = sys.argv[1], sys.argv[2], sys.argv[3]
    for p in (ipa_in, dylib_in):
        if not os.path.isfile(p):
            print(f"[!] not found: {p}")
            sys.exit(1)

    with tempfile.TemporaryDirectory(prefix="acinject_") as tmp:
        print(f"[.] extracting {ipa_in} -> {tmp}")
        with zipfile.ZipFile(ipa_in, "r") as z:
            z.extractall(tmp)

        payload = os.path.join(tmp, "Payload")
        if not os.path.isdir(payload):
            raise RuntimeError("IPA missing Payload/ directory")

        app_dir = find_app_bundle(payload)
        app_name = os.path.basename(app_dir).replace(".app", "")
        binary_path = os.path.join(app_dir, app_name)
        fw_dir = os.path.join(app_dir, "Frameworks")
        os.makedirs(fw_dir, exist_ok=True)

        dst_dylib = os.path.join(fw_dir, DYLIB_NAME)
        shutil.copy(dylib_in, dst_dylib)
        os.chmod(dst_dylib, 0o755)
        print(f"[+] copied dylib -> {os.path.relpath(dst_dylib, tmp)}")

        inject_load_command(binary_path)

        print(f"[.] repacking IPA -> {ipa_out}")
        repack_ipa(tmp, ipa_out)
        print(f"[OK] {ipa_out} ({os.path.getsize(ipa_out)/1_048_576:.1f} MB)")
        print("    -> ready to open in eSign, re-sign, install")


if __name__ == "__main__":
    main()

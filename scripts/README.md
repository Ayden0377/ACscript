# ACscript — IPA injection

Built by Olivia — https://discord.gg/ojailbreaks

## Workflow

CI compile `libACscript.dylib`. This script injects it into a vanilla FiveCity IPA and spits out a ready-to-sign IPA — same way OneScript ships: one file into eSign, re-sign, install, done.

## One-time setup

```powershell
pip install lief
```

## Each build

1. Trigger a build on GitHub Actions (push `main` or re-run) and download the `libACscript` artifact (`libACscript.dylib`).
2. Point the script at the vanilla FiveCity IPA you keep on your PC:

```powershell
python scripts/inject.py `
    C:\path\to\FiveCity-vanilla.ipa `
    C:\path\to\libACscript.dylib `
    C:\path\to\ACscript-FiveCity.ipa
```

3. Open `ACscript-FiveCity.ipa` in eSign → re-sign with your Apple Developer cert → install.

That's it. Same flow OneScript uses.

## Auto-inject in CI (optional)

If you upload the vanilla IPA once as an asset in a GitHub Release named `vanilla-fivecity`, the workflow can run the inject automatically and publish a ready IPA artifact. Ping ollie to flip the CI step on.

---

## Local build (no more GitHub queue)

`scripts/compile.ps1` cross-compiles the dylib straight from Windows -> arm64 iOS in ~10s. One-time setup:

1. **LLVM for Windows**
   ```powershell
   winget install LLVM.LLVM
   ```

2. **iPhoneOS SDK** -- download `iPhoneOS17.5.sdk.zip` from https://github.com/xybp888/iOS-SDKs/releases, extract to `C:\iOS\iPhoneOS17.5.sdk`.

3. **ldid Windows** -- grab a Windows build of ldid (search `ldid.exe` on the Procursus/ldid releases or a port), drop it at `C:\iOS\ldid.exe`.

4. Edit the three paths at the top of `scripts/compile.ps1` if yours differ.

5. Build any time:
   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts/compile.ps1
   ```
   Produces `build/libACscript.dylib`. First run clones ImGui once, after that: warm build in ~10s.

Then run `inject.py` with that dylib and you have a signed-ready IPA under 15 seconds end-to-end, no GitHub queue.

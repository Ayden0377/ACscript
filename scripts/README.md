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

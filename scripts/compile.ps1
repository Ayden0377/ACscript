# scripts/compile.ps1
# Cross-compile libACscript.dylib from Windows -> arm64 iOS, ~10s warm build.
# Built by Olivia -- https://discord.gg/ojailbreaks

$ErrorActionPreference = "Stop"

# ============================================================
# ONE-TIME SETUP -- edit these three paths to match your box
# ============================================================
# 1) LLVM for Windows:  winget install LLVM.LLVM
# 2) iPhoneOS SDK:      download iPhoneOS17.5.sdk.zip from
#                       https://github.com/xybp888/iOS-SDKs/releases
#                       then extract to C:\iOS\iPhoneOS17.5.sdk
# 3) ldid Windows build: from a Procursus/ldid Windows port, place as C:\iOS\ldid.exe
# ============================================================
$LLVM_BIN = "C:\Program Files\LLVM\bin"
$IOS_SDK  = "C:\iOS\iPhoneOS17.5.sdk"
$LDID     = "C:\iOS\ldid.exe"
# ============================================================

$REPO  = Split-Path -Parent $PSScriptRoot
$SRC   = Join-Path $REPO "src"
$IMGUI = Join-Path $SRC "imgui"
$BUILD = Join-Path $REPO "build"
$OUT   = Join-Path $BUILD "libACscript.dylib"

# Pre-flight checks
$clang = Join-Path $LLVM_BIN "clang++.exe"
if (-not (Test-Path $clang))   { throw "clang++ not found at $clang - winget install LLVM.LLVM, then edit LLVM_BIN." }
if (-not (Test-Path $IOS_SDK)) { throw "iOS SDK not found at $IOS_SDK - see top of this script." }
if (-not (Test-Path $LDID))    { throw "ldid.exe not found at $LDID - see top of this script." }

# Pull ImGui on first run (reuses after)
if (-not (Test-Path (Join-Path $IMGUI "imgui.cpp"))) {
    Write-Host "[.] ImGui vendoring..."
    $tmp = Join-Path $env:TEMP "acs-imgui-src"
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    git clone --depth 1 --branch v1.91.1 --quiet https://github.com/ocornut/imgui.git $tmp
    New-Item -ItemType Directory -Force $IMGUI | Out-Null
    $files = @(
        "imgui.cpp", "imgui.h", "imgui_internal.h", "imconfig.h",
        "imstb_rectpack.h", "imstb_textedit.h", "imstb_truetype.h",
        "imgui_draw.cpp", "imgui_widgets.cpp", "imgui_tables.cpp"
    )
    foreach ($f in $files) { Copy-Item "$tmp\$f" $IMGUI }
    Copy-Item "$tmp\backends\imgui_impl_metal.h"  $IMGUI
    Copy-Item "$tmp\backends\imgui_impl_metal.mm" $IMGUI
}

New-Item -ItemType Directory -Force $BUILD | Out-Null

$sources = @(
    (Join-Path $IMGUI "imgui.cpp"),
    (Join-Path $IMGUI "imgui_draw.cpp"),
    (Join-Path $IMGUI "imgui_widgets.cpp"),
    (Join-Path $IMGUI "imgui_tables.cpp"),
    (Join-Path $IMGUI "imgui_impl_metal.mm"),
    (Join-Path $SRC   "ACscript.mm")
)

$frameworksDir = Join-Path $IOS_SDK "System\Library\Frameworks"

$clangArgs = @(
    "--target=arm64-apple-ios14.0",
    "-isysroot", $IOS_SDK,
    "-arch", "arm64",
    "-dynamiclib",
    "-fobjc-arc",
    "-O2",
    "-w",
    "-std=c++17",
    "-I", $IMGUI,
    "-fno-objc-exceptions",
    "-F", $frameworksDir,
    "-install_name", "@executable_path/Frameworks/libACscript.dylib",
    "-framework", "Foundation",
    "-framework", "UIKit",
    "-framework", "QuartzCore",
    "-framework", "CoreGraphics",
    "-framework", "Metal"
) + $sources + @("-o", $OUT)

Write-Host "[.] clang++ -> $(Split-Path $OUT -Leaf)"
$sw = [Diagnostics.Stopwatch]::StartNew()
& $clang @clangArgs
if ($LASTEXITCODE -ne 0) { throw "clang++ failed (exit $LASTEXITCODE)" }
$sw.Stop()
Write-Host ("[+] compiled in {0:N1}s" -f $sw.Elapsed.TotalSeconds)

Write-Host "[.] ldid -S"
& $LDID -S $OUT
if ($LASTEXITCODE -ne 0) { throw "ldid failed (exit $LASTEXITCODE)" }

$size = (Get-Item $OUT).Length
Write-Host ""
Write-Host ("[READY] $OUT  ({0:N0} KB)" -f ($size / 1024))
Write-Host "        Inject into FiveCity IPA:"
Write-Host "           python scripts/inject.py vanilla.ipa $OUT ACscript-FiveCity.ipa"

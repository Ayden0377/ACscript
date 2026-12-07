log("=== JS v4 LIVE POS ===");

// adresse trouvee par SNAP/DIFF (session-locale)
var PLAYER = 0x10af9801c;

function tick() {
    var p = readFloat3(PLAYER);
    if (!p) {
        setOverlayText("addr invalide, refais SNAP");
        return;
    }
    setOverlayText(
        "PLAYER\n" +
        "X=" + p[0].toFixed(2) + "\n" +
        "Y=" + p[1].toFixed(2) + "\n" +
        "Z=" + p[2].toFixed(2)
    );
    schedule(tick, 200);
}

tick();
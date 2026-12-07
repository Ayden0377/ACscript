try { tick = function(){}; watch = function(){}; } catch(e) {}
log("=== V9 TRIPLE SCAN ===");

var state = storageGet("tstate") || "0";
log("state=" + state);

if (state === "0") {
    setOverlayText("V9 step1 scan A...");
    var A = scanVec3(0.5, 3000, 30, 400);
    var mA = {};
    for (var i = 0; i < A.length; i++) mA[A[i].addr.toString()] = [A[i].x, A[i].y, A[i].z];
    storageSet("A", mA);
    storageSet("tstate", "1");
    setOverlayText("STEP 1 DONE A=" + A.length + "\n\n>>> RESTE IMMOBILE 5s <<<\n>>> puis FETCH <<<");
} else if (state === "1") {
    setOverlayText("V9 step2 scan B...");
    var B = scanVec3(0.5, 3000, 30, 400);
    var mA = storageGet("A") || {};
    var noise = {};
    for (var i = 0; i < B.length; i++) {
        var k = B[i].addr.toString();
        var a = mA[k];
        if (!a) continue;
        if (a[0] !== B[i].x || a[1] !== B[i].y || a[2] !== B[i].z) noise[k] = true;
    }
    var mB = {};
    for (var i = 0; i < B.length; i++) mB[B[i].addr.toString()] = [B[i].x, B[i].y, B[i].z];
    storageSet("B", mB);
    storageSet("noise", noise);
    storageSet("tstate", "2");
    setOverlayText("STEP 2 DONE noise=" + Object.keys(noise).length + "\n\n>>> BOUGE 10m <<<\n>>> puis FETCH <<<");
} else {
    setOverlayText("V9 step3 scan C...");
    var C = scanVec3(0.5, 3000, 30, 400);
    var mB = storageGet("B") || {};
    var noise = storageGet("noise") || {};
    var kept = [];
    for (var i = 0; i < C.length; i++) {
        var k = C[i].addr.toString();
        var b = mB[k];
        if (!b) continue;
        var dx = C[i].x - b[0];
        var dy = C[i].y - b[1];
        var dz = C[i].z - b[2];
        var d = Math.sqrt(dx*dx + dy*dy + dz*dz);
        if (d < 1 || d > 200) continue;
        if (noise[k]) continue;
        kept.push({a:k, x:C[i].x, y:C[i].y, z:C[i].z, d:d});
    }
    kept.sort(function(a,b){return b.d - a.d;});
    var out = "V9 CANDS=" + kept.length + "\n";
    for (var i = 0; i < Math.min(10, kept.length); i++) {
        var kk = kept[i];
        out += i + " 0x" + parseInt(kk.a).toString(16) + " " + kk.x.toFixed(0) + "/" + kk.y.toFixed(0) + "/" + kk.z.toFixed(0) + " d=" + kk.d.toFixed(0) + "\n";
    }
    setOverlayText(out);
    log(out);
    storageSet("tstate", "0");
}

try { tick = function(){}; } catch(e) {}
setOverlayText("V7 SCAN...");
log("=== V7 SCAN DIFF ===");

var step = storageGet("step") || "0";
log("step=" + step);
log("scanning...");

var r = scanVec3(0.5, 3000, 30, 500);
log("got " + r.length);

if (r.length > 30000) {
    log("too many, strict");
    r = scanVec3(0.5, 3000, 100, 500);
    log("got " + r.length);
}

if (step === "0") {
    var snap = {};
    for (var i = 0; i < r.length; i++) {
        snap[r[i].addr.toString()] = [r[i].x, r[i].y, r[i].z];
    }
    storageSet("snap", snap);
    storageSet("step", "1");
    setOverlayText("SNAP1 = " + r.length + "\n>>> BOUGE 20m FETCH <<<");
    log("SNAP1 OK = " + r.length);
} else {
    var snap = storageGet("snap") || {};
    var kept = [];
    for (var i = 0; i < r.length; i++) {
        var key = r[i].addr.toString();
        var old = snap[key];
        if (!old) continue;
        var dx = r[i].x - old[0];
        var dy = r[i].y - old[1];
        var dz = r[i].z - old[2];
        var d = Math.sqrt(dx*dx + dy*dy + dz*dz);
        if (d >= 1 && d <= 200) {
            kept.push({a:key, x:r[i].x, y:r[i].y, z:r[i].z, d:d});
        }
    }
    kept.sort(function(a,b){return b.d - a.d;});
    log("CANDS=" + kept.length);
    var out = "CANDS=" + kept.length + "\n";
    for (var i = 0; i < Math.min(10, kept.length); i++) {
        var k = kept[i];
        var h = parseInt(k.a).toString(16);
        var line = "0x" + h + " " + k.x.toFixed(0) + "/" + k.y.toFixed(0) + "/" + k.z.toFixed(0) + " d=" + k.d.toFixed(0);
        log(line);
        out += line + "\n";
    }
    setOverlayText(out);
    storageSet("step", "0");
}

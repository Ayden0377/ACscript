try { tick = function(){}; } catch(e) {}
setOverlayText("v7 loading...");

log("=== JS v7 SCAN DIFF ===");

var step = storageGet("step") || "0";
log("step=" + step);

if (step === "0") {
    log("SNAP1 scan pages...");
    var r = scanVec3(0.1, 5000, 10, 3000);
    log("found " + r.length);
    if (r.length > 100000) {
        log("trop! strict: need>=50");
        r = scanVec3(0.1, 5000, 50, 3000);
        log("found " + r.length);
    }
    var snap = {};
    for (var i = 0; i < r.length; i++) {
        snap[r[i].addr.toString()] = [r[i].x, r[i].y, r[i].z];
    }
    storageSet("snap", snap);
    storageSet("step", "1");
    log("SNAP1 = " + r.length + " vec3");
    log(">>> BOUGE 20m puis FETCH <<<");
} else {
    log("DIFF2 scan...");
    var r = scanVec3(0.1, 5000, 10, 3000);
    if (r.length > 100000) {
        r = scanVec3(0.1, 5000, 50, 3000);
    }
    log("found " + r.length);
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
    log("CANDIDATES: " + kept.length);
    for (var i = 0; i < Math.min(15, kept.length); i++) {
        var k = kept[i];
        var h = parseInt(k.a).toString(16);
        log("0x" + h + " " + k.x.toFixed(1) + " " + k.y.toFixed(1) + " " + k.z.toFixed(1) + " d=" + k.d.toFixed(1));
    }
    storageSet("step", "0");
    log(">>> choisis addr, dis-moi <<<");
}
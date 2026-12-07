log("=== JS v3 (SNAP/DIFF/WATCH auto) ===");

var snap = storageGet("snap");

if (!snap || !snap.length) {
    log(">> SNAP");
    var res = scanVec3(0.5, 20000, 50, 1000);
    log("snap: " + res.length);
    storageSet("snap", res);
    log(">> bouge puis RUN pour DIFF");
} else if (snap.length > 20) {
    log(">> DIFF (snap=" + snap.length + ")");
    var kept = [];
    for (var i = 0; i < snap.length; i++) {
        var c = snap[i];
        var now = readFloat3(c.addr);
        if (!now) continue;
        var dx = Math.abs(now[0] - c.x);
        var dy = Math.abs(now[1] - c.y);
        var dz = Math.abs(now[2] - c.z);
        var mx = Math.max(dx, dy, dz);
        if (mx > 1 && mx < 500) {
            kept.push({addr: c.addr, x: now[0], y: now[1], z: now[2]});
        }
    }
    storageSet("snap", kept);
    log("restants: " + kept.length);
    for (var i = 0; i < Math.min(5, kept.length); i++) {
        var c = kept[i];
        log("  " + c.addr.toString(16) + " " + c.x.toFixed(1) + " " + c.y.toFixed(1) + " " + c.z.toFixed(1));
    }
    if (kept.length === 0) log(">> reset, RUN pour nouveau SNAP");
    else log(">> bouge + RUN");
} else {
    log(">> WATCH mode (" + snap.length + " candidats)");
    for (var i = 0; i < snap.length; i++) {
        var c = snap[i];
        var now = readFloat3(c.addr);
        if (!now) continue;
        log(c.addr.toString(16) + " " + now[0].toFixed(1) + " " + now[1].toFixed(1) + " " + now[2].toFixed(1));
    }
    log(">> bouge puis RUN pour voir qui change");
}
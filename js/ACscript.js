// ACscript.js — edite moi, git push, tape FETCH dans le jeu.
// APIs disponibles:
//   log(str)
//   readFloat(addr), readFloat3(addr), readInt(addr), readPtr(addr)
//   writeFloat(addr, val), writeInt(addr, val)
//   scanVec3(minAbs, maxAbs, needOneAbove, maxPages) -> [{addr,x,y,z}]
//   setOverlayText(text)
//   storageGet(key), storageSet(key, val)
//   schedule(cb, ms)

log("=== JS v1 charge ===");

// Workflow SNAP + DIFF en JS.
function doSnap() {
    log("scan Vec3...");log("=== JS v1 charge ===");

function doSnap() {
    log("scan Vec3...");
    var res = scanVec3(0.5, 20000, 50, 1000);
    log("snap: " + res.length);
    storageSet("snap", res);
    if (res.length > 0) {
        for (var i = 0; i < Math.min(3, res.length); i++) {
            var c = res[i];
            log(c.addr.toString(16) + " " + c.x.toFixed(1) + " " + c.y.toFixed(1) + " " + c.z.toFixed(1));
        }
    }
}

function doDiff() {
    var snap = storageGet("snap");
    if (!snap || snap.length === 0) { log("SNAP d abord"); return; }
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
    log("diff: " + kept.length);
    for (var i = 0; i < Math.min(5, kept.length); i++) {
        var c = kept[i];
        log(c.addr.toString(16) + " " + c.x.toFixed(1) + " " + c.y.toFixed(1) + " " + c.z.toFixed(1));
    }
}

log("tape RUN pour re-executer, FETCH pour re-telecharger");
    var res = scanVec3(0.5, 20000, 50, 1000);
    log("snap: " + res.length);
    storageSet("snap", res);
    if (res.length > 0) {
        for (var i = 0; i < Math.min(3, res.length); i++) {
            var c = res[i];
            log(c.addr.toString(16) + " " + c.x.toFixed(1) + " " + c.y.toFixed(1) + " " + c.z.toFixed(1));
        }
    }
}

function doDiff() {
    var snap = storageGet("snap");
    if (!snap || snap.length === 0) { log("SNAP d abord"); return; }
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
    log("diff: " + kept.length);
    for (var i = 0; i < Math.min(5, kept.length); i++) {
        var c = kept[i];
        log(c.addr.toString(16) + " " + c.x.toFixed(1) + " " + c.y.toFixed(1) + " " + c.z.toFixed(1));
    }
}

// Pour lancer SNAP ou DIFF, re-fetch avec le code qui appelle:
// doSnap();
// doDiff();
// Pour l instant juste log qu on est charge.
log("tape RUN pour re-executer, FETCH pour re-telecharger");
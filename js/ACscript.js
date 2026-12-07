try { tick = function(){}; watch = function(){}; } catch(e) {}
log("=== V11 METAL ===");
setOverlayText("V11 capture 3s... MARCHE EN CONTINU!");

matStart();
schedule(function(){
    matStop();
    var mats = matGet();
    log("captured=" + mats.length);
    var cands = [];
    for (var i = 0; i < mats.length; i++) {
        var m = mats[i];
        if (Math.abs(m[3]) > 0.001) continue;
        if (Math.abs(m[7]) > 0.001) continue;
        if (Math.abs(m[11]) > 0.001) continue;
        if (Math.abs(m[15] - 1) > 0.001) continue;
        cands.push(m);
    }
    log("affine=" + cands.length);
    var seen = {};
    var unique = [];
    for (var i = 0; i < cands.length; i++) {
        var m = cands[i];
        var k = Math.round(m[12]) + "_" + Math.round(m[13]) + "_" + Math.round(m[14]);
        if (seen[k]) continue;
        seen[k] = true;
        unique.push(m);
    }
    log("unique=" + unique.length);
    var out = "V11 TRANS unique=" + unique.length + "\n";
    for (var i = 0; i < Math.min(12, unique.length); i++) {
        var m = unique[i];
        out += i + " " + m[12].toFixed(1) + "/" + m[13].toFixed(1) + "/" + m[14].toFixed(1) + " idx=" + m[16] + "\n";
    }
    setOverlayText(out);
}, 3000);

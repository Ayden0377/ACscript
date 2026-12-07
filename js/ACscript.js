try { tick = function(){}; watch = function(){}; } catch(e) {}
log("=== V8 WATCH ===");

var WATCH = [
    0x132f785d0, 0x132f805d0, 0x132f985d0,
    0x132f782c8, 0x132f802c8, 0x132f982c8,
    0x132f78000, 0x132f80000, 0x132f98000,
    0x132f78030
];

function watch() {
    var out = "V8 WATCH 10 cands\n";
    for (var i = 0; i < WATCH.length; i++) {
        var p = readFloat3(WATCH[i]);
        var h = WATCH[i].toString(16);
        if (!p) { out += i + " 0x" + h + " INV\n"; continue; }
        out += i + " " + p[0].toFixed(1) + " / " + p[1].toFixed(1) + " / " + p[2].toFixed(1) + "\n";
    }
    setOverlayText(out);
    schedule(watch, 500);
}
watch();

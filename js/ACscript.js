try { tick = function(){}; watch = function(){}; } catch(e) {}
log("=== V10 WATCH ===");

var W = [
    0x1343d09d4, 0x1343c8564, 0x1343e8664,
    0x1343c8ba4, 0x1343e8ca4, 0x1343c87cc,
    0x1343e88cc, 0x1343c82a8, 0x1343e83a8, 0x1343c823c
];
var prev = [];
for (var i = 0; i < W.length; i++) prev[i] = readFloat3(W[i]);

function watch() {
    var out = "V10 WATCH *=changed\n";
    for (var i = 0; i < W.length; i++) {
        var p = readFloat3(W[i]);
        if (!p) { out += i + " INV\n"; continue; }
        var ch = "";
        if (prev[i] && (prev[i][0] !== p[0] || prev[i][1] !== p[1] || prev[i][2] !== p[2])) ch = " *";
        out += i + " " + p[0].toFixed(1) + " " + p[1].toFixed(1) + " " + p[2].toFixed(1) + ch + "\n";
        prev[i] = p;
    }
    setOverlayText(out);
    schedule(watch, 400);
}
watch();

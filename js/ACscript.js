log("=== JS v6 CANDIDATE B ===");
var PLAYER = 0x10af981ac;
var count = 0;
function tick() {
    count++;
    var p = readFloat3(PLAYER);
    if (!p) {
        log(count + ": INVALID @ 0x10af981ac");
    } else {
        log(count + ": " + p[0].toFixed(1) + " " + p[1].toFixed(1) + " " + p[2].toFixed(1));
    }
    schedule(tick, 500);
}
tick();
log("=== JS v5 DEBUG ===");

var PLAYER = 0x10af9801c;
var count = 0;

function tick() {
    count++;
    var p = readFloat3(PLAYER);
    if (!p) {
        log(count + ": INVALID");
    } else {
        log(count + ": " + p[0].toFixed(1) + " " + p[1].toFixed(1) + " " + p[2].toFixed(1));
    }
    schedule(tick, 500);
}

tick();
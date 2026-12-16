class AppState {
    var ticks: Int = 0;
    var previous: String = "0";
    constructor() {}
}
fun main() {
    bindAppState(AppState());
    if (!setAppTimer(5000).ok || !setAppTimer(250).ok || setAppTimer(-1).ok) {
        println("FAIL timer");
    }
}
fun onAppTimer(state: AppState, nowMs: String) {
    if (compareUnsigned(nowMs, state.previous).value <= 0) { println("FAIL clock"); }
    state.previous = nowMs;
    state.ticks = state.ticks + 1;
    val fix = getDeviceLocation();
    val heading = getDeviceHeading();
    var message = "NO_FIX";
    if (fix.ok) { message = formatInt(fix.value.latitudeE6) + " " + formatInt(fix.value.longitudeE6); }
    if (heading.ok) { message = message + " " + formatInt(heading.value); }
    else { message = message + " NO_HEADING"; }
    println(message);
    if (state.ticks == 28) {
        if (!setAppTimer(0).ok) { println("FAIL stop"); }
        println("TIMER STOP");
    }
}

fun checks(): Bool {
    val state = AppState(Session(""));
    if (mapFrame(state) != "MAP1\tNONE\t\t\t\t1\t0") { return false; }
    if (!applyManualPosition(state, " 59,938630 ", "+30.314130")) { return false; }
    if (mapFrame(state) != "MAP1\tCURRENT\t59938630\t30314130\t\t1\t0") { return false; }
    if (applyManualPosition(state, "90.000001", "0") ||
        applyManualPosition(state, "0", "-180.000001") ||
        applyManualPosition(state, "1.0000000", "2") ||
        applyManualPosition(state, "1 2", "3") ||
        applyManualPosition(state, "1.2,3", "3") ||
        applyManualPosition(state, "-.3", "1") ||
        applyManualPosition(state, "1.", "1") ||
        applyManualPosition(state, "0", "") ||
        applyManualPosition(state, "0", "429496729600")) { return false; }
    if (mapFrame(state) != "MAP1\tCURRENT\t59938630\t30314130\t\t1\t0") { return false; }
    if (!applyManualPosition(state, "0", "0") || state.positionState != "CURRENT") { return false; }
    if (!applyManualPosition(state, "-0.000001", "-180") ||
        degrees(state.manualPosition.latitudeE6) != "-0.000001") { return false; }
    acceptFix(state, state.generation, true, 12, 34);
    if (state.lastGnssPosition.present) { return false; }
    if (!acceptHeading(state, true, 0) || state.heading != "0") { return false; }
    if (!acceptHeading(state, true, 9000) || state.heading != "9000") { return false; }
    switchPositionMode(state);
    val old = state.generation;
    acceptFix(state, old, false, 0, 0);
    if (state.positionState != "NONE") { return false; }
    acceptFix(state, old, true, -90000000, 180000000);
    if (!acceptHeading(state, true, 18000)) { return false; }
    if (mapFrame(state) != "MAP1\tCURRENT\t-90000000\t180000000\t18000\t1\t0") { return false; }
    acceptFix(state, old, false, 0, 0);
    if (mapFrame(state) != "MAP1\tSTALE\t-90000000\t180000000\t18000\t1\t0") { return false; }
    acceptFix(state, old, true, 2, 3);
    if (state.positionState != "CURRENT") { return false; }
    switchPositionMode(state);
    acceptFix(state, old, true, 0, 1);
    if (mapFrame(state) != "MAP1\tCURRENT\t-1\t-180000000\t18000\t1\t0") { return false; }
    switchPositionMode(state);
    acceptFix(state, old, true, 0, 1);
    if (state.positionState != "STALE" || state.lastGnssPosition.latitudeE6 != 2) { return false; }
    state.session.group = "1";
    state.session.subscribed = true;
    var i = 0;
    while (i < 257) {
        state.session.points = append(state.session.points, formatInt(i+1) + "\t1\t1\t" + formatInt(i) + "\t33");
        i = i + 1;
    }
    val frame = mapFrame(state);
    if (row(frame, 0) != "MAP1\tSTALE\t2\t3\t18000\t1\t256" ||
        row(frame, 256) != "TARGET\t255\t33" || count(frame, "\n") != 257) { return false; }
    state.view.plotPage = 1;
    cycleMapScale(state);
    if (mapFrame(state) != "MAP1\tSTALE\t2\t3\t18000\t2\t1\nTARGET\t256\t33") { return false; }
    cycleMapScale(state);
    if (mapFrame(state) != "MAP1\tSTALE\t2\t3\t18000\t5\t1\nTARGET\t256\t33") { return false; }
    cycleMapScale(state);
    if (!acceptHeading(state, false, 0) || acceptHeading(state, true, 36000)) { return false; }
    return mapFrame(state) == "MAP1\tSTALE\t2\t3\t\t1\t1\nTARGET\t256\t33";
}

fun main() {
    if (checks()) { println("GEOMETRY PASS"); }
    else { println("FAIL geometry"); }
}

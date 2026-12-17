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
    if (checks() && sightingChecks()) { println("GEOMETRY PASS"); }
    else { println("FAIL geometry"); }
}

fun nearE6(actual: Int, expected: Int): Bool {
    return actual >= expected - 2 && actual <= expected + 2;
}

fun sightingChecks(): Bool {
    val state = AppState(Session(""));
    val sample = "{\n\"frame_id\":\"sample\",\"persons\":[{\"position\":null}," +
        "{\"position\":{\"range_m\":300,\"azimuth_deg\":-30.5}}," +
        "{\"position\":{\"azimuth_deg\":-1.234567890123,\"range_m\":6.234567890123}}]}";
    val offset = centeredSighting(sample);
    if (offset.distanceMm != 6235 || offset.azimuthCdeg != -123 ||
        centeredSighting("{\"persons\":[]}").distanceMm != -1 ||
        centeredSighting("{\"persons\":[{\"position\":null}]}").distanceMm != -1 ||
        centeredSighting("{\"persons\":[{\"position\":{\"range_m\":-0.0001,\"azimuth_deg\":0}}]}").distanceMm != -1 ||
        !cvlessFixed("2.5e-3", 3).ok || cvlessFixed("2.5e-3", 3).value != 3 ||
        cvlessFixed("7junk", 3).ok) { return false; }

    val north = sightingPosition(0, 0, 0, 1000000);
    if (!north.present || !nearE6(north.latitudeE6, 8993) || !nearE6(north.longitudeE6, 0)) { return false; }
    val west = sightingPosition(0, -179999000, 27000, 1000000);
    if (!west.present || !nearE6(west.latitudeE6, 0) || !nearE6(west.longitudeE6, 179992007)) { return false; }
    val pole = sightingPosition(89999000, 30000000, 0, 1000000);
    if (!pole.present || !nearE6(pole.latitudeE6, 89992007) || !nearE6(pole.longitudeE6, -150000000)) { return false; }
    val invalid = sightingPosition(0, 0, 36000, 100);
    if (invalid.present || sightingPosition(0, 0, 0, -1).present) { return false; }
    state.sighting = sightingPosition(1000000, 2000000, 9000, 0);
    applyManualPosition(state, "0", "0");
    return mapFrame(state) == "MAP1\tCURRENT\t0\t0\t\t1\t1\nPREVIEW\t1000000\t2000000";
}

// Fixed-point degrees. Keep the sign attached to the whole part, including -0.
fun decimalE6(text: String, limit: Int): IntResult {
    var token = "";
    var i = 0;
    val fields = count(text, " ");
    while (i < fields) {
        val part = getField(text, " ", i).value;
        if (part != "") {
            if (token != "") { return parseInt(""); }
            token = part;
        }
        i = i + 1;
    }
    var separator = ".";
    if (getField(token, ",", 1).ok) { separator = ","; }
    val whole = getField(token, separator, 0).value;
    if (!parseInt(whole).ok || getField(token, separator, 2).ok) { return parseInt(""); }
    var fraction = "";
    val tail = getField(token, separator, 1);
    if (tail.ok) {
        fraction = tail.value;
        if (fraction == "" || utf8Size(fraction).value > 6) { return parseInt(""); }
    }
    while (utf8Size(fraction).value < 6) { fraction = fraction + "0"; }
    val result = parseInt(whole + fraction);
    if (!result.ok || result.value < -limit || result.value > limit) { return parseInt(""); }
    return result;
}

fun degrees(value: Int): String {
    var magnitude = value;
    var sign = "";
    if (value < 0) { sign = "-"; magnitude = -value; }
    var fraction = formatInt(magnitude % 1000000);
    while (utf8Size(fraction).value < 6) { fraction = "0" + fraction; }
    return sign + formatInt(magnitude / 1000000) + "." + fraction;
}

class GeoPosition {
    var present: Bool = false;
    var latitudeE6: Int = 0;
    var longitudeE6: Int = 0;
    constructor() {}
}

fun setPair(position: GeoPosition, latitude: Int, longitude: Int) {
    position.latitudeE6 = latitude;
    position.longitudeE6 = longitude;
    position.present = true;
}

fun selectedPosition(state: AppState): GeoPosition {
    if (state.positionMode == "GNSS") { return state.lastGnssPosition; }
    return state.manualPosition;
}

fun applyManualPosition(state: AppState, latitudeText: String, longitudeText: String): Bool {
    if (state.positionMode != "MANUAL") { return false; }
    val latitude = decimalE6(latitudeText, 90000000);
    val longitude = decimalE6(longitudeText, 180000000);
    if (!latitude.ok || !longitude.ok) {
        state.positionError = "";
        if (!latitude.ok) { state.positionError = "Широта от -90 до 90, до 6 знаков"; }
        if (!longitude.ok) { state.positionError = append(state.positionError, "Долгота от -180 до 180, до 6 знаков"); }
        return false;
    }
    state.positionError = "";
    setPair(state.manualPosition, latitude.value, longitude.value);
    state.positionState = "CURRENT";
    plotMap(state);
    return true;
}

fun switchPositionMode(state: AppState) {
    state.generation = (state.generation + 1) % 2147483647;
    state.positionError = "";
    state.positionState = "NONE";
    if (state.positionMode == "MANUAL") {
        state.positionMode = "GNSS";
        if (state.lastGnssPosition.present) { state.positionState = "STALE"; }
    } else {
        state.positionMode = "MANUAL";
        if (state.manualPosition.present) { state.positionState = "CURRENT"; }
    }
    plotMap(state);
}

fun acceptFix(state: AppState, generation: Int, ok: Bool, lat: Int, lon: Int) {
    if (state.positionMode != "GNSS" || generation != state.generation) { return; }
    if (ok && lat >= -90000000 && lat <= 90000000 && lon >= -180000000 && lon <= 180000000) {
        setPair(state.lastGnssPosition, lat, lon);
        state.positionState = "CURRENT";
    } else {
        state.positionState = "NONE";
        if (state.lastGnssPosition.present) { state.positionState = "STALE"; }
    }
}

// Release the session ticket while locationserv is reading the device.
fun pollPosition(state: AppState) {
    if (state.positionMode != "GNSS" || state.fixPending) { return; }
    state.fixPending = true;
    val generation = state.generation;
    val fix = getDeviceLocation();
    val ticket = state.nextTicket;
    state.nextTicket = (ticket + 1) % 2147483647;
    waitTurn(state, ticket);
    state.fixPending = false;
    if (generation == state.generation && state.positionMode == "GNSS") {
        if (fix.ok) { acceptFix(state, generation, true, fix.value.latitudeE6, fix.value.longitudeE6); }
        else { acceptFix(state, generation, false, 0, 0); }
        plotMap(state);
        displayPage(state);
    }
    state.currentTicket = (ticket + 1) % 2147483647;
}

fun acceptHeading(state: AppState, ok: Bool, headingCdeg: Int): Bool {
    var direction = "";
    if (ok && headingCdeg >= 0 && headingCdeg < 36000) { direction = formatInt(headingCdeg); }
    if (state.heading == direction) { return false; }
    state.heading = direction;
    return true;
}

fun cycleMapScale(state: AppState) {
    var scale = 1;
    if (state.metresPerDivision == 1) { scale = 2; }
    if (state.metresPerDivision == 2) { scale = 5; }
    state.metresPerDivision = scale;
    plotMap(state);
}

fun positionStatus(state: AppState): String {
    var text = "Вручную";
    if (state.positionMode == "GNSS") { text = "Датчик GNSS"; }
    text = text + " / " + formatInt(state.metresPerDivision) + " м/клетка";
    val position = selectedPosition(state);
    if (position.present) {
        text = append(text, degrees(position.latitudeE6) + ", " + degrees(position.longitudeE6));
    } else {
        if (state.positionMode == "GNSS") { text = append(text, "Ожидание координат"); }
        else { text = append(text, "Задайте позицию"); }
    }
    if (state.positionState == "STALE") { text = append(text, "Координаты устарели"); }
    if (state.heading == "") { text = append(text, "Направление недоступно"); }
    return append(append(text, state.positionError), state.sightingStatus) + "\n";
}

fun mapFrame(state: AppState): String {
    val position = selectedPosition(state);
    val scale = formatInt(state.metresPerDivision);
    if (!position.present) { return "MAP1\tNONE\t\t\t\t" + scale + "\t0"; }
    var points = ""; var amount = 0;
    var point = row(state.session.points, state.view.plotPage * 256);
    while (amount < 256 && point != "") {
        points = points + "\nTARGET\t" + field(point, 3) + "\t" + field(point, 4);
        amount = amount + 1;
        point = row(state.session.points, state.view.plotPage * 256 + amount);
    }
    if (state.sighting.present) {
        points = points + "\nPREVIEW\t" + formatInt(state.sighting.latitudeE6) + "\t" +
            formatInt(state.sighting.longitudeE6);
        amount = amount + 1;
    }
    return "MAP1\t" + state.positionState + "\t" + formatInt(position.latitudeE6) + "\t" +
        formatInt(position.longitudeE6) + "\t" + state.heading + "\t" + scale + "\t" + formatInt(amount) + points;
}

fun plotMap(state: AppState) {
    if (row(state.session.points, state.view.plotPage * 256) == "") { state.view.plotPage = 0; }
    val result = drawMap(state.window, mapFrame(state));
    state.view.plotNote = "";
    if (!result.ok) { state.view.plotNote = "Ошибка карты"; }
    else {
        if (state.view.plotPage > 0 || row(state.session.points, 256) != "") {
            state.view.plotNote = "Страница " + formatInt(state.view.plotPage + 1);
        }
    }
}

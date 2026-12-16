class PhotoScreen {
    var scenario: String = "points";
    var group: String = "";
    var map: String = "";
    var points: String = "";
    var captured: String = "";
    var selected: Int = 0;
    var processing: Bool = false;

    constructor() {}
}

fun clearPhotoResult(state: AppState) {
    val photo = state.view.photo;
    photo.group = ""; photo.map = ""; photo.points = "";
    photo.captured = ""; photo.selected = 0;
}

fun nextPhotoScenario(state: AppState) {
    val photo = state.view.photo;
    if (photo.processing) { return; }
    if (state.view.previewCaptured != "") { cancelPointPreview(state); }
    else { clearPhotoResult(state); }
    if (photo.scenario == "points") {
        photo.scenario = "empty";
        show(state, "Sample scenario: no points.");
        return;
    }
    if (photo.scenario == "empty") {
        photo.scenario = "error";
        show(state, "Sample scenario: processing error.");
        return;
    }
    photo.scenario = "points";
    show(state, "Sample scenario: two points.");
}

fun processPhotoSample(state: AppState) {
    val photo = state.view.photo;
    if (photo.processing || !canEnterPoint(state)) { return; }
    val group = state.session.group;
    val map = state.session.map;
    val left = parseInt(field(map, 7)); val bottom = parseInt(field(map, 8));
    val right = parseInt(field(map, 9)); val top = parseInt(field(map, 10));
    if (!left.ok || !bottom.ok || !right.ok || !top.ok ||
        !supportedMapBounds(left.value, bottom.value, right.value, top.value)) {
        pointFormError(state, "Map bounds are unavailable."); return;
    }
    photo.processing = true;
    cancelPointPreview(state);
    if (state.session.group != group || state.session.map != map || !canEnterPoint(state)) {
        photo.processing = false; return;
    }
    photo.group = group; photo.map = map;
    show(state, "Processing sample...");
    val result = readPhotoResult(photo.scenario, left.value, bottom.value, right.value, top.value);
    photo.processing = false;
    if (photo.group != group || state.session.group != group || state.session.map != map) { return; }
    if (result.kind == "empty") {
        clearPhotoResult(state);
        show(state, "Sample complete. No points found."); return;
    }
    if (result.kind != "points" || result.points == "") {
        clearPhotoResult(state);
        show(state, "Sample processing failed.\n" + result.message); return;
    }
    if (!canEnterPoint(state)) { clearPhotoResult(state); return; }
    photo.points = result.points;
    photo.captured = result.captured;
    selectPhotoPoint(state);
}

fun selectPhotoPoint(state: AppState) {
    val photo = state.view.photo;
    val point = row(photo.points, photo.selected);
    val captured = compareUnsigned(photo.captured, "0");
    val x = parseInt(field(point, 0)); val y = parseInt(field(point, 1));
    val azimuth = parseInt(field(point, 2)); val distance = parseInt(field(point, 3));
    if (!captured.ok || captured.value <= 0 || count(point, "\t") != 4 ||
        !x.ok || !y.ok || !azimuth.ok || !distance.ok) {
        pointFormError(state, "The selected result has invalid values."); return;
    }
    val message = "Sample point " + formatInt(photo.selected + 1) + "/" +
        formatInt(count(photo.points, "\n")) + ": " + formatInt(x.value) + ", " + formatInt(y.value) + " mm";
    photo.processing = true;
    val ready = preparePointPreview(state, x.value, y.value, azimuth.value, distance.value, photo.captured);
    photo.processing = false;
    if (ready) { show(state, message + "\nNext result or Save point."); }
}

fun nextPhotoPoint(state: AppState) {
    val photo = state.view.photo;
    if (photo.processing || !canEnterPoint(state)) { return; }
    if (photo.points == "" || photo.group != state.session.group || photo.map != state.session.map) {
        if (state.view.previewCaptured != "") { cancelPointPreview(state); }
        else { clearPhotoResult(state); }
        show(state, "Process a sample for this map first."); return;
    }
    photo.selected = photo.selected + 1;
    if (photo.selected >= count(photo.points, "\n")) { photo.selected = 0; }
    selectPhotoPoint(state);
}

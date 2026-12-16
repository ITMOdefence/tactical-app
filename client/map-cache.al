// The cache holds one complete snapshot. The journal separately selects the group.
fun mapCacheKey(state: AppState): String {
    val key = sha256(setting(state, "address") + "\t" + setting(state, "port") + "\t" +
        setting(state, "stable_id") + "\t" + setting(state, "credential"));
    if (key.ok) { return key.value; }
    return "";
}

fun restoreMapSnapshot(state: AppState) {
    if (state.locked || state.group == "") { return; }
    val saved = readText("client.map");
    if (!saved.ok) { return; }
    val envelope = getField(saved.value, "\r", 0);
    val header = getField(saved.value, "\r", 1);
    val points = getField(saved.value, "\r", 2);
    if (!envelope.ok || !header.ok || !points.ok || getField(saved.value, "\r", 3).ok) { return; }
    val key = mapCacheKey(state);
    if (key == "" || field(envelope.value, 0) != "CM1" || field(envelope.value, 1) != key ||
        field(header.value, 0) != state.group || count(header.value, "\t") != 17) { return; }
    val checksum = sha256(header.value + "\r" + points.value);
    if (!checksum.ok || checksum.value != field(envelope.value, 2)) { return; }
    state.title = field(header.value, 1);
    state.version = field(header.value, 2);
    state.closed = field(header.value, 3) == "1";
    state.map = slice(header.value, "\t", 4, 17);
    state.points = points.value;
    state.view.savedSnapshot = true;
}

fun saveMapSnapshot(state: AppState) {
    if (state.view.cacheWriting) { return; }
    val group = state.group;
    val version = state.version;
    val metadataVersion = state.stateVersion;
    val closed = state.closed;
    val key = mapCacheKey(state);
    var status = "0";
    if (closed) { status = "1"; }
    val data = group + "\t" + state.title + "\t" + version + "\t" + status + "\t" +
        state.map + "\r" + state.points;
    val checksum = sha256(data);
    if (!checksum.ok || key == "" || !state.ready || state.view.mapStale || state.view.cacheWriting ||
        state.group != group || state.version != version || state.stateVersion != metadataVersion ||
        state.closed != closed) { return; }
    state.view.cacheWriting = true;
    val saved = writeText("client.map", "CM1\t" + key + "\t" + checksum.value + "\r" + data);
    if (state.view.cacheInvalidated) {
        writeText("client.map", "");
        state.view.cacheInvalidated = false;
    } else {
        if (saved.ok && state.group == group && state.version == version &&
            state.stateVersion == metadataVersion && state.closed == closed) {
            state.view.savedSnapshot = true;
        }
    }
    state.view.cacheWriting = false;
}

fun forgetMapSnapshot(state: AppState) {
    if (state.view.cacheWriting) {
        state.view.cacheInvalidated = true;
        return;
    }
    state.view.cacheWriting = true;
    writeText("client.map", "");
    state.view.cacheInvalidated = false;
    state.view.cacheWriting = false;
}

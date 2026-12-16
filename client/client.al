// Tactical client. GM1 over GVM framed TCP; no direct database access.
class AppState {
    val window: WindowRef;
    val config: String;
    var connection: Int = 0;
    var authenticated: Bool = false;
    var ready: Bool = false;
    var closed: Bool = false;
    var group: String = "";
    var version: String = "0";
    var stateVersion: String = "0";
    var points: String = "";
    var map: String = "";
    var title: String = "";
    var pending: String = "";
    var counter: Int = 0;
    var request: Int = 0;
    var active: String = "";
    var activeId: String = "";
    var snapshot: String = "";
    var staged: String = "";
    var members: String = "";
    var needSync: Bool = false;
    var locked: Bool = false;
    var editing: Bool = false;
    var rejected: Bool = false;
    var failedCommand: String = "";
    var output: String = "";
    var page: Int = 0;
    var plotPage: Int = 0;
    var plotNote: String = "";
    var zoomPoints: Bool = false;
    constructor(window: WindowRef, config: String) {
        this.window = window; this.config = config;
    }
}

fun field(text: String, index: Int): String {
    val result = getField(text, "\t", index);
    if (result.ok) { return result.value; }
    return "";
}
fun row(text: String, index: Int): String {
    val result = getField(text, "\n", index);
    if (result.ok) { return result.value; }
    return "";
}
fun count(text: String, separator: String): Int {
    if (text == "") { return 0; }
    var n = 0;
    while (getField(text, separator, n).ok) { n = n + 1; }
    return n;
}
fun append(table: String, record: String): String {
    if (record == "") { return table; }
    if (table == "") { return record; }
    return table + "\n" + record;
}
fun slice(text: String, separator: String, start: Int, end: Int): String {
    var result = ""; var i = start;
    while (i < end) {
        if (i > start) { result = result + separator; }
        val part = getField(text, separator, i);
        if (part.ok) { result = result + part.value; }
        i = i + 1;
    }
    return result;
}
fun find(table: String, key: String): String {
    var i = 0; val n = count(table, "\n");
    while (i < n) {
        val entry = row(table, i);
        if (field(entry, 0) == key) { return entry; }
        i = i + 1;
    }
    return "";
}
fun replace(table: String, key: String, record: String): String {
    var result = ""; var i = 0; val n = count(table, "\n");
    while (i < n) {
        val entry = row(table, i);
        if (field(entry, 0) == key) { result = append(result, record); }
        else { result = append(result, entry); }
        i = i + 1;
    }
    return result;
}
fun setField(text: String, index: Int, value: String): String {
    var result = ""; var i = 0; val n = count(text, "\t");
    while (i < n) {
        if (i > 0) { result = result + "\t"; }
        if (i == index) { result = result + value; }
        else { result = result + field(text, i); }
        i = i + 1;
    }
    return result;
}
fun setting(state: AppState, key: String): String {
    val record = find(state.config, key);
    if (key == "map") { return slice(record, "\t", 1, count(record, "\t")); }
    return field(record, 1);
}
fun number(text: String): Int {
    val n = parseInt(text); if (n.ok) { return n.value; } return -1;
}
fun input(state: AppState): String {
    val value = getText(state.window, 1); if (value.ok) { return value.value; } return "";
}
fun displayPage(state: AppState) {
    val total = count(state.output, "\n");
    if (state.page * 3 >= total) { state.page = 0; }
    var end = state.page * 3 + 3; if (end > total) { end = total; }
    setText(state.window, slice(state.output, "\n", state.page * 3, end) + "\nPage " + formatInt(state.page + 1) + " / " + formatInt((total + 2) / 3) +
        " | " + state.plotNote);
}
fun show(state: AppState, message: String) {
    state.output = message + "\nGroup: " + state.group + " " + state.title +
        "\nPoints: " + formatInt(count(state.points, "\n"));
    state.page = 0; displayPage(state);
}
// One identity owns one durable journal. Never send a mutation before writeText succeeds.
// Journal: counter, saved group, command (one TAB-separated line), exact body.
fun persist(state: AppState): Bool {
    val text = "TC1\n" + setting(state, "stable_id") + "\n" + formatInt(state.counter) + "\n" + state.group + "\n" + state.pending;
    val saved = writeText("client.state", text);
    if (!saved.ok) {
        state.locked = true;
        show(state, "Journal write failed. Restart to recover; sending is blocked.");
        return false;
    }
    return true;
}
fun disconnect(state: AppState) {
    val key = state.connection;
    state.connection = 0; state.authenticated = false; state.ready = false;
    state.active = ""; state.activeId = ""; state.snapshot = ""; state.staged = "";
    if (key > 0) {
        val c = connectionByKey(key); if (c.ok) { closeConnection(c.value); }
    }
}
fun send(state: AppState, command: String, body: String): Bool {
    if (state.locked || state.active != "" || state.connection == 0) { return false; }
    // Proactively reconnect before the server's 4096-request limit.
    if (state.request >= 4000) {
        disconnect(state); show(state, "Connection request limit. Reconnect."); return false;
    }
    val c = connectionByKey(state.connection);
    if (!c.ok) { disconnect(state); return false; }
    state.request = state.request + 1;
    state.activeId = formatInt(state.request); state.active = command;
    val result = sendText(c.value, "GM1\tREQ\t" + state.activeId + "\t" + command + "\n" + body);
    if (!result.ok) { disconnect(state); show(state, "Connection lost. Pending operation retained."); return false; }
    return true;
}
fun pump(state: AppState) {
    if (!state.authenticated || state.active != "" || state.locked || state.editing) { return; }
    if (state.group != "" && (!state.ready || state.needSync)) {
        var command = "SYNC"; if (!state.ready) { command = "OPEN_GROUP"; }
        state.needSync = false; send(state, command, state.group); return;
    }
    if (state.pending != "") {
        send(state, row(state.pending, 0), row(state.pending, 1));
    }
}
fun mutate(state: AppState, command: String, prefix: String, suffix: String): Bool {
    if (!state.authenticated || state.active != "" || state.pending != "" || state.locked) {
        show(state, "Wait for reply or retry the pending operation."); return false;
    }
    if (state.counter >= 2147483647) {
        show(state, "Operation counter exhausted. Provision a new installation identity."); return false;
    }
    state.editing = true;
    state.counter = state.counter + 1;
    state.pending = command + "\n" + prefix + formatInt(state.counter) + suffix;
    if (!persist(state)) { state.editing = false; return false; }
    state.editing = false; state.rejected = false;
    return send(state, command, row(state.pending, 1));
}
fun timedMutation(state: AppState, command: String, suffix: String) {
    val time = unixTimeMs();
    if (!time.ok) { show(state, "Device time unavailable."); return; }
    mutate(state, command, state.group + "\t", "\t" + time.value + suffix);
}
fun connectServer(state: AppState) {
    if (state.locked) { return; }
    disconnect(state);
    val port = number(setting(state, "port"));
    if (port < 1 || port > 65535) { show(state, "Invalid port in client.conf."); return; }
    val opened = connect(setting(state, "address"), port);
    if (!opened.ok) { show(state, "Connection failed: " + opened.errorMessage); return; }
    val key = connectionKey(opened.value);
    if (!key.ok) { closeConnection(opened.value); show(state, "Connection resource error."); return; }
    state.connection = key.value; state.request = 0;
    send(state, "HELLO", setting(state, "stable_id") + "\t" + setting(state, "credential") + "\t" + setting(state, "display_name"));
}
fun protocolError(state: AppState) {
    disconnect(state); show(state, "Invalid server response. Reconnect.");
}
// Rendering requires a deployment-specific physical-mm -> pixel calibration.
// Until a matching passport is supplied, show the authoritative coordinates as text.
fun render(state: AppState) {
    plotMap(state);
    var text = "Map " + field(state.map, 0) + " / " + field(state.map, 1);
    if (state.closed) { text = text + " (read only)"; }
    var i = 0; val total = count(state.points, "\n");
    while (i < total && i < 12) {
        val point = row(state.points, i);
        text = text + "\n" + field(point, 2) + ": " + field(point, 3) + ", " + field(point, 4) + " mm";
        i = i + 1;
    }
    show(state, text);
}

// Uniform scale in a 576px square: multiplication stays within signed Int.
// IDs and server versions never pass through these bounded coordinate helpers.
fun mapAxis(value: Int, lower: Int, upper: Int, span: Int): Int {
    if (lower < -1000000 || upper > 1000000 || lower >= upper ||
        value < lower || value > upper || span < upper - lower || span > 2000000) { return -1; }
    return (value - lower) * 576 / span + (576 - (upper - lower) * 576 / span) / 2;
}
fun plotMap(state: AppState) {
    // drawImage atomically replaces the background and clears previous markers.
    val background = drawImage(state.window, "tactical-grid.ppm");
    if (!background.ok) { state.plotNote = "Map asset unavailable"; return; }
    if (!state.ready || state.group == "") { state.plotNote = "Map: waiting for snapshot"; return; }
    val minX = parseInt(field(state.map, 7)); val minY = parseInt(field(state.map, 8));
    val maxX = parseInt(field(state.map, 9)); val maxY = parseInt(field(state.map, 10));
    if (!minX.ok || !minY.ok || !maxX.ok || !maxY.ok) { state.plotNote = "Invalid map bounds"; return; }
    var left = minX.value; var bottom = minY.value; var right = maxX.value; var top = maxY.value;
    if (left < -1000000 || bottom < -1000000 || right > 1000000 || top > 1000000 ||
        left >= right || bottom >= top) { state.plotNote = "Unsupported map bounds"; return; }
    val total = count(state.points, "\n");
    if (state.zoomPoints && total > 0) {
        left = 1000000; bottom = 1000000; right = -1000000; top = -1000000;
        var index = 0;
        while (index < total) {
            val point = row(state.points, index); val x = number(field(point, 3)); val y = number(field(point, 4));
            if (x < left) { left = x; } if (x > right) { right = x; }
            if (y < bottom) { bottom = y; } if (y > top) { top = y; }
            index = index + 1;
        }
        left = left - 1000; right = right + 1000; bottom = bottom - 1000; top = top + 1000;
        if (left < -1000000) { left = -1000000; } if (right > 1000000) { right = 1000000; }
        if (bottom < -1000000) { bottom = -1000000; } if (top > 1000000) { top = 1000000; }
    }
    var span = right - left; if (top - bottom > span) { span = top - bottom; }
    if (state.zoomPoints && span < 20000) { span = 20000; }
    if (state.plotPage * 256 >= total) { state.plotPage = 0; }
    var i = state.plotPage * 256; var end = i + 256; if (end > total) { end = total; }
    var shown = 0;
    while (i < end) {
        val point = row(state.points, i);
        val x = mapAxis(number(field(point, 3)), left, right, span);
        val y = mapAxis(number(field(point, 4)), bottom, top, span);
        if (x >= 0 && y >= 0) {
            val marker = drawMarker(state.window, 584 + x, 752 - y);
            if (!marker.ok) { state.plotNote = "Map render failed"; return; }
            shown = shown + 1;
        }
        i = i + 1;
    }
    state.plotNote = "Map " + formatInt(state.plotPage + 1) + ": " + formatInt(shown) + "/" + formatInt(total) +
        " | grid " + formatInt(span / 8) + " mm";
}
fun stream(state: AppState, body: String) {
    val header = row(body, 0); val phase = field(header, 0);
    if (field(header, 1) != state.activeId || field(header, 2) != state.group) {
        protocolError(state); return;
    }
    if (phase == "ABORT") {
        state.snapshot = ""; state.staged = ""; state.active = "";
        show(state, "Stream aborted. Press Synchronize."); return;
    }
    if (phase == "BEGIN") {
        var expected = 21; if (state.active == "GET_MEMBERS") { expected = 4; }
        if (count(header, "\t") != expected || count(body, "\n") != 1) { protocolError(state); return; }
        state.staged = ""; state.snapshot = header; return;
    }
    if (state.snapshot == "") { protocolError(state); return; }
    if (phase == "PAGE") {
        var amountIndex = 5; if (state.active == "GET_MEMBERS") { amountIndex = 3; }
        val amount = number(field(header, amountIndex));
        if (amount < 0 || amount > 32 || count(body, "\n") != amount + 1) {
            protocolError(state); return;
        }
        if (state.active != "GET_MEMBERS" &&
            (field(header, 3) != field(state.snapshot, 4) || field(header, 4) != field(state.snapshot, 5))) {
            protocolError(state); return;
        }
        var i = 1;
        while (i <= amount) {
            val record = row(body, i);
            if (count(record, "\t") != 5 || (state.active != "GET_MEMBERS" && !validPoint(record))) { protocolError(state); return; }
            state.staged = append(state.staged, record); i = i + 1;
        }
        return;
    }
    if (phase != "END" || count(header, "\t") != 4 || count(body, "\n") != 1) { protocolError(state); return; }
    if (state.active == "GET_MEMBERS") {
        state.members = state.staged;
        var text = "Members:"; var i = 0;
        while (i < count(state.members, "\n")) {
            val member = row(state.members, i);
            if (field(member, 4) == "") { text = text + "\n" + field(member, 1) + " (role " + field(member, 2) + ")"; }
            i = i + 1;
        }
        show(state, text);
    } else {
        if (field(header, 3) != field(state.snapshot, 5)) { protocolError(state); return; }
        state.points = state.staged; state.version = field(state.snapshot, 5);
        state.stateVersion = field(state.snapshot, 4); state.closed = field(state.snapshot, 6) == "1";
        state.title = field(state.snapshot, 7); state.map = slice(state.snapshot, "\t", 8, 21);
        state.ready = true; render(state);
    }
    state.snapshot = ""; state.staged = ""; state.active = ""; pump(state);
}
fun event(state: AppState, command: String, body: String) {
    if (field(body, 0) != state.group) { return; }
    if (command == "GROUP_ACCESS_ENDED") {
        state.group = ""; state.ready = false; state.points = ""; persist(state);
        plotMap(state);
        show(state, "Group access ended."); return;
    }
    if (command == "RESYNC_REQUIRED" || command == "MAP_RESET") {
        state.needSync = true; pump(state); return;
    }
    if (command == "GROUP_CLOSED") { state.closed = true; render(state); return; }
    if (command == "GROUP_CHANGED" || command == "MEMBERS_CHANGED") {
        val newer = compareUnsigned(field(body, 1), state.stateVersion);
        if (!newer.ok) { protocolError(state); return; }
        if (newer.value > 0) {
            state.stateVersion = field(body, 1);
            if (command == "GROUP_CHANGED") { state.title = field(body, 2); render(state); }
        }
        return;
    }
    if (command != "POINT_ADDED" || !state.ready || state.snapshot != "") { return; }
    if (count(body, "\t") != 9) { protocolError(state); return; }
    val order = compareUnsigned(field(body, 2), state.version);
    if (!order.ok) { protocolError(state); return; }
    if (order.value <= 0) { return; }
    if (field(body, 1) != state.version) { state.needSync = true; pump(state); return; }
    val point = slice(body, "\t", 4, 9);
    if (!validPoint(point)) { protocolError(state); return; }
    if (find(state.points, field(point, 0)) == "") { state.points = append(state.points, point); }
    state.version = field(body, 2);
    val stateOrder = compareUnsigned(field(body, 3), state.stateVersion);
    if (stateOrder.ok && stateOrder.value > 0) { state.stateVersion = field(body, 3); }
    render(state);
}
fun onMessageReceived(state: AppState, connection: ConnectionRef, text: String) {
    val key = connectionKey(connection);
    if (!key.ok || key.value != state.connection) { return; }
    val header = row(text, 0); val body = slice(text, "\n", 1, count(text, "\n"));
    if (field(header, 0) != "GM1") { protocolError(state); return; }
    if (field(header, 1) == "EVT" && field(header, 2) == "0") {
        event(state, field(header, 3), body); return;
    }
    if (count(header, "\t") != 5 || field(header, 1) != "RES" ||
        field(header, 2) != state.activeId || field(header, 3) != state.active || state.active == "") {
        protocolError(state); return;
    }
    val command = state.active;
    if (field(header, 4) == "ERR") {
        state.active = ""; state.snapshot = ""; state.staged = "";
        state.rejected = field(body, 1) == "NOT_SAVED";
        state.failedCommand = command;
        // Keep exact command even for a definite rejection; explicit discard is required.
        show(state, field(body, 0) + " / " + field(body, 1) + ". Retry; discard is allowed only after NOT_SAVED.");
        return;
    }
    if (field(header, 4) != "OK") { protocolError(state); return; }
    if (command == "OPEN_GROUP" || command == "SYNC" || command == "GET_MEMBERS") {
        stream(state, body); return;
    }
    state.active = "";
    if (command == "HELLO") {
        if (count(body, "\t") != 4 || field(body, 2) != "GM1") { protocolError(state); return; }
        state.authenticated = true; show(state, "Connected. Server time: " + field(body, 3)); pump(state); return;
    }
    if (state.pending != "" && row(state.pending, 0) == command) {
        var expected = 0;
        if (command == "CREATE_GROUP" || command == "UPDATE_GROUP") { expected = 6; }
        if (command == "UPDATE_GROUP") { expected = 5; }
        if (command == "CREATE_INVITE" || command == "ADD_DETECTION" || command == "LEAVE_GROUP") { expected = 7; }
        if (command == "JOIN_GROUP") { expected = 9; }
        if (command == "REVOKE_INVITE" || command == "CLOSE_GROUP") { expected = 6; }
        if (count(body, "\t") != expected) { protocolError(state); return; }
        val savedBody = row(state.pending, 1); var opIndex = 1;
        if (command == "CREATE_GROUP") { opIndex = 0; }
        if (field(body, 1) != field(savedBody, opIndex)) { protocolError(state); return; }
        if (command == "CREATE_GROUP" || command == "JOIN_GROUP") {
            state.group = field(body, 0); state.ready = false; state.points = ""; state.plotPage = 0; plotMap(state);
        }
        if (command == "LEAVE_GROUP") { state.group = ""; state.ready = false; state.points = ""; plotMap(state); }
        state.editing = true;
        state.pending = ""; if (!persist(state)) { state.editing = false; return; }
        state.editing = false;
        if (command == "CREATE_INVITE") { show(state, field(body, 6)); }
        else { show(state, "Saved: " + command); }
        pump(state);
    }
}
fun onConnectionClosed(state: AppState, connection: ConnectionRef, reason: Int) {
    val key = connectionKey(connection);
    if (key.ok && key.value == state.connection) {
        disconnect(state); show(state, "Connection closed. Reconnect to recover.");
    }
}
fun onButtonClick(state: AppState, buttonId: Int) {
    if (state.editing) { return; }
    if (buttonId == 12) { state.page = state.page + 1; displayPage(state); return; }
    if (buttonId == 13) {
        state.plotPage = state.plotPage + 1; render(state); return;
    }
    if (buttonId == 14) { state.zoomPoints = !state.zoomPoints; render(state); return; }
    if (buttonId == 2) { connectServer(state); return; }
    if (state.locked) { return; }
    if (buttonId == 11) {
        val text = input(state); val action = getField(text, " ", 0);
        if (!action.ok) { return; }
        if (action.value == "next") { state.page = state.page + 1; displayPage(state); return; }
        if (action.value == "open" && state.pending == "" && state.active == "") {
            val group = getField(text, " ", 1);
            if (group.ok && compareUnsigned(group.value, "0").ok && compareUnsigned(group.value, "0").value > 0) {
                state.group = group.value; state.ready = false; state.points = ""; state.plotPage = 0; plotMap(state);
                state.editing = true; persist(state); state.editing = false; pump(state);
            }
            return;
        }
        if (action.value == "detect") { addDetection(state, text); return; }
        if (action.value == "rename" && state.ready) {
            val name = slice(text, " ", 1, count(text, " "));
            if (name != "" && validateField(name, 128).ok) {
                mutate(state, "UPDATE_GROUP", state.group + "\t", "\t" + state.stateVersion + "\t" + name);
            }
            return;
        }
        if (action.value == "revoke" && state.ready) {
            val id = getField(text, " ", 1);
            if (id.ok && compareUnsigned(id.value, "0").ok && compareUnsigned(id.value, "0").value > 0) {
                timedMutation(state, "REVOKE_INVITE", "\t" + id.value);
            }
            return;
        }
        if (action.value == "members") { onButtonClick(state, 7); return; }
        if (action.value == "invite") { onButtonClick(state, 8); return; }
        if (action.value == "leave") { onButtonClick(state, 9); return; }
        if (action.value == "close") { onButtonClick(state, 10); return; }
        if (action.value == "discard" && state.rejected && state.active == "") {
            state.editing = true; state.pending = ""; persist(state); state.editing = false;
            state.rejected = false; show(state, "Rejected operation discarded."); return;
        }
        if (action.value == "create") { createGroup(state, slice(text, " ", 1, count(text, " "))); return; }
        if (getField(text, ":", 0).ok && getField(text, ":", 0).value == "gonmap1") {
            onButtonClick(state, 4); return;
        }
        show(state, "Commands: create NAME | gonmap1:... | members | invite | leave | close | discard"); return;
    }
    if (buttonId == 3) {
        createGroup(state, input(state)); return;
    }
    if (buttonId == 4) {
        val invite = input(state);
        if (count(invite, ":") != 5 || field(find(state.config, "address"), 1) != getField(invite, ":", 1).value) {
            show(state, "Invitation must match the configured server."); return;
        }
        val group = getField(invite, ":", 3); val code = getField(invite, ":", 4);
        val time = unixTimeMs();
        if (!time.ok || !group.ok || !code.ok || getField(invite, ":", 0).value != "gonmap1" ||
            getField(invite, ":", 2).value != setting(state, "port") || !compareUnsigned(group.value, "1").ok ||
            !validateHex(code.value, 32).ok || utf8Size(code.value).value != 64) {
            show(state, "Invalid invitation."); return;
        }
        mutate(state, "JOIN_GROUP", group.value + "\t", "\t" + time.value + "\t" + code.value); return;
    }
    if (buttonId == 5) {
        if (state.failedCommand == "OPEN_GROUP" && state.pending != "" && state.authenticated) {
            send(state, row(state.pending, 0), row(state.pending, 1)); return;
        }
        pump(state); return;
    }
    if (buttonId == 6) { state.needSync = true; pump(state); return; }
    if (!state.ready || state.active != "") { show(state, "Open a group and wait for the reply."); return; }
    if (buttonId == 7) { send(state, "GET_MEMBERS", state.group); }
    if (buttonId == 8) { timedMutation(state, "CREATE_INVITE", ""); }
    if (buttonId == 9) { timedMutation(state, "LEAVE_GROUP", ""); }
    if (buttonId == 10) { timedMutation(state, "CLOSE_GROUP", ""); }
}
fun main() {
    val config = readText("client.conf");
    if (!config.ok) { println("Missing client.conf: " + config.errorMessage); return; }
    if (count(field(find(config.value, "stable_id"), 1), "\n") > 1 ||
        !validateField(field(find(config.value, "stable_id"), 1), 256).ok ||
        field(find(config.value, "stable_id"), 1) == "" ||
        !validateField(field(find(config.value, "display_name"), 1), 128).ok ||
        field(find(config.value, "display_name"), 1) == "" || field(find(config.value, "credential"), 1) == "") {
        println("Invalid identity configuration."); return;
    }
    val window = openWindow("Tactical client");
    if (!window.ok) { println(window.errorMessage); return; }
    val state = AppState(window.value, config.value); bindAppState(state);
    val saved = readText("client.state");
    if (saved.ok) {
        state.counter = number(row(saved.value, 2)); state.group = row(saved.value, 3);
        state.pending = slice(saved.value, "\n", 4, count(saved.value, "\n"));
        if (row(saved.value, 0) != "TC1" || row(saved.value, 1) != setting(state, "stable_id") ||
            state.counter < 0 || formatInt(state.counter) != row(saved.value, 2) || count(saved.value, "\n") < 5 ||
            (state.pending != "" && count(state.pending, "\n") != 2)) { state.locked = true; }
        if (state.pending != "") {
            var opIndex = 1; if (row(state.pending, 0) == "CREATE_GROUP") { opIndex = 0; }
            if (field(row(state.pending, 1), opIndex) != formatInt(state.counter) || state.counter == 0) {
                state.locked = true;
            }
        }
    } else {
        // CORE_NOT_FOUND is the only acceptable first-run read failure.
        if (saved.errorCode != 5) { state.locked = true; }
        else { persist(state); }
    }
    addTextInput(state.window, 1);
    addButton(state.window, 2, "Connect / reconnect");
    addButton(state.window, 3, "Create group: name in field");
    addButton(state.window, 4, "Join: invitation in field");
    addButton(state.window, 7, "Members");
    addButton(state.window, 8, "Get invitation");
    addButton(state.window, 6, "Synchronize map");
    addButton(state.window, 13, "Map / next 256 points");
    addButton(state.window, 14, "Zoom: bounds / points");
    addButton(state.window, 12, "Next text page");
    addButton(state.window, 11, "Run advanced command");
    addButton(state.window, 5, "Retry pending operation");
    plotMap(state);
    if (state.locked) { show(state, "Journal unreadable or identity changed. Sending blocked."); }
    else { show(state, "Connect. Enter a name or invite, then choose its button."); }
    println("GM1 CLIENT READY");
}

fun createGroup(state: AppState, text: String) {
    val time = unixTimeMs();
    if (!time.ok || !validateField(text, 128).ok || text == "" || count(setting(state, "map"), "\t") != 13) { show(state, "Enter a group name in the field."); return; }
    mutate(state, "CREATE_GROUP", "", "\t" + time.value + "\t" + text + "\t" + setting(state, "map"));
}

fun validPoint(point: String): Bool {
    val id = compareUnsigned(field(point, 0), "0");
    val detection = compareUnsigned(field(point, 1), "0");
    val x = parseInt(field(point, 3)); val y = parseInt(field(point, 4));
    return id.ok && id.value > 0 && detection.ok && detection.value > 0 && x.ok && y.ok &&
        x.value >= -1000000 && x.value <= 1000000 && y.value >= -1000000 && y.value <= 1000000;
}

// Manual already-computed measurements exercise the same ADD_DETECTION path as future CVless input.
fun addDetection(state: AppState, text: String) {
    if (!state.ready || state.closed || (count(text, " ") != 5 && count(text, " ") != 6)) {
        show(state, "detect Xmm Ymm AZIMUTHcdeg DISTANCEmm [CAPTUREDms] (open group only)"); return;
    }
    val x = parseInt(getField(text, " ", 1).value); val y = parseInt(getField(text, " ", 2).value);
    val azimuth = parseInt(getField(text, " ", 3).value); val distance = parseInt(getField(text, " ", 4).value);
    var captured = "";
    if (count(text, " ") == 6) { captured = getField(text, " ", 5).value; }
    else {
        val time = unixTimeMs();
        if (!time.ok) { show(state, "Device time unavailable."); return; }
        captured = time.value;
    }
    if (!x.ok || !y.ok || !azimuth.ok || !distance.ok || !compareUnsigned(captured, "0").ok) {
        show(state, "Invalid measurement."); return;
    }
    if (x.value < -1000000 || x.value > 1000000 || y.value < -1000000 || y.value > 1000000 ||
        azimuth.value < 0 || azimuth.value > 35999 || distance.value < 0 || distance.value > 1000000) {
        show(state, "Measurement out of range."); return;
    }
    mutate(state, "ADD_DETECTION", state.group + "\t", "\t" + field(state.map, 2) + "\t" + captured + "\t\t" +
        formatInt(x.value) + "\t" + formatInt(y.value) + "\t" + formatInt(azimuth.value) + "\t" + formatInt(distance.value) + "\t\t");
}

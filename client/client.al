// Native Gon-On view. All GM1 traffic and persistence go through Session.
class AppState {
    val window: WindowRef;
    val session: Session;
    var output: String = "";
    var page: Int = 0;
    var plotPage: Int = 0;
    var plottedGroup: String = "";
    var plotNote: String = "";
    var zoomPoints: Bool = false;
    var showMembers: Bool = false;
    var currentTicket: Int = 0;
    var nextTicket: Int = 0;

    constructor(window: WindowRef, session: Session) {
        this.window = window;
        this.session = session;
    }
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
// Uniform scale in a 576px square: multiplication stays within signed Int.
// IDs and server versions never pass through these bounded coordinate helpers.
fun mapAxis(value: Int, lower: Int, upper: Int, span: Int): Int {
    if (lower < -1000000 || upper > 1000000 || lower >= upper ||
        value < lower || value > upper || span < upper - lower || span > 2000000) { return -1; }
    return (value - lower) * 576 / span + (576 - (upper - lower) * 576 / span) / 2;
}
fun plotMap(state: AppState) {
    val session = state.session;
    // drawImage atomically replaces the background and clears previous markers.
    val background = drawImage(state.window, "tactical-grid.ppm");
    if (!background.ok) { state.plotNote = "Map asset unavailable"; return; }
    if (session.map == "" || session.group == "") { state.plotNote = "Map: waiting for snapshot"; return; }
    val minX = parseInt(field(session.map, 7)); val minY = parseInt(field(session.map, 8));
    val maxX = parseInt(field(session.map, 9)); val maxY = parseInt(field(session.map, 10));
    if (!minX.ok || !minY.ok || !maxX.ok || !maxY.ok) { state.plotNote = "Invalid map bounds"; return; }
    var left = minX.value; var bottom = minY.value; var right = maxX.value; var top = maxY.value;
    if (left < -1000000 || bottom < -1000000 || right > 1000000 || top > 1000000 ||
        left >= right || bottom >= top) { state.plotNote = "Unsupported map bounds"; return; }
    val total = count(session.points, "\n");
    if (state.zoomPoints && total > 0) {
        left = 1000000; bottom = 1000000; right = -1000000; top = -1000000;
        var index = 0;
        while (index < total) {
            val point = row(session.points, index); val x = number(field(point, 3)); val y = number(field(point, 4));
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
        val point = row(session.points, i);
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
    if (session.stale) { state.plotNote = state.plotNote + " | cached / stale"; }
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
    val session = Session(config.value);
    loadSession(session);
    val state = AppState(window.value, session);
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
    state.session.notice = "Connect. Enter a group name or invitation.";
    refreshView(state);
    bindAppState(state);
    println("GM1 CLIENT READY");
}

fun refreshView(state: AppState) {
    val session = state.session;
    val redraw = session.mapDirty;
    if (redraw) {
        session.mapDirty = false;
        if (state.plottedGroup != session.group) {
            state.plottedGroup = session.group;
            state.plotPage = 0;
        }
        plotMap(state);
    }
    var activity = session.status;
    if (session.active != "") { activity = activity + " | " + session.active; }
    var group = "No open group";
    if (session.group != "") {
        group = "Group " + session.group + " " + session.title;
        if (session.closed) { group = group + " (read only)"; }
        if (session.role == "1") { group = group + " | owner"; }
        if (session.role == "2") { group = group + " | member"; }
    }
    var message = session.notice;
    if (session.storageWarning != "") { message = session.storageWarning; }
    var output = activity + "\n" + group + "\n" + message;
    if (session.lastCommand != "") {
        output = output + "\n" + session.lastCommand + ": " + session.lastOutcome;
        if (session.lastCommand == "CREATE_INVITE" && session.lastOutcome == "ACK") {
            output = output + "\n" + field(session.lastResult, 6);
        }
        if (session.lastOutcome == "NOT_SAVED" || session.lastOutcome == "UNKNOWN") {
            output = output + "\n" + session.lastResult;
        }
    }
    if (state.showMembers && session.group != "") {
        output = output + "\nMembers";
        val total = count(session.members, "\n");
        var i = 0;
        while (i < total) {
            val member = row(session.members, i);
            if (field(member, 4) == "") {
                output = output + "\n" + field(member, 1) + " (role " + field(member, 2) + ")";
            }
            i = i + 1;
        }
    }
    if (!state.showMembers && session.map != "") {
        val total = count(session.points, "\n");
        var i = 0;
        var index = state.plotPage * 256;
        while (i < 12 && index < total) {
            val point = row(session.points, index);
            output = output + "\nPoint " + field(point, 0) + ": " + field(point, 3) + ", " + field(point, 4) + " mm";
            i = i + 1;
            index = index + 1;
        }
    }
    if (state.output != output) {
        state.page = 0;
        state.output = output;
        displayPage(state);
    } else {
        if (redraw) { displayPage(state); }
    }
}

// Manual already-computed measurements exercise the same ADD_DETECTION path as future CVless input.
fun addDetection(state: Session, text: String) {
    if (count(text, " ") != 5 && count(text, " ") != 6) {
        state.notice = "detect Xmm Ymm AZIMUTHcdeg DISTANCEmm [CAPTUREDms] (open group only)"; return;
    }
    val x = parseInt(getField(text, " ", 1).value); val y = parseInt(getField(text, " ", 2).value);
    val azimuth = parseInt(getField(text, " ", 3).value); val distance = parseInt(getField(text, " ", 4).value);
    var captured = "";
    if (count(text, " ") == 6) { captured = getField(text, " ", 5).value; }
    else {
        val time = unixTimeMs();
        if (!time.ok) { state.notice = "Device time unavailable."; return; }
        captured = time.value;
    }
    if (!x.ok || !y.ok || !azimuth.ok || !distance.ok) {
        state.notice = "Invalid measurement."; return;
    }
    saveDetection(state, x.value, y.value, azimuth.value, distance.value, captured);
}

fun advancedAction(state: AppState, text: String) {
    val session = state.session;
    val action = getField(text, " ", 0);
    if (!action.ok) { return; }
    val verb = action.value;
    val argument = slice(text, " ", 1, count(text, " "));
    if (verb == "open") { openGroup(session, argument); return; }
    if (verb == "detect") { addDetection(session, text); return; }
    if (verb == "rename") { renameGroup(session, argument); return; }
    if (verb == "revoke") { revokeInvite(session, argument); return; }
    if (verb == "members") { state.showMembers = true; refreshMembers(session); return; }
    if (verb == "invite") { timedMutation(session, "CREATE_INVITE", ""); return; }
    if (verb == "leave") { timedMutation(session, "LEAVE_GROUP", ""); return; }
    if (verb == "close") { timedMutation(session, "CLOSE_GROUP", ""); return; }
    if (verb == "discard") { discardOperation(session); return; }
    if (verb == "create") { createGroup(session, argument); return; }
    if (getField(text, ":", 0).ok && getField(text, ":", 0).value == "gonmap1") {
        joinGroup(session, text);
        return;
    }
    session.notice = "Commands: open | create | detect | rename | revoke | members | invite | leave | close | discard";
}

fun handleButton(state: AppState, buttonId: Int) {
    val session = state.session;
    if (buttonId == 12) { state.page = state.page + 1; displayPage(state); return; }
    if (buttonId == 13) {
        state.plotPage = state.plotPage + 1;
        state.showMembers = false;
        session.mapDirty = true;
        return;
    }
    if (buttonId == 14) {
        state.zoomPoints = !state.zoomPoints;
        state.showMembers = false;
        session.mapDirty = true;
        return;
    }
    if (buttonId == 2) { connectSession(session); return; }
    if (session.locked) { return; }
    if (buttonId == 11) {
        val text = input(state);
        if (text == "next") { state.page = state.page + 1; displayPage(state); }
        else { advancedAction(state, text); }
        return;
    }
    if (buttonId == 3) { createGroup(session, input(state)); return; }
    if (buttonId == 4) { joinGroup(session, input(state)); return; }
    if (buttonId == 5) { retryOperation(session); return; }
    if (buttonId == 6) { synchronize(session); return; }
    if (buttonId == 7) { state.showMembers = true; refreshMembers(session); return; }
    if (buttonId == 8) { timedMutation(session, "CREATE_INVITE", ""); return; }
    if (buttonId == 9) { timedMutation(session, "LEAVE_GROUP", ""); return; }
    if (buttonId == 10) { timedMutation(session, "CLOSE_GROUP", ""); }
}

// As in the GM1 server, reserve the ticket within the first GVM quantum.
// Network, UI and file calls may yield, so the session has one writer at a time.
fun waitTurn(state: AppState, ticket: Int) {
    while (state.currentTicket != ticket) { readText("client.conf"); }
}

fun onButtonClick(state: AppState, buttonId: Int) {
    val ticket = state.nextTicket;
    state.nextTicket = (ticket + 1) % 2147483647;
    waitTurn(state, ticket);
    handleButton(state, buttonId);
    refreshView(state);
    state.currentTicket = (ticket + 1) % 2147483647;
}

fun onMessageReceived(state: AppState, connection: ConnectionRef, text: String) {
    val ticket = state.nextTicket;
    state.nextTicket = (ticket + 1) % 2147483647;
    waitTurn(state, ticket);
    val key = connectionKey(connection);
    if (key.ok && key.value == state.session.connection) {
        receiveSession(state.session, text);
        refreshView(state);
    }
    state.currentTicket = (ticket + 1) % 2147483647;
}

fun onConnectionClosed(state: AppState, connection: ConnectionRef, reason: Int) {
    val ticket = state.nextTicket;
    state.nextTicket = (ticket + 1) % 2147483647;
    waitTurn(state, ticket);
    val key = connectionKey(connection);
    if (key.ok && key.value == state.session.connection) {
        scheduleReconnect(state.session, "Connection closed.");
        refreshView(state);
    }
    state.currentTicket = (ticket + 1) % 2147483647;
}

// Integration entry point for the future periodic GVM timer.
fun tickClient(state: AppState, nowMs: Int) {
    val ticket = state.nextTicket;
    state.nextTicket = (ticket + 1) % 2147483647;
    waitTurn(state, ticket);
    tickSession(state.session, nowMs);
    refreshView(state);
    state.currentTicket = (ticket + 1) % 2147483647;
}
